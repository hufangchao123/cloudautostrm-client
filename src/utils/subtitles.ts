/**
 * 零外部依赖字幕解析工具
 * 支持 .srt / .vtt / .ass / .ssa
 * 自动编码识别：UTF-8 (含 BOM) / UTF-16LE / UTF-16BE / GB18030(GBK/GB2312)
 * 返回结构化时间轴，供播放器独立渲染叠层字幕。
 */

export interface SubtitleCue {
  index: number;
  start: number; // 秒
  end: number; // 秒
  text: string;
}

export type SubtitleFormat = 'srt' | 'vtt' | 'ass' | 'ssa' | 'unknown';

export interface ParsedSubtitle {
  format: SubtitleFormat;
  cues: SubtitleCue[];
  /** 解析过程中识别到的原始编码描述，用于提示 */
  detectedEncoding: string;
  /** 原始文本长度（便于调试） */
  rawLength: number;
}

/* ------------------------------------------------------------------ */
/* 编码识别与解码                                                      */
/* ------------------------------------------------------------------ */

function detectUtf16Bom(bytes: Uint8Array): 'utf-16le' | 'utf-16be' | null {
  if (bytes.length >= 2) {
    if (bytes[0] === 0xff && bytes[1] === 0xfe) return 'utf-16le';
    if (bytes[0] === 0xfe && bytes[1] === 0xff) return 'utf-16be';
  }
  return null;
}

function sniffUtf16NoBom(bytes: Uint8Array): 'utf-16le' | 'utf-16be' | null {
  // 通过前若干字节中 0x00 的分布粗略判断 UTF-16 无 BOM 情形
  const sampleLen = Math.min(bytes.length, 256);
  if (sampleLen < 8) return null;
  let zeroEven = 0;
  let zeroOdd = 0;
  for (let i = 0; i < sampleLen; i++) {
    if (bytes[i] === 0x00) {
      if (i % 2 === 0) zeroEven++;
      else zeroOdd++;
    }
  }
  const half = sampleLen / 2;
  if (zeroOdd > half * 0.6 && zeroEven < half * 0.1) return 'utf-16le';
  if (zeroEven > half * 0.6 && zeroOdd < half * 0.1) return 'utf-16be';
  return null;
}

function tryDecode(bytes: Uint8Array, encoding: string): string | null {
  try {
    const decoder = new TextDecoder(encoding, { fatal: false });
    return decoder.decode(bytes);
  } catch {
    return null;
  }
}

/** 判断一串文本是否明显是被解码坏的（包含大量 U+FFFD 替换符） */
function looksBroken(text: string): boolean {
  if (!text) return true;
  let bad = 0;
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code === 0xfffd) bad++;
  }
  return bad > Math.max(4, text.length * 0.02);
}

/**
 * 核心：把 ArrayBuffer 解码成字符串，自动识别编码。
 * 顺序：
 *   1. UTF-16 BOM
 *   2. UTF-8 BOM / 严格 UTF-8
 *   3. 无 BOM UTF-16 嗅探
 *   4. UTF-8 宽松
 *   5. GB18030 (GBK 超集)
 *   6. latin1 兜底
 */
export function decodeSubtitleBuffer(buffer: ArrayBuffer): { text: string; encoding: string } {
  const bytes = new Uint8Array(buffer);

  // 1. UTF-16 BOM
  const bom = detectUtf16Bom(bytes);
  if (bom) {
    const decoded = tryDecode(bytes.subarray(2), bom === 'utf-16le' ? 'utf-16le' : 'utf-16be');
    if (decoded !== null) return { text: stripBom(decoded), encoding: bom.toUpperCase() };
  }

  // 2. UTF-8 BOM
  if (bytes.length >= 3 && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf) {
    const decoded = tryDecode(bytes.subarray(3), 'utf-8');
    if (decoded !== null) return { text: stripBom(decoded), encoding: 'UTF-8' };
  }

  // 3. 严格 UTF-8（fatal=true 会抛错，从而拒掉非 UTF-8）
  try {
    const strict = new TextDecoder('utf-8', { fatal: true }).decode(bytes);
    if (!looksBroken(strict)) {
      return { text: stripBom(strict), encoding: 'UTF-8' };
    }
  } catch {
    // 继续
  }

  // 4. 无 BOM UTF-16 嗅探
  const sniffed = sniffUtf16NoBom(bytes);
  if (sniffed) {
    const decoded = tryDecode(bytes, sniffed);
    if (decoded !== null && !looksBroken(decoded)) {
      return { text: stripBom(decoded), encoding: sniffed.toUpperCase() };
    }
  }

  // 5. 严格 GB18030（兼容 GBK / GB2312；先于宽松 UTF-8，避免中英双语 GBK 字幕被错判）
  try {
    const strictGb = new TextDecoder('gb18030', { fatal: true }).decode(bytes);
    if (strictGb && !looksBroken(strictGb)) {
      return { text: stripBom(strictGb), encoding: 'GB18030' };
    }
  } catch {
    // 继续
  }

  // 6. UTF-8 宽松
  const looseUtf8 = tryDecode(bytes, 'utf-8');
  if (looseUtf8 !== null && !looksBroken(looseUtf8)) {
    return { text: stripBom(looseUtf8), encoding: 'UTF-8' };
  }

  // 7. GB18030 宽松
  const gb = tryDecode(bytes, 'gb18030');
  if (gb !== null) {
    return { text: stripBom(gb), encoding: 'GB18030' };
  }

  // 8. 兜底
  const fallback = tryDecode(bytes, 'utf-8') ?? '';
  return { text: stripBom(fallback), encoding: 'UTF-8' };
}

function stripBom(text: string): string {
  if (!text) return text;
  if (text.charCodeAt(0) === 0xfeff) return text.slice(1);
  return text;
}

/* ------------------------------------------------------------------ */
/* 通用工具                                                            */
/* ------------------------------------------------------------------ */

/** SRT 时间戳 00:00:01,000 或 00:00:01.000 → 秒 */
function parseSrtTimestamp(raw: string): number {
  const m = raw.trim().match(/(\d+):(\d{1,2}):(\d{1,2})[,.](\d{1,3})/);
  if (!m) return NaN;
  const h = parseInt(m[1], 10);
  const mi = parseInt(m[2], 10);
  const s = parseInt(m[3], 10);
  let ms = m[4];
  if (ms.length === 1) ms += '00';
  else if (ms.length === 2) ms += '0';
  return h * 3600 + mi * 60 + s + parseInt(ms, 10) / 1000;
}

/** VTT 时间戳 00:00:01.000 或 00:01.000 → 秒 */
function parseVttTimestamp(raw: string): number {
  const trimmed = raw.trim();
  // 形如 01:02.500 (mm:ss.mmm) 或 00:01:02.500 (hh:mm:ss.mmm)
  const full = trimmed.match(/(\d+):(\d{1,2}):(\d{1,2})\.(\d{1,3})/);
  if (full) {
    const h = parseInt(full[1], 10);
    const mi = parseInt(full[2], 10);
    const s = parseInt(full[3], 10);
    let ms = full[4];
    if (ms.length === 1) ms += '00';
    else if (ms.length === 2) ms += '0';
    return h * 3600 + mi * 60 + s + parseInt(ms, 10) / 1000;
  }
  const short = trimmed.match(/(\d{1,2}):(\d{1,2})\.(\d{1,3})/);
  if (short) {
    const mi = parseInt(short[1], 10);
    const s = parseInt(short[2], 10);
    let ms = short[3];
    if (ms.length === 1) ms += '00';
    else if (ms.length === 2) ms += '0';
    return mi * 60 + s + parseInt(ms, 10) / 1000;
  }
  return NaN;
}

/** ASS / SSA 时间戳 0:00:01.00 → 秒 */
function parseAssTimestamp(raw: string): number {
  const m = raw.trim().match(/(\d+):(\d{1,2}):(\d{1,2})\.(\d{1,2})/);
  if (!m) return NaN;
  const h = parseInt(m[1], 10);
  const mi = parseInt(m[2], 10);
  const s = parseInt(m[3], 10);
  let cs = m[4];
  if (cs.length === 1) cs += '0';
  return h * 3600 + mi * 60 + s + parseInt(cs, 10) / 100;
}

/** 清理内联样式标签，保留可读文本 */
function cleanSubtitleInlineText(text: string): string {
  let out = text;

  // ASS / SSA 样式标签 {\...} 以及 \N \n \h
  out = out.replace(/\{[^}]*\}/g, '');
  out = out.replace(/\\N/g, '\n');
  out = out.replace(/\\n/g, '\n');
  out = out.replace(/\\h/g, ' ');

  // SRT/VTT 内联 HTML 标签（<i> <b> <font ...> <c.xxx> 等）
  out = out.replace(/<[^>]+>/g, '');

  // 折叠多余空白（但保留换行）
  out = out
    .split('\n')
    .map((line) => line.replace(/[ \t]+/g, ' ').trim())
    .join('\n');

  // 去掉首尾多余空行
  out = out.replace(/\n{3,}/g, '\n\n').trim();

  return out;
}

/* ------------------------------------------------------------------ */
/* SRT 解析                                                            */
/* ------------------------------------------------------------------ */

function parseSrt(text: string): SubtitleCue[] {
  const cues: SubtitleCue[] = [];
  // 统一换行
  const normalized = text.replace(/\r\n?/g, '\n');
  const blocks = normalized.split(/\n{2,}/);

  let idx = 0;
  for (const rawBlock of blocks) {
    const block = rawBlock.trim();
    if (!block) continue;

    const lines = block.split('\n');
    let timeLineIdx = -1;
    for (let i = 0; i < lines.length; i++) {
      if (lines[i].includes('-->')) {
        timeLineIdx = i;
        break;
      }
    }
    if (timeLineIdx < 0) continue;

    const timeLine = lines[timeLineIdx];
    const arrowParts = timeLine.split('-->');
    if (arrowParts.length < 2) continue;

    const start = parseSrtTimestamp(arrowParts[0]);
    // 结束时间后面可能跟着坐标设置（x1:... 之类），只取第一个时间戳
    const endRaw = arrowParts[1].trim().split(/\s+/)[0] || '';
    const end = parseSrtTimestamp(endRaw);
    if (!Number.isFinite(start) || !Number.isFinite(end)) continue;
    if (end <= start) continue;

    const textLines = lines.slice(timeLineIdx + 1);
    const cleaned = cleanSubtitleInlineText(textLines.join('\n'));
    if (!cleaned) continue;

    idx++;
    cues.push({ index: idx, start, end, text: cleaned });
  }
  return cues;
}

/* ------------------------------------------------------------------ */
/* VTT 解析                                                            */
/* ------------------------------------------------------------------ */

function parseVtt(text: string): SubtitleCue[] {
  const cues: SubtitleCue[] = [];
  const normalized = text.replace(/\r\n?/g, '\n');
  const blocks = normalized.split(/\n{2,}/);

  let idx = 0;
  for (const rawBlock of blocks) {
    const block = rawBlock.trim();
    if (!block) continue;

    // 跳过 WEBVTT 头、NOTE、STYLE、REGION 块
    const firstLine = block.split('\n')[0].trim();
    if (
      /^WEBVTT/i.test(firstLine) ||
      /^NOTE(\s|$)/i.test(firstLine) ||
      /^STYLE(\s|$)/i.test(firstLine) ||
      /^REGION(\s|$)/i.test(firstLine)
    ) {
      // WEBVTT 头后可能紧跟 cue，做一次容错再处理
      if (!/^WEBVTT/i.test(firstLine)) continue;
    }

    const lines = block.split('\n');
    let timeLineIdx = -1;
    for (let i = 0; i < lines.length; i++) {
      if (lines[i].includes('-->')) {
        timeLineIdx = i;
        break;
      }
    }
    if (timeLineIdx < 0) continue;

    const timeLine = lines[timeLineIdx];
    const arrowParts = timeLine.split('-->');
    if (arrowParts.length < 2) continue;

    const start = parseVttTimestamp(arrowParts[0]);
    const endToken = arrowParts[1].trim().split(/\s+/)[0] || '';
    const end = parseVttTimestamp(endToken);
    if (!Number.isFinite(start) || !Number.isFinite(end)) continue;
    if (end <= start) continue;

    let textLines = lines.slice(timeLineIdx + 1);
    // 空行前若还有内容都算字幕正文
    const cleaned = cleanSubtitleInlineText(textLines.join('\n'));
    if (!cleaned) continue;

    idx++;
    cues.push({ index: idx, start, end, text: cleaned });
  }
  return cues;
}

/* ------------------------------------------------------------------ */
/* ASS / SSA 解析                                                      */
/* ------------------------------------------------------------------ */

function parseAss(text: string): SubtitleCue[] {
  const cues: SubtitleCue[] = [];
  const normalized = text.replace(/\r\n?/g, '\n');
  const lines = normalized.split('\n');

  let inEvents = false;
  let formatFields: string[] = [];
  let idx = 0;

  for (const rawLine of lines) {
    const line = rawLine.trim();
    if (!line) continue;

    if (/^\[.*\]$/.test(line)) {
      inEvents = /^\[events\]$/i.test(line);
      continue;
    }
    if (!inEvents) continue;

    if (/^Format:/i.test(line)) {
      const fields = line
        .replace(/^Format:/i, '')
        .split(',')
        .map((f) => f.trim().toLowerCase());
      formatFields = fields;
      continue;
    }

    if (/^Dialogue:/i.test(line)) {
      const body = line.replace(/^Dialogue:/i, '').trim();

      // 若没有 Format 行，默认使用标准顺序
      const fields =
        formatFields.length > 0
          ? formatFields
          : ['layer', 'start', 'end', 'style', 'name', 'marginl', 'marginr', 'marginv', 'effect', 'text'];

      const startPos = fields.indexOf('start');
      const endPos = fields.indexOf('end');
      const textPos = fields.indexOf('text');

      if (startPos < 0 || endPos < 0 || textPos < 0) continue;

      // text 字段总是在最后一个，因为其中可能包含逗号
      const maxSplit = fields.length - 1;
      const parts: string[] = [];
      let cursor = body;
      for (let i = 0; i < maxSplit; i++) {
        const comma = cursor.indexOf(',');
        if (comma < 0) {
          parts.push(cursor);
          cursor = '';
          break;
        }
        parts.push(cursor.slice(0, comma));
        cursor = cursor.slice(comma + 1);
      }
      parts.push(cursor); // 剩余全部作为最后一个字段(text)

      if (parts.length <= textPos) continue;

      const startRaw = parts[startPos] || '';
      const endRaw = parts[endPos] || '';
      const textRaw = parts[textPos] || '';

      const start = parseAssTimestamp(startRaw);
      const end = parseAssTimestamp(endRaw);
      if (!Number.isFinite(start) || !Number.isFinite(end)) continue;
      if (end <= start) continue;

      const cleaned = cleanSubtitleInlineText(textRaw);
      if (!cleaned) continue;

      idx++;
      cues.push({ index: idx, start, end, text: cleaned });
    }
  }
  return cues;
}

/* ------------------------------------------------------------------ */
/* 格式识别与统一入口                                                  */
/* ------------------------------------------------------------------ */

export function detectSubtitleFormat(text: string, fileName?: string): SubtitleFormat {
  const lowerName = (fileName || '').toLowerCase();
  if (lowerName.endsWith('.srt')) return 'srt';
  if (lowerName.endsWith('.vtt')) return 'vtt';
  if (lowerName.endsWith('.ass')) return 'ass';
  if (lowerName.endsWith('.ssa')) return 'ssa';

  const head = text.slice(0, 1024);
  if (/^WEBVTT/i.test(head)) return 'vtt';
  if (/\[Script Info\]/i.test(head) || /\[Events\]/i.test(head) || /^Dialogue:/im.test(head)) {
    return 'ass';
  }
  // SRT 常见特征：带 --> 且时间戳用逗号
  if (/-->/.test(head) && /\d{2}:\d{2}:\d{2},\d{1,3}/.test(head)) return 'srt';
  if (/-->/.test(head)) return 'vtt';
  return 'unknown';
}

/** 解析 VTT 文本（用于网络拉取后的字幕流） */
export function parseSubtitleText(rawText: string, fileName?: string): ParsedSubtitle {
  const text = stripBom(rawText || '').replace(/\r\n?/g, '\n');
  let format = detectSubtitleFormat(text, fileName);

  let cues: SubtitleCue[] = [];
  if (format === 'srt') {
    cues = parseSrt(text);
  } else if (format === 'vtt') {
    cues = parseVtt(text);
  } else if (format === 'ass' || format === 'ssa') {
    cues = parseAss(text);
  } else {
    // 兜底：先试 VTT，再试 SRT，再试 ASS
    cues = parseVtt(text);
    if (cues.length === 0) cues = parseSrt(text);
    if (cues.length === 0) cues = parseAss(text);
    if (cues.length > 0) format = 'srt';
  }

  // 统一排序 + 过滤
  cues = cues
    .filter((c) => Number.isFinite(c.start) && Number.isFinite(c.end) && c.end > c.start)
    .sort((a, b) => a.start - b.start || a.end - b.end)
    .map((c, i) => ({ ...c, index: i + 1 }));

  return {
    format,
    cues,
    detectedEncoding: 'UTF-8',
    rawLength: text.length,
  };
}

/** 解析 ArrayBuffer 字幕文件（本地挂载/拖拽） */
export function parseSubtitleBuffer(buffer: ArrayBuffer, fileName?: string): ParsedSubtitle {
  const { text, encoding } = decodeSubtitleBuffer(buffer);
  const parsed = parseSubtitleText(text, fileName);
  parsed.detectedEncoding = encoding;
  return parsed;
}

/** 解析 File 对象（本地挂载/拖拽） */
export async function parseSubtitleFile(file: File): Promise<ParsedSubtitle> {
  const buffer = await file.arrayBuffer();
  return parseSubtitleBuffer(buffer, file.name);
}

/**
 * 返回当前时间点上处于激活状态的字幕行。
 * @param cues 字幕时间轴
 * @param timeSec 当前播放时间（秒，已包含用户时间偏移）
 */
export function findActiveSubtitleLines(cues: SubtitleCue[], timeSec: number): SubtitleCue[] {
  if (!cues || cues.length === 0) return [];
  if (!Number.isFinite(timeSec)) return [];

  // 二分找到第一个 start > timeSec 的位置
  let lo = 0;
  let hi = cues.length - 1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (cues[mid].start <= timeSec) lo = mid + 1;
    else hi = mid - 1;
  }
  // hi 是最后一个 start <= timeSec 的索引；往前回溯几条以覆盖重叠字幕
  const active: SubtitleCue[] = [];
  for (let i = hi; i >= 0 && i >= hi - 16; i--) {
    const c = cues[i];
    if (timeSec >= c.start && timeSec <= c.end) {
      active.push(c);
    }
    if (cues[i].end < timeSec - 60) break;
  }
  // 依据起始时间排序
  active.sort((a, b) => a.start - b.start);
  return active;
}

/** 秒 → HH:MM:SS / MM:SS 播放时间展示 */
export function formatSubtitleClock(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds < 0) seconds = 0;
  const total = Math.floor(seconds);
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  const pad = (n: number) => String(n).padStart(2, '0');
  if (h > 0) return `${h}:${pad(m)}:${pad(s)}`;
  return `${pad(m)}:${pad(s)}`;
}
