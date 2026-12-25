'use strict';

const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');
const net = require('node:net');
const { spawn, execFileSync } = require('node:child_process');

const OBSERVED_PROPERTIES = [
  { id: 1, name: 'time-pos' },
  { id: 2, name: 'duration' },
  { id: 3, name: 'pause' },
  { id: 4, name: 'eof-reached' },
  { id: 5, name: 'volume' },
  { id: 6, name: 'speed' },
  { id: 7, name: 'sid' },
  { id: 8, name: 'aid' },
  { id: 9, name: 'track-list' },
  { id: 10, name: 'sub-delay' },
  { id: 11, name: 'paused-for-cache' },
  { id: 12, name: 'core-idle' },
];

let pipeSeq = 0;
let sessionSeq = 0;
let requestSeq = 100;

/** @type {import('node:child_process').ChildProcess | null} */
let activeChild = null;
/** @type {net.Socket | null} */
let activeSocket = null;
/** @type {((evt: Record<string, unknown>) => void) | null} */
let activeEventCallback = null;
let activeSessionId = 0;
let socketReadBuffer = '';
let lastTimeEmitAt = 0;
let lastEmittedSecond = -1;
let pendingSeekAfterLoad = null;
let pendingSubtitlesAfterLoad = [];
/** @type {string[]} */
let recentLogs = [];
let activeStderrTail = '';

/** @type {Map<number, { resolve: (val: unknown) => void, reject: (err: Error) => void, timer: NodeJS.Timeout }>} */
const pendingRequests = new Map();

function createInitialState(binaryInfo) {
  return {
    running: false,
    connected: false,
    pid: 0,
    executablePath: binaryInfo ? binaryInfo.executablePath : '',
    source: binaryInfo ? binaryInfo.source : 'none',
    url: '',
    title: '',
    timePos: 0,
    duration: 0,
    paused: false,
    eofReached: false,
    buffering: false,
    volume: 100,
    speed: 1,
    sid: 'auto',
    aid: 'auto',
    subDelay: 0,
    trackList: [],
  };
}

let state = createInitialState(null);

function isSafeHttpUrl(raw) {
  if (typeof raw !== 'string') return false;
  try {
    const u = new URL(raw);
    return u.protocol === 'http:' || u.protocol === 'https:';
  } catch {
    return false;
  }
}

function sanitizeText(raw, maxLen = 140) {
  return String(raw || '')
    .replace(/[\r\n\t\x00-\x1f]+/g, ' ')
    .trim()
    .slice(0, maxLen);
}

function scrubSensitiveLogText(raw) {
  return String(raw || '')
    .replace(/([?&](?:api_key|ApiKey|token|auth_key|sign|key|t|k)=)[^&\s"'<>]+/gi, '$1***')
    .replace(/(X-Emby-Token|Authorization)\s*:\s*[^\r\n,]+/gi, '$1: ***');
}

function pushRecentLog(line) {
  const clean = scrubSensitiveLogText(line).replace(/[\r\n]+/g, ' ').trim();
  if (!clean) return;
  recentLogs.push(clean.slice(0, 260));
  if (recentLogs.length > 20) {
    recentLogs = recentLogs.slice(-20);
  }
}

function translateMpvError(fileError, logs, stderrTail) {
  const combined = [String(fileError || ''), ...(Array.isArray(logs) ? logs : []), String(stderrTail || '')]
    .join('\n')
    .toLowerCase();

  if (/\b403\b|403\s+forbidden|forbidden/.test(combined)) {
    return '网盘或当前观影线路拒绝了本次读取请求（403），可能是直链签名受限或线路鉴权过期，建议点击“切换线路重试”';
  }
  if (/\b401\b|401\s+unauthorized|unauthorized/.test(combined)) {
    return '影库登录状态已失效（401），请返回重新登录后再试';
  }
  if (/\b50[0234]\b|\b5xx\b|server returned 5|bad gateway|service unavailable|gateway timeout/.test(combined)) {
    return '观影线路或云盘接口暂时响应异常（5xx），建议点击“切换线路重试”';
  }
  if (/\b416\b|range not satisfiable/.test(combined)) {
    return '跳转到断点位置失败（416），建议点击“从头播放（忽略断点）”';
  }
  if (/\b404\b|404\s+not found|server returned 404/.test(combined)) {
    return '当前线路未找到该影片资源（404），请确认网盘文件是否存在或切换其他线路重试';
  }
  if (/timed?\s*out|etimedout|operation timed out|timeout/.test(combined)) {
    return '连接影片地址超时，当前线路或网盘响应较慢，建议点击“切换线路重试”或“从头播放（忽略断点）”';
  }
  if (/connection refused|econnrefused/.test(combined)) {
    return '目标观影线路拒绝连接，请检查服务器是否正常运行或切换其他线路';
  }
  if (/could not resolve|failed to resolve|name or service not known|enotfound|getaddrinfo/.test(combined)) {
    return '无法解析当前线路的服务器地址，请检查网络或切换其他线路';
  }
  if (/connection reset|broken pipe|unexpected eof|premature/.test(combined)) {
    return '影片数据流在读取途中中断，大体积原盘定位断点可能触发限流，建议点击“从头播放（忽略断点）”或切换线路';
  }
  if (/d3d11|direct3d|failed to initialize.*vo|error opening\/initializing.*video/.test(combined)) {
    return '当前显卡画面渲染初始化失败，建议检查显卡驱动或改用外部播放器打开';
  }
  if (/unrecognized file format|invalid data found|loading failed|failed to recognize file format/.test(combined)) {
    return '未能成功读取影片内容，可能是线路返回了非视频内容或网盘直链已失效，建议点击“切换线路重试”或“从头播放”';
  }
  return '影片加载失败，请尝试点击“切换线路重试”或“从头播放（忽略断点）”';
}

function findInPath(exeName) {
  try {
    const cmd = process.platform === 'win32' ? 'where.exe' : 'which';
    const out = execFileSync(cmd, [exeName], {
      encoding: 'utf8',
      timeout: 1500,
      windowsHide: true,
      stdio: ['ignore', 'pipe', 'ignore'],
    });
    const first = out
      .split(/\r?\n/)
      .map((s) => s.trim())
      .find((s) => s && fs.existsSync(s));
    return first || null;
  } catch {
    return null;
  }
}

function fileExists(filePath) {
  if (!filePath) return false;
  try {
    return fs.existsSync(filePath) && fs.statSync(filePath).isFile();
  } catch {
    return false;
  }
}

/**
 * Resolve bundled mpv binary in production extraResources, dev vendor/, or system PATH.
 */
function resolveBinary() {
  const exeName = process.platform === 'win32' ? 'mpv.exe' : 'mpv';

  // 1. Packaged production resourcesPath/mpv/mpv.exe
  if (process.resourcesPath) {
    const prodPath = path.join(process.resourcesPath, 'mpv', exeName);
    if (fileExists(prodPath)) {
      return { available: true, executablePath: prodPath, source: 'bundled' };
    }
  }

  // 2. Development vendor/mpv/mpv.exe
  const devPath = path.join(__dirname, '..', 'vendor', 'mpv', exeName);
  if (fileExists(devPath)) {
    return { available: true, executablePath: devPath, source: 'vendor' };
  }

  // 3. Fallback to mpv in PATH
  const pathExe = findInPath(exeName);
  if (pathExe) {
    return { available: true, executablePath: pathExe, source: 'system' };
  }

  return { available: false, executablePath: '', source: 'none' };
}

function isAvailable() {
  return resolveBinary().available;
}

function getBinaryInfo() {
  return resolveBinary();
}

function cloneTrackList(rawTracks) {
  if (!Array.isArray(rawTracks)) return [];
  return rawTracks
    .filter((t) => t && typeof t === 'object')
    .map((t) => ({
      id: Number(t.id || 0),
      type: String(t.type || ''),
      title: typeof t.title === 'string' ? t.title : '',
      lang: typeof t.lang === 'string' ? t.lang : '',
      codec: typeof t.codec === 'string' ? t.codec : '',
      selected: Boolean(t.selected),
      external: Boolean(t.external),
      default: Boolean(t.default),
    }));
}

function getState() {
  const bin = resolveBinary();
  return {
    ...state,
    executablePath: state.executablePath || bin.executablePath,
    source: state.source !== 'none' ? state.source : bin.source,
    trackList: Array.isArray(state.trackList) ? [...state.trackList] : [],
  };
}

function emitEvent(payload) {
  if (typeof activeEventCallback === 'function') {
    try {
      activeEventCallback(payload);
    } catch {
      // Never allow listener errors to disrupt IPC
    }
  }
}

function clearPendingRequests(reason) {
  for (const [id, entry] of pendingRequests.entries()) {
    clearTimeout(entry.timer);
    entry.reject(new Error(reason || 'mpv session closed'));
    pendingRequests.delete(id);
  }
}

function sendRawCommand(socket, args, timeoutMs = 4000) {
  return new Promise((resolve, reject) => {
    if (!socket || socket.destroyed || !socket.writable) {
      reject(new Error('内置引擎通信通道未连接'));
      return;
    }
    const id = ++requestSeq;
    const timer = setTimeout(() => {
      pendingRequests.delete(id);
      reject(new Error('内置引擎指令响应超时'));
    }, timeoutMs);

    pendingRequests.set(id, { resolve, reject, timer });

    try {
      const payload = JSON.stringify({ command: args, request_id: id }) + '\n';
      socket.write(payload, 'utf8');
    } catch (err) {
      clearTimeout(timer);
      pendingRequests.delete(id);
      reject(err instanceof Error ? err : new Error('写入内置引擎指令失败'));
    }
  });
}

function handleIpcMessage(msg, sessionId) {
  if (sessionId !== activeSessionId || !msg || typeof msg !== 'object') return;

  // Command reply
  if (typeof msg.request_id === 'number' && pendingRequests.has(msg.request_id)) {
    const entry = pendingRequests.get(msg.request_id);
    pendingRequests.delete(msg.request_id);
    clearTimeout(entry.timer);
    if (msg.error && msg.error !== 'success') {
      entry.reject(new Error(String(msg.error)));
    } else {
      entry.resolve(msg.data);
    }
    return;
  }

  // Property observation change
  if (msg.event === 'property-change') {
    const name = String(msg.name || '');
    const data = msg.data;
    let shouldEmit = true;

    switch (name) {
      case 'time-pos': {
        if (typeof data === 'number' && Number.isFinite(data) && data >= 0) {
          state.timePos = data;
          const now = Date.now();
          const sec = Math.floor(data);
          if (sec === lastEmittedSecond && now - lastTimeEmitAt < 400) {
            shouldEmit = false;
          } else {
            lastEmittedSecond = sec;
            lastTimeEmitAt = now;
          }
        } else {
          shouldEmit = false;
        }
        break;
      }
      case 'duration':
        if (typeof data === 'number' && Number.isFinite(data) && data >= 0) {
          state.duration = data;
        }
        break;
      case 'pause':
        state.paused = Boolean(data);
        break;
      case 'eof-reached':
        state.eofReached = Boolean(data);
        break;
      case 'volume':
        if (typeof data === 'number' && Number.isFinite(data)) {
          state.volume = Math.max(0, Math.min(150, Math.round(data)));
        }
        break;
      case 'speed':
        if (typeof data === 'number' && Number.isFinite(data) && data > 0) {
          state.speed = Number(data.toFixed(2));
        }
        break;
      case 'sid':
        state.sid = data === false || data === 'no' ? 'no' : data ?? 'auto';
        break;
      case 'aid':
        state.aid = data === false || data === 'no' ? 'no' : data ?? 'auto';
        break;
      case 'track-list':
        state.trackList = cloneTrackList(data);
        break;
      case 'sub-delay':
        if (typeof data === 'number' && Number.isFinite(data)) {
          state.subDelay = Number(data.toFixed(2));
        }
        break;
      case 'paused-for-cache':
        state.buffering = Boolean(data);
        break;
      case 'core-idle':
        if (!state.paused && data === false) {
          state.buffering = false;
        }
        break;
      default:
        break;
    }

    if (shouldEmit) {
      emitEvent({
        type: 'property',
        name,
        data: name === 'track-list' ? state.trackList : data,
        state: getState(),
      });
    }
    return;
  }

  // Log message events (subscribed via request_log_messages: warn)
  if (msg.event === 'log-message') {
    const level = String(msg.level || '').toLowerCase();
    const prefix = String(msg.prefix || '').trim();
    const text = String(msg.text || '').trim();
    if (text && (level === 'warn' || level === 'error' || level === 'fatal')) {
      pushRecentLog(`[${level}${prefix ? `/${prefix}` : ''}] ${text}`);
    }
    return;
  }

  // Lifecycle events
  if (typeof msg.event === 'string') {
    if (msg.event === 'file-loaded') {
      state.buffering = false;
      state.eofReached = false;
      const targetSeek = pendingSeekAfterLoad;
      const targetSubs = pendingSubtitlesAfterLoad;
      pendingSeekAfterLoad = null;
      pendingSubtitlesAfterLoad = [];
      // Clear persistent start offset after load completes so subsequent loads are clean
      if (activeSocket && !activeSocket.destroyed) {
        sendRawCommand(activeSocket, ['set_property', 'start', 'none']).catch(() => undefined);
        if (typeof targetSeek === 'number' && targetSeek > 2 && state.timePos < targetSeek - 5) {
          sendRawCommand(activeSocket, ['seek', targetSeek, 'absolute']).catch(() => undefined);
        }
        for (const subUrl of targetSubs) {
          sendRawCommand(activeSocket, ['sub-add', subUrl, 'auto']).catch(() => undefined);
        }
      }
    } else if (msg.event === 'start-file') {
      state.buffering = true;
      state.eofReached = false;
    } else if (msg.event === 'playback-restart') {
      state.buffering = false;
    } else if (msg.event === 'end-file') {
      state.buffering = false;
      if (msg.reason === 'eof') {
        state.eofReached = true;
      } else if (msg.reason === 'error') {
        const fileError = typeof msg.file_error === 'string' ? msg.file_error : '';
        if (fileError) {
          pushRecentLog(`[end-file/error] ${fileError}`);
        }
        const friendly = translateMpvError(fileError, recentLogs, activeStderrTail);
        emitEvent({
          type: 'error',
          error: friendly,
          fileError,
          state: getState(),
        });
      }
    }

    emitEvent({
      type: 'lifecycle',
      event: msg.event,
      reason: typeof msg.reason === 'string' ? msg.reason : '',
      fileError: typeof msg.file_error === 'string' ? msg.file_error : '',
      state: getState(),
    });
  }
}

function connectPipeWithRetry(pipePath, sessionId, timeoutMs = 3000) {
  return new Promise((resolve, reject) => {
    const deadline = Date.now() + timeoutMs;

    const attempt = () => {
      if (sessionId !== activeSessionId || !activeChild || activeChild.exitCode !== null) {
        reject(new Error('内置引擎已退出，未能建立控制连接'));
        return;
      }

      const socket = net.connect(pipePath);
      let settled = false;

      socket.once('connect', () => {
        if (settled) return;
        settled = true;
        resolve(socket);
      });

      socket.once('error', () => {
        if (settled) return;
        settled = true;
        socket.destroy();
        if (Date.now() < deadline && sessionId === activeSessionId && activeChild && activeChild.exitCode === null) {
          setTimeout(attempt, 100);
        } else {
          reject(new Error('连接内置播放引擎超时，请重试'));
        }
      });
    };

    attempt();
  });
}

async function subscribeProperties(socket) {
  await sendRawCommand(socket, ['request_log_messages', 'warn']).catch(() => undefined);
  for (const prop of OBSERVED_PROPERTIES) {
    await sendRawCommand(socket, ['observe_property', prop.id, prop.name]).catch(() => undefined);
  }
}

function forceKillChild(child) {
  if (!child || child.exitCode !== null) return;
  try {
    child.kill('SIGTERM');
  } catch {
    // ignore
  }
  if (process.platform === 'win32' && child.pid) {
    try {
      execFileSync('taskkill.exe', ['/PID', String(child.pid), '/T', '/F'], {
        timeout: 1500,
        windowsHide: true,
        stdio: 'ignore',
      });
    } catch {
      // process may already have exited
    }
  } else {
    try {
      child.kill('SIGKILL');
    } catch {
      // ignore
    }
  }
}

function stopSync() {
  activeSessionId += 1;
  pendingSeekAfterLoad = null;
  pendingSubtitlesAfterLoad = [];
  clearPendingRequests('mpv stopped');
  if (activeSocket) {
    try {
      activeSocket.destroy();
    } catch {
      // ignore
    }
    activeSocket = null;
  }
  if (activeChild) {
    const child = activeChild;
    activeChild = null;
    forceKillChild(child);
  }
  const bin = resolveBinary();
  state = createInitialState(bin);
}

async function stop() {
  const prevChild = activeChild;
  const prevSocket = activeSocket;
  const lastPos = state.timePos;
  activeSessionId += 1;
  pendingSeekAfterLoad = null;
  pendingSubtitlesAfterLoad = [];

  if (prevSocket && !prevSocket.destroyed && prevSocket.writable) {
    try {
      await sendRawCommand(prevSocket, ['quit'], 400);
    } catch {
      // ignore timeout on quit
    }
  }

  clearPendingRequests('mpv stopped');
  if (prevSocket) {
    try {
      prevSocket.destroy();
    } catch {
      // ignore
    }
  }
  activeSocket = null;

  if (prevChild && prevChild.exitCode === null) {
    await new Promise((resolve) => {
      let done = false;
      const finish = () => {
        if (done) return;
        done = true;
        resolve();
      };
      prevChild.once('exit', finish);
      setTimeout(() => {
        forceKillChild(prevChild);
        finish();
      }, 350);
    });
  }
  activeChild = null;

  const bin = resolveBinary();
  state = createInitialState(bin);
  return { ok: true, lastPosition: lastPos };
}

/**
 * Launch built-in mpv with GPU hardware decoding + Named Pipe JSON IPC.
 */
async function start(opts, onEvent) {
  const bin = resolveBinary();
  if (!bin.available || !bin.executablePath) {
    return {
      ok: false,
      error: '未找到内置全格式播放引擎组件，请检查安装包是否完整',
    };
  }

  const streamUrl = String((opts && opts.url) || '').trim();
  if (!isSafeHttpUrl(streamUrl)) {
    return {
      ok: false,
      error: '播放地址格式无效，无法启动内置全格式引擎',
    };
  }

  // Stop any existing mpv instance first to guarantee zero orphan processes
  await stop();

  const sessionId = ++activeSessionId;
  activeEventCallback = typeof onEvent === 'function' ? onEvent : null;
  socketReadBuffer = '';
  lastTimeEmitAt = 0;
  lastEmittedSecond = -1;
  pendingSeekAfterLoad = null;
  pendingSubtitlesAfterLoad = [];
  recentLogs = [];
  activeStderrTail = '';

  const displayTitle = sanitizeText((opts && opts.title) || 'CloudAutoStrm 正在播放', 140) || 'CloudAutoStrm';
  const rawWid = opts && opts.wid !== undefined && opts.wid !== null ? String(opts.wid).trim() : '';
  const validWid = /^-?\d+$/.test(rawWid) && rawWid !== '0' ? rawWid : '';
  const resumeSeconds =
    typeof (opts && opts.resumeSeconds) === 'number' && Number.isFinite(opts.resumeSeconds) && opts.resumeSeconds > 1
      ? Math.floor(opts.resumeSeconds)
      : 0;

  const pipeName = `cas-mpv-${process.pid}-${++pipeSeq}`;
  const pipePath =
    process.platform === 'win32'
      ? `\\\\.\\pipe\\${pipeName}`
      : path.join(os.tmpdir(), `${pipeName}.sock`);

  /** @type {string[]} */
  const args = [
    '--no-config',
    `--input-ipc-server=${pipePath}`,
    '--vo=gpu-next',
    '--gpu-api=d3d11',
    '--hwdec=auto-safe',
    '--tone-mapping=auto',
    '--keep-open=yes',
    '--idle=yes',
    `--force-media-title=${displayTitle}`,
    '--cache=yes',
    '--demuxer-max-bytes=150MiB',
    '--demuxer-max-back-bytes=50MiB',
    '--network-timeout=25',
    '--user-agent=CloudAutoStrm/0.2.0 (Windows; mpv)',
  ];

  if (validWid) {
    args.push(
      `--wid=${validWid}`,
      '--no-border',
      '--osc=no',
      '--osd-level=1',
      '--osd-bar=no',
      '--input-default-bindings=no',
      '--input-vo-keyboard=no'
    );
  } else {
    args.push(
      '--force-window=immediate',
      '--osd-level=1',
      '--osd-bar=yes',
      `--title=${displayTitle} - CloudAutoStrm 影院`
    );
  }

  if (resumeSeconds > 1) {
    args.push(`--start=${resumeSeconds}`);
  }

  // Queue genuinely external subtitles to attach asynchronously AFTER file-loaded,
  // NEVER passing --sub-file=... on startup so Emby never blocks frame 1 on subtitle extraction.
  const subtitles = Array.isArray(opts && opts.subtitles) ? opts.subtitles : [];
  for (const sub of subtitles) {
    if (pendingSubtitlesAfterLoad.length >= 12) break;
    const subUrl = typeof sub === 'string' ? sub.trim() : String((sub && sub.url) || '').trim();
    if (subUrl && (isSafeHttpUrl(subUrl) || fileExists(subUrl))) {
      pendingSubtitlesAfterLoad.push(subUrl);
    }
  }

  // NOTE: Do NOT pass streamUrl on CLI argv!
  // We spawn mpv in --idle=yes mode, connect Named Pipe IPC, subscribe to properties & warn logs,
  // and THEN send `loadfile` over IPC so fast LAN 401/403/404/502 errors can NEVER race ahead of IPC
  // and api_key never appears in the OS process command line.

  state = {
    ...createInitialState(bin),
    running: true,
    connected: false,
    url: streamUrl,
    title: displayTitle,
    timePos: resumeSeconds,
    buffering: true,
  };

  let child;
  try {
    child = spawn(bin.executablePath, args, {
      cwd: path.dirname(bin.executablePath),
      stdio: ['ignore', 'pipe', 'pipe'],
      shell: false,
      windowsHide: Boolean(validWid),
    });
  } catch (err) {
    state = createInitialState(bin);
    return {
      ok: false,
      error: `启动内置全格式播放引擎失败：${err && err.message ? err.message : '未知错误'}`,
    };
  }

  activeChild = child;
  state.pid = child.pid || 0;

  // Drain stdout/stderr so buffers never fill up and stall mpv
  if (child.stdout) child.stdout.resume();
  if (child.stderr) {
    child.stderr.on('data', (chunk) => {
      const text = chunk.toString('utf8');
      activeStderrTail = (activeStderrTail + text).slice(-2000);
      for (const line of text.split(/\r?\n/)) {
        const trimmed = line.trim();
        if (trimmed) pushRecentLog(trimmed);
      }
    });
  }

  child.once('error', (err) => {
    if (sessionId !== activeSessionId) return;
    state.running = false;
    state.connected = false;
    clearPendingRequests('mpv process error');
    emitEvent({
      type: 'error',
      error: `内置播放引擎异常：${err && err.message ? err.message : '进程启动失败'}`,
      state: getState(),
    });
  });

  child.once('exit', (code, signal) => {
    if (sessionId !== activeSessionId) return;
    const lastPosition = state.timePos;
    const eofReached = state.eofReached;
    activeChild = null;
    if (activeSocket) {
      try {
        activeSocket.destroy();
      } catch {
        // ignore
      }
      activeSocket = null;
    }
    clearPendingRequests('mpv exited');
    state.running = false;
    state.connected = false;
    state.buffering = false;
    const exitErr =
      code && code !== 0 && !eofReached
        ? translateMpvError('', recentLogs, activeStderrTail)
        : '';
    emitEvent({
      type: 'exit',
      code: code ?? 0,
      signal: signal || '',
      eofReached,
      lastPosition,
      error: exitErr,
      state: getState(),
    });
  });

  try {
    const socket = await connectPipeWithRetry(pipePath, sessionId, 4000);
    if (sessionId !== activeSessionId) {
      socket.destroy();
      return { ok: false, error: '播放任务已被新任务替换' };
    }

    activeSocket = socket;
    state.connected = true;
    socket.setEncoding('utf8');

    socket.on('data', (chunk) => {
      if (sessionId !== activeSessionId) return;
      socketReadBuffer += chunk;
      let nlIdx = socketReadBuffer.indexOf('\n');
      while (nlIdx !== -1) {
        const line = socketReadBuffer.slice(0, nlIdx).trim();
        socketReadBuffer = socketReadBuffer.slice(nlIdx + 1);
        if (line) {
          try {
            const parsed = JSON.parse(line);
            handleIpcMessage(parsed, sessionId);
          } catch {
            // ignore malformed IPC line
          }
        }
        nlIdx = socketReadBuffer.indexOf('\n');
      }
    });

    socket.on('close', () => {
      if (sessionId !== activeSessionId) return;
      state.connected = false;
      activeSocket = null;
    });

    socket.on('error', () => {
      // handled by close/exit
    });

    await subscribeProperties(socket);
    emitEvent({ type: 'started', state: getState() });
    await sendRawCommand(socket, ['loadfile', streamUrl, 'replace'], 6000);
    return { ok: true, state: getState() };
  } catch (err) {
    // Child is still running or exited early
    if (sessionId === activeSessionId && activeChild && activeChild.exitCode !== null) {
      return {
        ok: false,
        error: translateMpvError('', recentLogs, activeStderrTail),
      };
    }
    return {
      ok: false,
      error: err instanceof Error ? err.message : '连接内置播放引擎失败',
    };
  }
}

async function command(args) {
  if (!Array.isArray(args) || args.length === 0) {
    return { ok: false, error: '指令参数不能为空' };
  }
  if (!activeSocket || !state.connected) {
    return { ok: false, error: '内置播放引擎尚未运行' };
  }
  try {
    const data = await sendRawCommand(activeSocket, args);
    return { ok: true, data };
  } catch (err) {
    return { ok: false, error: err instanceof Error ? err.message : '发送指令失败' };
  }
}

async function addSubtitle(filePath) {
  const cleanPath = String(filePath || '').trim();
  if (!cleanPath) {
    return { ok: false, error: '未提供有效的字幕文件路径' };
  }
  if (!isSafeHttpUrl(cleanPath) && !fileExists(cleanPath)) {
    return { ok: false, error: '找不到指定的字幕文件，请重新选择' };
  }
  const res = await command(['sub-add', cleanPath, 'select']);
  if (!res.ok) return res;
  const label = path.basename(cleanPath).slice(0, 60);
  await command(['show-text', `已挂载字幕：${label}`, 2600]).catch(() => undefined);
  return { ok: true, filePath: cleanPath, fileName: label };
}

async function switchUrl(newUrl, startSeconds, opts) {
  const cleanUrl = String(newUrl || '').trim();
  if (!isSafeHttpUrl(cleanUrl)) {
    return { ok: false, error: '新线路播放地址无效' };
  }
  if (!activeSocket || !state.connected) {
    return { ok: false, error: '内置播放引擎尚未运行，请重新点击播放' };
  }

  const targetSec =
    typeof startSeconds === 'number' && Number.isFinite(startSeconds) && startSeconds >= 0
      ? Math.floor(startSeconds)
      : Math.floor(state.timePos || 0);

  recentLogs = [];
  activeStderrTail = '';
  state.eofReached = false;

  if (opts && opts.title) {
    const safeTitle = sanitizeText(opts.title, 140);
    if (safeTitle) {
      state.title = safeTitle;
      await command(['set_property', 'force-media-title', safeTitle]).catch(() => undefined);
    }
  }

  if (targetSec > 1) {
    pendingSeekAfterLoad = targetSec;
    await command(['set_property', 'start', String(targetSec)]).catch(() => undefined);
  } else {
    pendingSeekAfterLoad = null;
    await command(['set_property', 'start', 'none']).catch(() => undefined);
  }

  pendingSubtitlesAfterLoad = [];
  if (opts && Array.isArray(opts.subtitles)) {
    for (const sub of opts.subtitles) {
      if (pendingSubtitlesAfterLoad.length >= 12) break;
      const subUrl = typeof sub === 'string' ? sub.trim() : String((sub && sub.url) || '').trim();
      if (subUrl && (isSafeHttpUrl(subUrl) || fileExists(subUrl))) {
        pendingSubtitlesAfterLoad.push(subUrl);
      }
    }
  }

  state.url = cleanUrl;
  state.buffering = true;

  const res = await command(['loadfile', cleanUrl, 'replace']);
  if (!res.ok) {
    pendingSeekAfterLoad = null;
    pendingSubtitlesAfterLoad = [];
    state.buffering = false;
    return res;
  }

  const lineNote =
    opts && opts.lineName
      ? targetSec > 1
        ? `已切换至「${sanitizeText(opts.lineName, 30)}」，正在续播...`
        : `已切换至「${sanitizeText(opts.lineName, 30)}」，正在从头加载...`
      : targetSec === 0
        ? '正在从头重新加载影片...'
        : '正在切换线路并续播...';
  await command(['show-text', lineNote, 2800]).catch(() => undefined);
  return { ok: true, startSeconds: targetSec, state: getState() };
}

module.exports = {
  isAvailable,
  getBinaryInfo,
  start,
  command,
  addSubtitle,
  switchUrl,
  stop,
  stopSync,
  getState,
};
