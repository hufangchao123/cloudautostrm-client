<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import {
  Activity,
  AlertCircle,
  ArrowLeft,
  Check,
  Download,
  ExternalLink,
  FastForward,
  Gauge,
  Headphones,
  HelpCircle,
  ListVideo,
  Loader2,
  Maximize,
  Minimize,
  Monitor,
  MonitorPlay,
  Pause,
  Play,
  Radio,
  RefreshCw,
  RotateCcw,
  RotateCw,
  Search,
  SkipBack,
  SkipForward,
  SlidersHorizontal,
  Subtitles,
  Upload,
  Volume1,
  Volume2,
  VolumeX,
  X,
  Zap,
} from 'lucide-vue-next';
import {
  activeMpvSession,
  activeProfile,
  adjustNativeMpvSubDelay,
  authContext,
  latencies,
  measureAllActiveLines,
  mountNativeMpvLocalSubtitle,
  playbackLoading,
  playNativeMpvEpisode,
  playWithExternalPlayer,
  pushToast,
  restartNativeMpvFromBeginning,
  retryNativeMpvCurrentLine,
  runNativeMpvCommand,
  selectNativeMpvAudioTrack,
  selectNativeMpvSubTrack,
  showLineModal,
  stopNativeMpvSession,
  switchNativeMpvLine,
  switchNativeMpvToWebPlayer,
} from '@/stores/appState';
import {
  buildEmbyHeaders,
  formatRuntimeTicks,
  normalizeBaseUrl,
  remapStreamUrlToLine,
} from '@/services/emby';
import {
  getDesktopFullscreen,
  platformRequest,
  sendMpvCommand,
  setMpvBounds,
  subscribeDesktopFullscreen,
  toggleDesktopFullscreen,
} from '@/services/platform';
import type { EdgeLine, EmbyItem, EmbyMediaStream, MpvTrackInfo } from '@/types/media';
import PlayerStatsOverlay, { type PlayerStatsInfo } from '@/components/PlayerStatsOverlay.vue';
import ShortcutsHelpModal from '@/components/ShortcutsHelpModal.vue';

type DockPanel = null | 'episodes' | 'subtitles' | 'audio' | 'video' | 'speed' | 'lines' | 'stats';
type MpvAspectPreset = 'default' | '16:9' | '21:9' | '4:3' | 'fill';
type SubtitlePanelTab = 'tracks' | 'online';

interface SkipPrefRecord {
  introSec: number;
  outroSec: number;
  enabled: boolean;
}

interface EmbyChapterEntry {
  StartPositionTicks?: number;
  Name?: string;
  MarkerType?: string;
}

interface EmbyRemoteSubtitle {
  Id?: string;
  Name?: string;
  ProviderName?: string;
  Format?: string;
  Language?: string;
  ThreeLetterISOLanguageName?: string;
  DownloadCount?: number;
  CommunityRating?: number;
  IsHashMatch?: boolean;
  Author?: string;
}

interface LiveMpvTelemetry {
  width: number | null;
  height: number | null;
  videoCodec: string;
  audioCodec: string;
  audioChannels: number | null;
  videoBitrate: number | null;
  cacheDuration: number | null;
  hwdec: string;
  primaries: string;
  gamma: string;
}

const SKIP_PREFS_STORAGE_KEY = 'cas_skip_prefs_v1';
const FULLSCREEN_IDLE_MS = 3200;

const stageRef = ref<HTMLDivElement | null>(null);
const scrubberRef = ref<HTMLDivElement | null>(null);

const activePanel = ref<DockPanel>(null);
const subtitlePanelTab = ref<SubtitlePanelTab>('tracks');
const showShortcutsModal = ref<boolean>(false);
const isFullscreen = ref<boolean>(false);
const fullscreenChromeVisible = ref<boolean>(true);
const pointerOverChrome = ref<boolean>(false);
const testingLines = ref<boolean>(false);
const lastNonZeroVolume = ref<number>(100);

const hoveringScrub = ref<boolean>(false);
const draggingScrub = ref<boolean>(false);
const hoverScrubPercent = ref<number>(0);
const hoverScrubSec = ref<number>(0);
const dragScrubSec = ref<number>(0);

const bufferingElapsedSec = ref<number>(0);
const autoMeasuredForStall = ref<boolean>(false);

/** Video geometry controls */
const videoAspect = ref<MpvAspectPreset>('default');
const videoZoomPct = ref<number>(100);
const videoRotateDeg = ref<number>(0);

/** Skip intro / outro state (Emby Chapters + per-series localStorage) */
const skipEnabled = ref<boolean>(false);
const skipIntroSec = ref<number>(90);
const skipOutroSec = ref<number>(120);
const skipHasCustomPref = ref<boolean>(false);
const chapterIntroStart = ref<number | null>(null);
const chapterIntroEnd = ref<number | null>(null);
const chapterOutroStart = ref<number | null>(null);
const chapterDetectedLabel = ref<string>('');

/** Online subtitle search state (inside right docked panel, zero Win32 HWND overlap) */
const onlineSubLang = ref<string>('chi');
const onlineSubSearching = ref<boolean>(false);
const onlineSubSearchedOnce = ref<boolean>(false);
const onlineSubResults = ref<EmbyRemoteSubtitle[]>([]);
const onlineSubError = ref<string>('');
const downloadingSubId = ref<string>('');
const downloadedSubIds = ref<string[]>([]);

/** Live telemetry polled from mpv IPC while stats tab is open */
const liveTelemetry = ref<LiveMpvTelemetry>({
  width: null,
  height: null,
  videoCodec: '',
  audioCodec: '',
  audioChannels: null,
  videoBitrate: null,
  cacheDuration: null,
  hwdec: '',
  primaries: '',
  gamma: '',
});

/** Drag-drop subtitle indicator */
const isDraggingSubFile = ref<boolean>(false);
let dragCounter = 0;

let resizeObserver: ResizeObserver | null = null;
let unsubscribeFullscreen: (() => void) | null = null;
let bufferingTicker: number | null = null;
let rafBoundsId: number | null = null;
let fullscreenIdleTimer: number | null = null;
let statsPollTimer: number | null = null;
let chapterFetchSeq = 0;
let onlineSubSearchSeq = 0;
let statsPollSeq = 0;

const speedOptions = [0.5, 0.75, 1, 1.25, 1.5, 2, 3];

const aspectOptions: Array<{ value: MpvAspectPreset; label: string }> = [
  { value: 'default', label: '默认比例' },
  { value: '16:9', label: '16:9' },
  { value: '21:9', label: '21:9' },
  { value: '4:3', label: '4:3' },
  { value: 'fill', label: '铺满屏幕' },
];

const zoomOptions = [100, 105, 110, 120];
const rotateOptions = [0, 90, 180, 270];

const onlineSubLangOptions: Array<{ value: string; label: string }> = [
  { value: 'chi', label: '中文' },
  { value: 'eng', label: '英文' },
  { value: 'jpn', label: '日文' },
];

const session = computed(() => activeMpvSession.value);

const audioTracks = computed<MpvTrackInfo[]>(() =>
  (session.value?.tracks || []).filter((t) => t.type === 'audio')
);

const subTracks = computed<MpvTrackInfo[]>(() =>
  (session.value?.tracks || []).filter((t) => t.type === 'sub')
);

const isEpisode = computed(() => session.value?.playback.item.Type === 'Episode');

const skipSeriesKey = computed<string>(() => {
  const item = session.value?.playback.item;
  if (!item) return '';
  return item.SeriesId || item.Id || '';
});

const currentEpIndex = computed(() => {
  const s = session.value;
  if (!s || !s.episodes.length) return -1;
  return s.episodes.findIndex((e) => e.Id === s.playback.item.Id);
});

const prevEpisode = computed<EmbyItem | null>(() => {
  const s = session.value;
  if (!s || currentEpIndex.value <= 0) return null;
  return s.episodes[currentEpIndex.value - 1] || null;
});

const nextEpisode = computed<EmbyItem | null>(() => {
  const s = session.value;
  if (!s || currentEpIndex.value < 0 || currentEpIndex.value >= s.episodes.length - 1) return null;
  return s.episodes[currentEpIndex.value + 1] || null;
});

const effectiveTimeSec = computed(() => {
  if (draggingScrub.value) return dragScrubSec.value;
  return session.value?.timePos || 0;
});

const progressPercent = computed(() => {
  const s = session.value;
  if (!s || !s.duration || s.duration <= 0) return 0;
  return Math.min(100, Math.max(0, (effectiveTimeSec.value / s.duration) * 100));
});

const canRestartFromStart = computed(() => {
  const s = session.value;
  if (!s) return false;
  return (
    s.timePos > 10 ||
    Boolean(s.lastError) ||
    (s.buffering && (s.playback.resumeSeconds || 0) > 10)
  );
});

const bestAlternateLine = computed<EdgeLine | null>(() => {
  const s = session.value;
  const lines = activeProfile.value?.lines || [];
  if (!s || lines.length <= 1) return null;
  const candidates = lines.filter((l) => l.id !== s.lineId);
  if (candidates.length === 0) return null;

  const healthy = candidates
    .filter((l) => latencies[l.id]?.ok === true)
    .sort((a, b) => (latencies[a.id]?.ms ?? 99999) - (latencies[b.id]?.ms ?? 99999));
  if (healthy.length > 0) return healthy[0];

  const untestedOrAlive = candidates.filter((l) => latencies[l.id]?.ok !== false);
  if (untestedOrAlive.length > 0) return untestedOrAlive[0];

  return candidates[0];
});

const bestAlternateLineHint = computed<string>(() => {
  const line = bestAlternateLine.value;
  if (!line) return '';
  const lat = latencies[line.id];
  if (lat?.ok && typeof lat.ms === 'number') {
    return `${line.name} · ${lat.ms}ms`;
  }
  return line.name;
});

const showSlowBufferHint = computed(() => {
  const s = session.value;
  if (!s) return false;
  return Boolean(s.buffering && !s.lastError && bufferingElapsedSec.value >= 8);
});

const showSmartFailoverHighlight = computed(() => {
  const s = session.value;
  if (!s || !bestAlternateLine.value) return false;
  return Boolean(s.lastError || (s.buffering && bufferingElapsedSec.value >= 10));
});

const effectiveIntroStart = computed<number>(() => {
  if (!skipHasCustomPref.value && chapterIntroStart.value !== null && chapterIntroEnd.value !== null) {
    return chapterIntroStart.value;
  }
  return 0;
});

const effectiveIntroEnd = computed<number>(() => {
  if (!skipHasCustomPref.value && chapterIntroEnd.value !== null) {
    return chapterIntroEnd.value;
  }
  return skipIntroSec.value;
});

const effectiveOutroSec = computed<number>(() => {
  const dur = session.value?.duration || 0;
  if (!skipHasCustomPref.value && chapterOutroStart.value !== null && dur > chapterOutroStart.value) {
    return Math.max(10, Math.round(dur - chapterOutroStart.value));
  }
  return skipOutroSec.value;
});

const showSkipIntroPill = computed<boolean>(() => {
  const s = session.value;
  if (!s || s.lastError || !skipEnabled.value) return false;
  if (effectiveIntroEnd.value <= 5) return false;
  if (s.duration > 0 && s.duration <= effectiveIntroEnd.value + 20) return false;
  return effectiveTimeSec.value >= effectiveIntroStart.value && effectiveTimeSec.value < effectiveIntroEnd.value;
});

const showSkipOutroPill = computed<boolean>(() => {
  const s = session.value;
  if (!s || s.lastError || !skipEnabled.value || !nextEpisode.value) return false;
  if (effectiveOutroSec.value <= 5 || !s.duration || s.duration <= effectiveOutroSec.value + 45) {
    return false;
  }
  const remaining = s.duration - effectiveTimeSec.value;
  return remaining <= effectiveOutroSec.value && remaining > 2;
});

const skipIntroDeltaSec = computed<number>(() =>
  Math.max(1, Math.round(effectiveIntroEnd.value - effectiveIntroStart.value))
);

const isChromeAutoHidden = computed<boolean>(() => {
  if (!isFullscreen.value) return false;
  if (fullscreenChromeVisible.value) return false;
  if (activePanel.value !== null) return false;
  if (showShortcutsModal.value || showLineModal.value || playbackLoading.value) return false;
  if (draggingScrub.value || pointerOverChrome.value) return false;
  if (session.value?.lastError || session.value?.paused || showSlowBufferHint.value) return false;
  return true;
});

const hasCustomGeometry = computed<boolean>(
  () => videoAspect.value !== 'default' || videoZoomPct.value !== 100 || videoRotateDeg.value !== 0
);

const statusPill = computed(() => {
  const s = session.value;
  if (!s) return { label: '未运行', cls: 'bg-white/[0.06] text-[#8C93A4]', spinning: false };
  if (s.lastError) return { label: '加载异常', cls: 'bg-[#E5484D]/15 text-[#F28488]', spinning: false };
  if (!s.connected) return { label: '启动硬解中', cls: 'bg-[#E5B869]/15 text-[#F3D396]', spinning: true };
  if (s.buffering) return { label: '正在缓冲', cls: 'bg-[#E5B869]/15 text-[#F3D396]', spinning: true };
  if (s.eofReached) return { label: '已播放完毕', cls: 'bg-[#E5B869]/15 text-[#F3D396]', spinning: false };
  if (s.paused) return { label: '已暂停', cls: 'bg-white/[0.08] text-[#D6DAE4]', spinning: false };
  return { label: '内置全格式硬解', cls: 'bg-[#4CC38A]/14 text-[#4CC38A]', spinning: false };
});

const subDelayLabel = computed(() => {
  const d = session.value?.subDelay || 0;
  if (Math.abs(d) < 0.05) return '同步 (0.0s)';
  return d > 0 ? `延后 +${d.toFixed(1)}s` : `提前 ${d.toFixed(1)}s`;
});

const activeErrorText = computed(() => session.value?.lastError || '');
const isBufferingNow = computed(() => Boolean(session.value?.buffering && !session.value?.lastError));

const mpvStatsInfo = computed<PlayerStatsInfo>(() => {
  const s = session.value;
  const streams = s?.playback.mediaSource.MediaStreams || [];
  const videoStream = streams.find((st) => st.Type === 'Video');
  const audioStream =
    streams.find((st) => st.Type === 'Audio' && st.IsDefault) ||
    streams.find((st) => st.Type === 'Audio');

  const w = liveTelemetry.value.width || videoStream?.Width || 0;
  const h = liveTelemetry.value.height || videoStream?.Height || 0;
  const resTag =
    h >= 4320 ? '8K' : h >= 2160 ? '4K' : h >= 1440 ? '2K' : h >= 1080 ? '1080P' : h >= 720 ? '720P' : h > 0 ? `${h}P` : '';
  const resFull = w > 0 && h > 0 ? `${resTag ? `${resTag} ` : ''}(${w}×${h})` : resTag || '读取中';

  const vCodecRaw = (liveTelemetry.value.videoCodec || videoStream?.Codec || '').toUpperCase();
  const vMeta = [
    videoStream?.VideoRangeType,
    videoStream?.VideoRange,
    videoStream?.ColorTransfer,
    videoStream?.DisplayTitle,
    liveTelemetry.value.gamma,
    liveTelemetry.value.primaries,
  ]
    .filter(Boolean)
    .join(' ')
    .toLowerCase();
  let hdrTag = '';
  if (/dovi|dolby|dvhe|dvh1/.test(vMeta)) hdrTag = '杜比视界';
  else if (/hdr10\+/.test(vMeta)) hdrTag = 'HDR10+';
  else if (/pq|smpte2084|hdr/.test(vMeta)) hdrTag = 'HDR';
  else if (/hlg|arib-std-b67/.test(vMeta)) hdrTag = 'HLG';

  const videoSpec = [resFull, vCodecRaw, hdrTag].filter(Boolean).join(' · ') || '解析中';

  const aCodecRaw = (liveTelemetry.value.audioCodec || audioStream?.Codec || '').toUpperCase();
  const ch = liveTelemetry.value.audioChannels || audioStream?.Channels || 0;
  const chLabel =
    ch >= 8 ? '7.1 声道' : ch >= 6 ? '5.1 声道' : ch === 2 ? '立体声' : ch === 1 ? '单声道' : ch > 0 ? `${ch} 声道` : '';
  const audioSpec = [aCodecRaw, chLabel].filter(Boolean).join(' · ') || '解析中';

  const bps = liveTelemetry.value.videoBitrate || videoStream?.BitRate || s?.playback.mediaSource.Bitrate || 0;
  const bitrateText =
    bps >= 1_000_000
      ? `${(bps / 1_000_000).toFixed(1)} Mbps`
      : bps >= 1000
        ? `${Math.round(bps / 1000)} Kbps`
        : '动态码率';

  const cur = effectiveTimeSec.value;
  const dur = s?.duration || 0;
  const pct = dur > 0 ? Math.round((cur / dur) * 100) : 0;
  const progressText =
    dur > 0 ? `${formatClock(cur)} / ${formatClock(dur)} (${pct}%)` : formatClock(cur);

  const tracksText = `音轨 ${audioTracks.value.length} 条 · 字幕 ${subTracks.value.length} 条`;

  let bufferStatus = '播放流畅';
  let bufferHealthy = true;
  if (s?.lastError) {
    bufferStatus = '连接异常';
    bufferHealthy = false;
  } else if (s?.buffering) {
    bufferStatus = `正在缓冲中（已等待 ${bufferingElapsedSec.value} 秒）`;
    bufferHealthy = false;
  } else if (s?.paused) {
    bufferStatus = '已暂停';
  } else if (liveTelemetry.value.cacheDuration !== null && liveTelemetry.value.cacheDuration > 0) {
    bufferStatus = `流畅（预缓冲 ${Math.round(liveTelemetry.value.cacheDuration)} 秒）`;
  }

  const lineLatency = s ? latencies[s.lineId] : undefined;
  const aspectLabel = aspectOptions.find((o) => o.value === videoAspect.value)?.label || '默认比例';
  const hwLabel = liveTelemetry.value.hwdec && liveTelemetry.value.hwdec !== 'no'
    ? `硬件加速：${liveTelemetry.value.hwdec.toUpperCase()}`
    : '硬件加速：自动';

  return {
    engineLabel: '内置全格式硬解 D3D11',
    lineName: s?.lineName || '当前线路',
    latencyMs: lineLatency?.ok ? lineLatency.ms : null,
    latencyOk: lineLatency ? lineLatency.ok : undefined,
    videoSpec,
    audioSpec,
    bitrateText,
    progressText,
    tracksText,
    bufferStatus,
    bufferHealthy,
    extraNote: `${hwLabel} · 画面：${aspectLabel} / ${videoZoomPct.value}% / ${videoRotateDeg.value}°`,
  };
});

function formatClock(sec?: number): string {
  if (!sec || !Number.isFinite(sec) || sec < 0) return '00:00';
  const total = Math.floor(sec);
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  const pad = (n: number) => String(n).padStart(2, '0');
  return h > 0 ? `${h}:${pad(m)}:${pad(s)}` : `${pad(m)}:${pad(s)}`;
}

function trackLabel(track: MpvTrackInfo, fallbackPrefix: string): string {
  const parts = [
    track.title,
    track.lang ? track.lang.toUpperCase() : '',
    track.codec ? track.codec.toUpperCase() : '',
  ]
    .map((p) => (p || '').trim())
    .filter(Boolean);
  const unique = Array.from(new Set(parts));
  const originTag = track.external ? '外挂' : '内嵌';
  const base = unique.length > 0 ? unique.join(' · ') : `${fallbackPrefix} #${track.id}`;
  return `${base}（${originTag}）`;
}

function isTrackSelected(kind: 'audio' | 'sub', track: MpvTrackInfo): boolean {
  const s = session.value;
  if (!s) return false;
  const activeId = kind === 'audio' ? s.aid : s.sid;
  if (typeof activeId === 'number') return activeId === track.id;
  if (typeof activeId === 'string' && activeId !== 'no' && activeId !== 'auto') {
    return Number(activeId) === track.id;
  }
  return Boolean(track.selected);
}

/* ------------------------------------------------------------------ */
/* Skip Intro / Outro Preferences & Emby Chapters                      */
/* ------------------------------------------------------------------ */

function readSkipPrefMap(): Record<string, SkipPrefRecord> {
  try {
    const raw = localStorage.getItem(SKIP_PREFS_STORAGE_KEY);
    if (!raw) return {};
    const parsed = JSON.parse(raw) as unknown;
    if (parsed && typeof parsed === 'object') {
      return parsed as Record<string, SkipPrefRecord>;
    }
  } catch {
    // ignore corrupted storage
  }
  return {};
}

function persistCurrentSkipPref(): void {
  const key = skipSeriesKey.value;
  if (!key) return;
  skipHasCustomPref.value = true;
  try {
    const map = readSkipPrefMap();
    map[key] = {
      introSec: Math.max(0, Math.min(360, Math.round(skipIntroSec.value))),
      outroSec: Math.max(0, Math.min(480, Math.round(skipOutroSec.value))),
      enabled: Boolean(skipEnabled.value),
    };
    localStorage.setItem(SKIP_PREFS_STORAGE_KEY, JSON.stringify(map));
  } catch {
    // ignore quota error
  }
}

function parseEmbyChapters(chapters: EmbyChapterEntry[]): void {
  chapterIntroStart.value = null;
  chapterIntroEnd.value = null;
  chapterOutroStart.value = null;
  chapterDetectedLabel.value = '';

  if (!Array.isArray(chapters) || chapters.length === 0) return;

  const toSec = (ticks?: number) =>
    typeof ticks === 'number' && Number.isFinite(ticks) && ticks >= 0
      ? Math.floor(ticks / 10_000_000)
      : -1;

  // 1. Prefer explicit Emby 4.8+ IntroSkipper MarkerType markers
  const introStartMarker = chapters.find((c) => c.MarkerType === 'IntroStart');
  const introEndMarker = chapters.find((c) => c.MarkerType === 'IntroEnd');
  const creditsMarker = chapters.find((c) => c.MarkerType === 'CreditsStart');

  if (introStartMarker && introEndMarker) {
    const sSec = toSec(introStartMarker.StartPositionTicks);
    const eSec = toSec(introEndMarker.StartPositionTicks);
    if (sSec >= 0 && eSec > sSec + 5 && eSec - sSec <= 360) {
      chapterIntroStart.value = sSec;
      chapterIntroEnd.value = eSec;
    }
  } else {
    // 2. Fallback: look for chapter names explicitly denoting Intro / Opening / OP
    for (let i = 0; i < chapters.length; i += 1) {
      const ch = chapters[i];
      const name = String(ch.Name || '').trim();
      const sSec = toSec(ch.StartPositionTicks);
      if (sSec < 0 || sSec > 300) continue;
      if (/^(?:intro|opening|op|片头|片头曲|主题曲|序幕)(?:\b|\s|$)/i.test(name)) {
        const nextSec = i + 1 < chapters.length ? toSec(chapters[i + 1].StartPositionTicks) : -1;
        if (nextSec > sSec + 10 && nextSec - sSec <= 300) {
          chapterIntroStart.value = sSec;
          chapterIntroEnd.value = nextSec;
          break;
        }
      }
    }
  }

  if (creditsMarker) {
    const cSec = toSec(creditsMarker.StartPositionTicks);
    if (cSec > 60) {
      chapterOutroStart.value = cSec;
    }
  } else {
    for (let i = chapters.length - 1; i >= 0; i -= 1) {
      const ch = chapters[i];
      const name = String(ch.Name || '').trim();
      const cSec = toSec(ch.StartPositionTicks);
      if (cSec <= 60) continue;
      if (/(?:credits|outro|ending|\bed\b|片尾|片尾曲|演职员|下集预告)/i.test(name)) {
        chapterOutroStart.value = cSec;
        break;
      }
    }
  }

  const tags: string[] = [];
  if (chapterIntroEnd.value !== null) {
    tags.push(`片头至 ${formatClock(chapterIntroEnd.value)}`);
  }
  if (chapterOutroStart.value !== null) {
    tags.push(`片尾自 ${formatClock(chapterOutroStart.value)}`);
  }
  if (tags.length > 0) {
    chapterDetectedLabel.value = `已读取影库章节：${tags.join(' · ')}`;
  }
}

async function loadSkipPrefsAndChapters(): Promise<void> {
  const s = session.value;
  const ctx = authContext.value;
  chapterIntroStart.value = null;
  chapterIntroEnd.value = null;
  chapterOutroStart.value = null;
  chapterDetectedLabel.value = '';

  if (!s) return;
  const key = skipSeriesKey.value;
  const savedMap = readSkipPrefMap();
  const saved = key ? savedMap[key] : undefined;

  if (saved) {
    skipHasCustomPref.value = true;
    skipEnabled.value = Boolean(saved.enabled);
    skipIntroSec.value = Math.max(0, Math.min(360, Number(saved.introSec) || 0));
    skipOutroSec.value = Math.max(0, Math.min(480, Number(saved.outroSec) || 0));
  } else {
    skipHasCustomPref.value = false;
    skipEnabled.value = isEpisode.value;
    skipIntroSec.value = 90;
    skipOutroSec.value = 120;
  }

  if (!ctx) return;
  const reqSeq = ++chapterFetchSeq;
  const itemId = s.playback.item.Id;
  try {
    const cleanBase = normalizeBaseUrl(ctx.baseUrl);
    const headers = await buildEmbyHeaders(ctx.accessToken);
    const res = await platformRequest<{ Chapters?: EmbyChapterEntry[] }>({
      url: `${cleanBase}/Users/${encodeURIComponent(ctx.userId)}/Items/${encodeURIComponent(itemId)}?Fields=Chapters`,
      method: 'GET',
      headers,
      timeoutMs: 10000,
      responseType: 'json',
    });
    if (reqSeq !== chapterFetchSeq || session.value?.playback.item.Id !== itemId) return;
    if (res.ok && res.data && Array.isArray(res.data.Chapters)) {
      parseEmbyChapters(res.data.Chapters);
      if (!saved && (chapterIntroEnd.value !== null || chapterOutroStart.value !== null)) {
        skipEnabled.value = true;
      }
    }
  } catch {
    // Non-fatal: silently fall back to saved/default seconds
  }
}

function adjustSkipIntroSec(delta: number): void {
  skipIntroSec.value = Math.max(0, Math.min(360, skipIntroSec.value + delta));
  skipEnabled.value = true;
  persistCurrentSkipPref();
}

function adjustSkipOutroSec(delta: number): void {
  skipOutroSec.value = Math.max(0, Math.min(480, skipOutroSec.value + delta));
  skipEnabled.value = true;
  persistCurrentSkipPref();
}

function toggleSkipEnabled(): void {
  skipEnabled.value = !skipEnabled.value;
  persistCurrentSkipPref();
}

function handleSkipIntroNow(): void {
  const target = effectiveIntroEnd.value;
  if (target <= 0) return;
  void runNativeMpvCommand(['seek', target, 'absolute']);
  void sendMpvCommand(['show-text', `已跳过片头至 ${formatClock(target)}`, 1800]);
  pushToast('info', `已跳过片头至 ${formatClock(target)}`);
}

function handleSkipOutroNow(): void {
  if (nextEpisode.value) {
    void playNativeMpvEpisode(nextEpisode.value);
    return;
  }
  const dur = session.value?.duration || 0;
  if (dur > 5) {
    void runNativeMpvCommand(['seek', Math.max(0, dur - 2), 'absolute']);
  }
}

function handleSmartSkipShortcut(): void {
  if (showSkipIntroPill.value) {
    handleSkipIntroNow();
    return;
  }
  if (showSkipOutroPill.value) {
    handleSkipOutroNow();
    return;
  }
  if (effectiveIntroEnd.value > 5 && effectiveTimeSec.value < effectiveIntroEnd.value) {
    handleSkipIntroNow();
    return;
  }
  if (nextEpisode.value && session.value?.duration && session.value.duration - effectiveTimeSec.value <= Math.max(effectiveOutroSec.value, 150)) {
    handleSkipOutroNow();
    return;
  }
  pushToast('info', '当前进度不在片头或片尾区间内');
}

/* ------------------------------------------------------------------ */
/* Video Geometry Controls (mpv properties)                            */
/* ------------------------------------------------------------------ */

async function applyVideoAspect(preset: MpvAspectPreset): Promise<void> {
  videoAspect.value = preset;
  if (preset === 'default') {
    await runNativeMpvCommand(['set_property', 'video-aspect-override', '-1']);
    await runNativeMpvCommand(['set_property', 'panscan', 0]);
  } else if (preset === 'fill') {
    await runNativeMpvCommand(['set_property', 'video-aspect-override', '-1']);
    await runNativeMpvCommand(['set_property', 'panscan', 1]);
  } else {
    await runNativeMpvCommand(['set_property', 'panscan', 0]);
    await runNativeMpvCommand(['set_property', 'video-aspect-override', preset]);
  }
  const label = aspectOptions.find((o) => o.value === preset)?.label || '默认比例';
  void sendMpvCommand(['show-text', `画面比例：${label}`, 1600]);
}

async function applyVideoZoom(pct: number): Promise<void> {
  videoZoomPct.value = pct;
  const zoomVal = pct === 100 ? 0 : Number(Math.log2(pct / 100).toFixed(4));
  await runNativeMpvCommand(['set_property', 'video-zoom', zoomVal]);
  void sendMpvCommand(['show-text', `画面缩放：${pct}%`, 1600]);
}

async function applyVideoRotate(deg: number): Promise<void> {
  videoRotateDeg.value = deg;
  await runNativeMpvCommand(['set_property', 'video-rotate', deg]);
  void sendMpvCommand(['show-text', `画面旋转：${deg}°`, 1600]);
}

async function resetVideoGeometry(): Promise<void> {
  videoAspect.value = 'default';
  videoZoomPct.value = 100;
  videoRotateDeg.value = 0;
  await runNativeMpvCommand(['set_property', 'video-aspect-override', '-1']);
  await runNativeMpvCommand(['set_property', 'panscan', 0]);
  await runNativeMpvCommand(['set_property', 'video-zoom', 0]);
  await runNativeMpvCommand(['set_property', 'video-rotate', 0]);
  void sendMpvCommand(['show-text', '已恢复默认画面设置', 1600]);
}

/* ------------------------------------------------------------------ */
/* Online Subtitle Search & 1-Click Apply (Inside Docked Panel)        */
/* ------------------------------------------------------------------ */

async function searchOnlineSubtitles(): Promise<void> {
  const s = session.value;
  const ctx = authContext.value;
  if (!s || !ctx) return;

  const reqSeq = ++onlineSubSearchSeq;
  const itemId = s.playback.item.Id;
  onlineSubSearching.value = true;
  onlineSubSearchedOnce.value = true;
  onlineSubError.value = '';
  onlineSubResults.value = [];

  try {
    const cleanBase = normalizeBaseUrl(ctx.baseUrl);
    const headers = await buildEmbyHeaders(ctx.accessToken);
    const res = await platformRequest<EmbyRemoteSubtitle[] | { Items?: EmbyRemoteSubtitle[] }>({
      url: `${cleanBase}/Items/${encodeURIComponent(itemId)}/RemoteSearch/Subtitles/${encodeURIComponent(onlineSubLang.value)}`,
      method: 'GET',
      headers,
      timeoutMs: 18000,
      responseType: 'json',
    });

    if (reqSeq !== onlineSubSearchSeq || session.value?.playback.item.Id !== itemId) return;

    if (!res.ok) {
      if (res.status === 404) {
        onlineSubError.value = '当前影库未启用在线字幕搜索，或暂未找到匹配字幕';
      } else {
        onlineSubError.value = res.error || '搜索在线字幕失败，请稍后重试';
      }
      return;
    }

    const list = Array.isArray(res.data)
      ? res.data
      : res.data && typeof res.data === 'object' && Array.isArray(res.data.Items)
        ? res.data.Items
        : [];
    onlineSubResults.value = list.filter((item) => item && item.Id);
  } catch {
    if (reqSeq !== onlineSubSearchSeq) return;
    onlineSubError.value = '搜索在线字幕时网络异常，请检查线路后重试';
  } finally {
    if (reqSeq === onlineSubSearchSeq) {
      onlineSubSearching.value = false;
    }
  }
}

async function downloadAndApplyOnlineSubtitle(sub: EmbyRemoteSubtitle): Promise<void> {
  const s = session.value;
  const ctx = authContext.value;
  if (!s || !ctx || !sub.Id || downloadingSubId.value) return;

  const subId = sub.Id;
  const itemId = s.playback.item.Id;
  const sourceId = s.playback.mediaSource.Id || itemId;
  downloadingSubId.value = subId;

  const prevExternalIndices = new Set(
    (s.playback.mediaSource.MediaStreams || [])
      .filter((st) => st.Type === 'Subtitle' && st.IsExternal)
      .map((st) => st.Index)
  );

  try {
    const cleanBase = normalizeBaseUrl(ctx.baseUrl);
    const headers = await buildEmbyHeaders(ctx.accessToken);

    const postRes = await platformRequest({
      url: `${cleanBase}/Items/${encodeURIComponent(itemId)}/RemoteSearch/Subtitles/${encodeURIComponent(subId)}`,
      method: 'POST',
      headers: {
        ...headers,
        'Content-Type': 'application/json; charset=utf-8',
      },
      body: {},
      timeoutMs: 20000,
      responseType: 'text',
    });

    if (!postRes.ok) {
      pushToast('error', postRes.error || '下载该在线字幕失败，可尝试换一条字幕');
      return;
    }

    if (!downloadedSubIds.value.includes(subId)) {
      downloadedSubIds.value = [...downloadedSubIds.value, subId];
    }

    // Try refreshing item streams briefly so mpv can immediately hot-load the newly added subtitle
    let mountedUrl = '';
    for (let attempt = 0; attempt < 2; attempt += 1) {
      await new Promise((r) => window.setTimeout(r, attempt === 0 ? 650 : 1200));
      if (session.value?.playback.item.Id !== itemId) return;
      const itemRes = await platformRequest<{ MediaSources?: Array<{ Id?: string; MediaStreams?: EmbyMediaStream[] }> }>({
        url: `${cleanBase}/Users/${encodeURIComponent(ctx.userId)}/Items/${encodeURIComponent(itemId)}?Fields=MediaSources,MediaStreams`,
        method: 'GET',
        headers,
        timeoutMs: 10000,
        responseType: 'json',
      });
      if (itemRes.ok && itemRes.data?.MediaSources?.length) {
        const ms =
          itemRes.data.MediaSources.find((m) => m.Id === sourceId) ||
          itemRes.data.MediaSources[0];
        const streams = ms?.MediaStreams || [];
        const newExternal = streams
          .filter((st) => st.Type === 'Subtitle' && st.IsExternal && !prevExternalIndices.has(st.Index))
          .pop();
        if (newExternal) {
          const codec = String(newExternal.Codec || sub.Format || '').toLowerCase();
          const ext = codec === 'ass' || codec === 'ssa' || codec === 'vtt' ? codec : 'srt';
          mountedUrl = newExternal.DeliveryUrl
            ? remapStreamUrlToLine(newExternal.DeliveryUrl, cleanBase, ctx.accessToken)
            : `${cleanBase}/Videos/${encodeURIComponent(itemId)}/${encodeURIComponent(ms.Id || sourceId)}/Subtitles/${newExternal.Index}/0/Stream.${ext}?api_key=${encodeURIComponent(ctx.accessToken)}`;
          break;
        }
      }
    }

    if (!mountedUrl) {
      mountedUrl = `${cleanBase}/Providers/Subtitles/Subtitles/${encodeURIComponent(subId)}?api_key=${encodeURIComponent(ctx.accessToken)}`;
    }

    const ok = await runNativeMpvCommand(['sub-add', mountedUrl, 'select']);
    if (ok) {
      void sendMpvCommand(['show-text', `已加载在线字幕：${sub.Name || '在线字幕'}`, 2000]);
      pushToast('success', '在线字幕已下载并即时加载');
    } else {
      pushToast('info', '字幕已提交影库下载，如未自动显示可重新打开本影片生效');
    }
  } catch {
    pushToast('error', '在线字幕加载出错，请稍后重试');
  } finally {
    if (downloadingSubId.value === subId) {
      downloadingSubId.value = '';
    }
  }
}

function openOnlineSubtitleSearchTab(): void {
  activePanel.value = 'subtitles';
  subtitlePanelTab.value = 'online';
  if (!onlineSubSearchedOnce.value && !onlineSubSearching.value) {
    void searchOnlineSubtitles();
  }
}

/* ------------------------------------------------------------------ */
/* Live Telemetry Polling (only while Stats docked tab is open)        */
/* ------------------------------------------------------------------ */

function stopStatsPolling(): void {
  if (statsPollTimer !== null) {
    window.clearInterval(statsPollTimer);
    statsPollTimer = null;
  }
}

async function pollLiveTelemetryOnce(): Promise<void> {
  const s = session.value;
  if (!s || !s.connected || activePanel.value !== 'stats') return;
  const seq = ++statsPollSeq;

  const propNames = [
    'video-params/w',
    'video-params/h',
    'video-codec',
    'audio-codec',
    'audio-params/channel-count',
    'video-bitrate',
    'demuxer-cache-duration',
    'hwdec-current',
    'video-params/primaries',
    'video-params/gamma',
  ] as const;

  const results = await Promise.all(
    propNames.map((name) =>
      sendMpvCommand(['get_property', name]).catch(() => ({ ok: false, data: undefined }))
    )
  );
  if (seq !== statsPollSeq || !session.value) return;

  const val = (idx: number) => (results[idx]?.ok ? results[idx].data : undefined);
  const toNum = (raw: unknown): number | null =>
    typeof raw === 'number' && Number.isFinite(raw) ? raw : null;
  const toStr = (raw: unknown): string => (typeof raw === 'string' ? raw.trim() : '');

  liveTelemetry.value = {
    width: toNum(val(0)),
    height: toNum(val(1)),
    videoCodec: toStr(val(2)),
    audioCodec: toStr(val(3)),
    audioChannels: toNum(val(4)),
    videoBitrate: toNum(val(5)),
    cacheDuration: toNum(val(6)),
    hwdec: toStr(val(7)),
    primaries: toStr(val(8)),
    gamma: toStr(val(9)),
  };
}

function startStatsPolling(): void {
  stopStatsPolling();
  void pollLiveTelemetryOnce();
  statsPollTimer = window.setInterval(() => {
    void pollLiveTelemetryOnce();
  }, 1500);
}

/* ------------------------------------------------------------------ */
/* Bounds Sync & Fullscreen Auto-Hide Chrome                           */
/* ------------------------------------------------------------------ */

function clearFullscreenIdleTimer(): void {
  if (fullscreenIdleTimer !== null) {
    window.clearTimeout(fullscreenIdleTimer);
    fullscreenIdleTimer = null;
  }
}

function scheduleFullscreenAutoHide(): void {
  clearFullscreenIdleTimer();
  if (!isFullscreen.value) {
    fullscreenChromeVisible.value = true;
    return;
  }
  fullscreenIdleTimer = window.setTimeout(() => {
    fullscreenIdleTimer = null;
    if (
      !isFullscreen.value ||
      activePanel.value !== null ||
      showShortcutsModal.value ||
      showLineModal.value ||
      draggingScrub.value ||
      pointerOverChrome.value ||
      session.value?.paused ||
      session.value?.lastError ||
      showSlowBufferHint.value
    ) {
      return;
    }
    fullscreenChromeVisible.value = false;
  }, FULLSCREEN_IDLE_MS);
}

function revealFullscreenChrome(): void {
  if (!fullscreenChromeVisible.value) {
    fullscreenChromeVisible.value = true;
  }
  if (isFullscreen.value) {
    scheduleFullscreenAutoHide();
  }
}

function handleChromeMouseEnter(): void {
  pointerOverChrome.value = true;
  revealFullscreenChrome();
  clearFullscreenIdleTimer();
}

function handleChromeMouseLeave(): void {
  pointerOverChrome.value = false;
  if (isFullscreen.value) {
    scheduleFullscreenAutoHide();
  }
}

function handleWindowMouseMove(): void {
  if (!session.value || !isFullscreen.value) return;
  revealFullscreenChrome();
}

function syncStageBoundsNow(): void {
  const s = session.value;
  const el = stageRef.value;
  if (!s || !el) {
    void setMpvBounds({ x: 0, y: 0, width: 0, height: 0, visible: false });
    return;
  }
  const blocked =
    Boolean(s.lastError) ||
    showLineModal.value ||
    showShortcutsModal.value ||
    playbackLoading.value;
  const rect = el.getBoundingClientRect();
  const visible = !blocked && rect.width > 10 && rect.height > 10;
  void setMpvBounds({
    x: Math.round(rect.left),
    y: Math.round(rect.top),
    width: Math.round(rect.width),
    height: Math.round(rect.height),
    visible,
  });
}

function scheduleBoundsSync(): void {
  if (rafBoundsId !== null) {
    window.cancelAnimationFrame(rafBoundsId);
  }
  rafBoundsId = window.requestAnimationFrame(() => {
    rafBoundsId = null;
    syncStageBoundsNow();
  });
}

function detachResizeObserver(): void {
  if (resizeObserver) {
    resizeObserver.disconnect();
    resizeObserver = null;
  }
}

function attachResizeObserver(): void {
  detachResizeObserver();
  const el = stageRef.value;
  if (!el || typeof ResizeObserver === 'undefined') return;
  resizeObserver = new ResizeObserver(() => {
    scheduleBoundsSync();
  });
  resizeObserver.observe(el);
  scheduleBoundsSync();
}

function stopBufferingTicker(): void {
  if (bufferingTicker !== null) {
    window.clearInterval(bufferingTicker);
    bufferingTicker = null;
  }
}

function togglePanel(panel: Exclude<DockPanel, null>): void {
  revealFullscreenChrome();
  activePanel.value = activePanel.value === panel ? null : panel;
  if (activePanel.value === 'lines') {
    void handleSpeedTestLines();
  }
  if (activePanel.value === 'subtitles' && subtitlePanelTab.value === 'online' && !onlineSubSearchedOnce.value) {
    void searchOnlineSubtitles();
  }
}

async function handleSpeedTestLines(): Promise<void> {
  if (testingLines.value) return;
  testingLines.value = true;
  try {
    await measureAllActiveLines();
  } finally {
    testingLines.value = false;
  }
}

function handleTogglePause(): void {
  const s = session.value;
  if (!s) return;
  if (s.eofReached) {
    void restartNativeMpvFromBeginning();
    return;
  }
  void runNativeMpvCommand(['cycle', 'pause']);
}

function handleSeekRelative(delta: number): void {
  void runNativeMpvCommand(['seek', delta, 'relative']);
}

function handleToggleSubtitlesShortcut(): void {
  const s = session.value;
  if (!s) return;
  if (s.sid === 'no' || s.sid === false) {
    const first = subTracks.value[0];
    if (first) {
      void selectNativeMpvSubTrack(first.id);
    } else {
      void runNativeMpvCommand(['set_property', 'sid', 'auto']);
      pushToast('info', '当前影片暂未检测到字幕轨，可在右侧字幕面板搜索或挂载');
    }
  } else {
    void selectNativeMpvSubTrack('no');
  }
}

function computeScrubFromClientX(clientX: number): { pct: number; sec: number } {
  const el = scrubberRef.value;
  const dur = session.value?.duration || 0;
  if (!el || dur <= 0) return { pct: 0, sec: 0 };
  const rect = el.getBoundingClientRect();
  const ratio = Math.min(1, Math.max(0, (clientX - rect.left) / Math.max(1, rect.width)));
  return {
    pct: ratio * 100,
    sec: Math.floor(ratio * dur),
  };
}

function handleScrubPointerMove(e: PointerEvent): void {
  const { pct, sec } = computeScrubFromClientX(e.clientX);
  hoverScrubPercent.value = pct;
  hoverScrubSec.value = sec;
  if (draggingScrub.value) {
    dragScrubSec.value = sec;
  }
}

function handleScrubPointerDown(e: PointerEvent): void {
  const s = session.value;
  if (!s || !s.duration || s.duration <= 0) return;
  const el = scrubberRef.value;
  if (el) {
    try {
      el.setPointerCapture(e.pointerId);
    } catch {
      // ignore
    }
  }
  draggingScrub.value = true;
  const { pct, sec } = computeScrubFromClientX(e.clientX);
  hoverScrubPercent.value = pct;
  hoverScrubSec.value = sec;
  dragScrubSec.value = sec;
}

function handleScrubPointerUp(e: PointerEvent): void {
  if (!draggingScrub.value) return;
  const el = scrubberRef.value;
  if (el) {
    try {
      el.releasePointerCapture(e.pointerId);
    } catch {
      // ignore
    }
  }
  const { sec } = computeScrubFromClientX(e.clientX);
  draggingScrub.value = false;
  void runNativeMpvCommand(['seek', sec, 'absolute']);
}

function handleVolumeInput(e: Event): void {
  const target = e.target as HTMLInputElement;
  const vol = Math.max(0, Math.min(130, Number(target.value)));
  if (Number.isFinite(vol)) {
    if (vol > 0) lastNonZeroVolume.value = vol;
    void runNativeMpvCommand(['set_property', 'volume', vol]);
  }
}

function handleAdjustVolume(delta: number): void {
  const s = session.value;
  if (!s) return;
  const next = Math.max(0, Math.min(130, Math.round((s.volume || 0) + delta)));
  if (next > 0) lastNonZeroVolume.value = next;
  void runNativeMpvCommand(['set_property', 'volume', next]);
}

function handleToggleMute(): void {
  const s = session.value;
  if (!s) return;
  if (s.volume > 0) {
    lastNonZeroVolume.value = s.volume;
    void runNativeMpvCommand(['set_property', 'volume', 0]);
  } else {
    void runNativeMpvCommand(['set_property', 'volume', lastNonZeroVolume.value || 100]);
  }
}

function handleSetSpeed(rate: number): void {
  void runNativeMpvCommand(['set_property', 'speed', rate]);
}

async function handleToggleFullscreen(): Promise<void> {
  const res = await toggleDesktopFullscreen();
  if (res.ok) {
    isFullscreen.value = res.fullScreen;
    pointerOverChrome.value = false;
    if (res.fullScreen) {
      revealFullscreenChrome();
    } else {
      clearFullscreenIdleTimer();
      fullscreenChromeVisible.value = true;
    }
    nextTick(scheduleBoundsSync);
  }
}

async function handleOpenExternal(): Promise<void> {
  const s = session.value;
  const ctx = authContext.value;
  if (!s || !ctx) return;
  if (s.connected && !s.paused) {
    void runNativeMpvCommand(['set_property', 'pause', true]);
  }
  const directUrl = remapStreamUrlToLine(s.playback.directUrl, ctx.baseUrl, ctx.accessToken);
  await playWithExternalPlayer(s.playback.item, {
    mediaSourceId: s.playback.mediaSource.Id,
    directUrlOverride: directUrl,
    titleOverride: s.playback.displayTitle,
  });
}

function handleOpenLineManagerModal(): void {
  activePanel.value = null;
  showLineModal.value = true;
}

function handleExitPlayer(): void {
  showShortcutsModal.value = false;
  if (isFullscreen.value) {
    void toggleDesktopFullscreen();
  }
  void stopNativeMpvSession(false);
}

/* ------------------------------------------------------------------ */
/* Local Subtitle Drag & Drop                                          */
/* ------------------------------------------------------------------ */

function handleRootDragEnter(e: DragEvent): void {
  if (!e.dataTransfer || !Array.from(e.dataTransfer.types || []).includes('Files')) return;
  e.preventDefault();
  dragCounter += 1;
  isDraggingSubFile.value = true;
}

function handleRootDragOver(e: DragEvent): void {
  if (!e.dataTransfer || !Array.from(e.dataTransfer.types || []).includes('Files')) return;
  e.preventDefault();
  e.dataTransfer.dropEffect = 'copy';
}

function handleRootDragLeave(e: DragEvent): void {
  if (!e.dataTransfer || !Array.from(e.dataTransfer.types || []).includes('Files')) return;
  dragCounter = Math.max(0, dragCounter - 1);
  if (dragCounter === 0) {
    isDraggingSubFile.value = false;
  }
}

function handleRootDrop(e: DragEvent): void {
  e.preventDefault();
  dragCounter = 0;
  isDraggingSubFile.value = false;
  const files = e.dataTransfer?.files;
  if (!files || files.length === 0) return;

  const subExts = /\.(srt|ass|ssa|vtt|sub|sup|idx)$/i;
  const matched = Array.from(files).find((f) => subExts.test(f.name));
  if (!matched) {
    pushToast('info', '请拖入常见字幕文件（.srt / .ass / .vtt）');
    return;
  }
  const nativePath = (matched as File & { path?: string }).path;
  if (nativePath) {
    void mountNativeMpvLocalSubtitle(nativePath);
  } else {
    void mountNativeMpvLocalSubtitle();
  }
}

function isEditableElement(target: EventTarget | null): boolean {
  if (!(target instanceof HTMLElement)) return false;
  const tag = target.tagName;
  return tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || target.isContentEditable;
}

function handleKeyDown(e: KeyboardEvent): void {
  if (!session.value) return;

  if (showShortcutsModal.value) {
    if (e.key === 'Escape' || e.key === '?' || e.key.toLowerCase() === 'h') {
      e.preventDefault();
      showShortcutsModal.value = false;
    }
    return;
  }

  if (showLineModal.value) {
    if (e.key === 'Escape') {
      showLineModal.value = false;
      e.preventDefault();
    }
    return;
  }
  if (isEditableElement(e.target)) return;

  revealFullscreenChrome();

  switch (e.key) {
    case ' ':
      e.preventDefault();
      handleTogglePause();
      break;
    case 'ArrowLeft':
      e.preventDefault();
      handleSeekRelative(e.shiftKey ? -30 : -10);
      break;
    case 'ArrowRight':
      e.preventDefault();
      handleSeekRelative(e.shiftKey ? 30 : 10);
      break;
    case 'ArrowUp':
      e.preventDefault();
      handleAdjustVolume(5);
      break;
    case 'ArrowDown':
      e.preventDefault();
      handleAdjustVolume(-5);
      break;
    case 'm':
    case 'M':
      e.preventDefault();
      handleToggleMute();
      break;
    case 'f':
    case 'F':
      e.preventDefault();
      void handleToggleFullscreen();
      break;
    case 'c':
    case 'C':
      e.preventDefault();
      handleToggleSubtitlesShortcut();
      break;
    case 'i':
    case 'I':
      e.preventDefault();
      togglePanel('stats');
      break;
    case 's':
    case 'S':
      e.preventDefault();
      handleSmartSkipShortcut();
      break;
    case 'n':
    case 'N':
      if (nextEpisode.value) {
        e.preventDefault();
        void playNativeMpvEpisode(nextEpisode.value);
      }
      break;
    case 'p':
    case 'P':
      if (prevEpisode.value) {
        e.preventDefault();
        void playNativeMpvEpisode(prevEpisode.value);
      }
      break;
    case '?':
    case 'h':
    case 'H':
      e.preventDefault();
      showShortcutsModal.value = !showShortcutsModal.value;
      break;
    case 'Escape':
      e.preventDefault();
      if (activePanel.value) {
        activePanel.value = null;
      } else if (isFullscreen.value) {
        void handleToggleFullscreen();
      } else {
        handleExitPlayer();
      }
      break;
    default:
      break;
  }
}

/* ------------------------------------------------------------------ */
/* Watchers & Lifecycle (declared strictly after all refs & handlers)  */
/* ------------------------------------------------------------------ */

watch(
  () => session.value?.playback.item.Id || '',
  (nextItemId, prevItemId) => {
    if (nextItemId && nextItemId !== prevItemId) {
      videoAspect.value = 'default';
      videoZoomPct.value = 100;
      videoRotateDeg.value = 0;
      onlineSubResults.value = [];
      onlineSubError.value = '';
      onlineSubSearchedOnce.value = false;
      downloadedSubIds.value = [];
      liveTelemetry.value = {
        width: null,
        height: null,
        videoCodec: '',
        audioCodec: '',
        audioChannels: null,
        videoBitrate: null,
        cacheDuration: null,
        hwdec: '',
        primaries: '',
        gamma: '',
      };
      void loadSkipPrefsAndChapters();
    }
  },
  { immediate: true }
);

watch(
  session,
  (nextSession, prevSession) => {
    if (nextSession && !prevSession) {
      activePanel.value = null;
      subtitlePanelTab.value = 'tracks';
      showShortcutsModal.value = false;
      bufferingElapsedSec.value = 0;
      autoMeasuredForStall.value = false;
      fullscreenChromeVisible.value = true;
      void getDesktopFullscreen().then((full) => {
        isFullscreen.value = full;
        if (full) scheduleFullscreenAutoHide();
      });
      nextTick(() => {
        attachResizeObserver();
        scheduleBoundsSync();
      });
    } else if (!nextSession) {
      activePanel.value = null;
      showShortcutsModal.value = false;
      stopBufferingTicker();
      stopStatsPolling();
      clearFullscreenIdleTimer();
      bufferingElapsedSec.value = 0;
      autoMeasuredForStall.value = false;
      detachResizeObserver();
      void setMpvBounds({ x: 0, y: 0, width: 0, height: 0, visible: false });
    } else {
      nextTick(scheduleBoundsSync);
    }
  },
  { immediate: true }
);

watch(isBufferingNow, (buffering) => {
  stopBufferingTicker();
  bufferingElapsedSec.value = 0;
  autoMeasuredForStall.value = false;
  if (buffering) {
    bufferingTicker = window.setInterval(() => {
      bufferingElapsedSec.value += 1;
      if (bufferingElapsedSec.value === 10 && !autoMeasuredForStall.value) {
        autoMeasuredForStall.value = true;
        if ((activeProfile.value?.lines.length || 0) > 1) {
          void measureAllActiveLines();
        }
      }
    }, 1000);
  }
});

watch(activePanel, (panel) => {
  if (panel === 'stats') {
    startStatsPolling();
  } else {
    stopStatsPolling();
  }
  if (panel === null && isFullscreen.value) {
    scheduleFullscreenAutoHide();
  } else if (panel !== null) {
    clearFullscreenIdleTimer();
    fullscreenChromeVisible.value = true;
  }
});

watch(isFullscreen, (full) => {
  pointerOverChrome.value = false;
  if (full) {
    fullscreenChromeVisible.value = true;
    scheduleFullscreenAutoHide();
  } else {
    clearFullscreenIdleTimer();
    fullscreenChromeVisible.value = true;
  }
});

watch([showSkipIntroPill, showSkipOutroPill], ([introNow, outroNow], [introPrev, outroPrev]) => {
  if ((introNow && !introPrev) || (outroNow && !outroPrev)) {
    if (isFullscreen.value) {
      revealFullscreenChrome();
    }
  }
});

watch(
  [
    activePanel,
    activeErrorText,
    showSlowBufferHint,
    showLineModal,
    showShortcutsModal,
    playbackLoading,
    isFullscreen,
    isChromeAutoHidden,
    showSkipIntroPill,
    showSkipOutroPill,
  ],
  () => {
    nextTick(scheduleBoundsSync);
  }
);

onMounted(() => {
  window.addEventListener('resize', scheduleBoundsSync);
  window.addEventListener('keydown', handleKeyDown);
  window.addEventListener('mousemove', handleWindowMouseMove);
  unsubscribeFullscreen = subscribeDesktopFullscreen((full) => {
    isFullscreen.value = full;
    nextTick(scheduleBoundsSync);
  });
  if (session.value) {
    nextTick(attachResizeObserver);
  }
});

onBeforeUnmount(() => {
  if (rafBoundsId !== null) {
    window.cancelAnimationFrame(rafBoundsId);
    rafBoundsId = null;
  }
  stopBufferingTicker();
  stopStatsPolling();
  clearFullscreenIdleTimer();
  detachResizeObserver();
  window.removeEventListener('resize', scheduleBoundsSync);
  window.removeEventListener('keydown', handleKeyDown);
  window.removeEventListener('mousemove', handleWindowMouseMove);
  unsubscribeFullscreen?.();
  unsubscribeFullscreen = null;
  void setMpvBounds({ x: 0, y: 0, width: 0, height: 0, visible: false });
});
</script>

<template>
  <Teleport to="body">
    <div
      v-if="session"
      data-cinema-dark="true"
      class="fixed inset-0 z-[90] flex flex-col bg-[#050608] text-[#EEF0F5] select-none"
      @dragenter="handleRootDragEnter"
      @dragover="handleRootDragOver"
      @dragleave="handleRootDragLeave"
      @drop="handleRootDrop"
    >
      <!-- Fullscreen Top Wake Strip (6px black strip outside mpvHostWin so mouse to top edge ALWAYS wakes chrome) -->
      <div
        v-if="isChromeAutoHidden"
        class="h-[6px] w-full shrink-0 bg-black"
        @mouseenter="revealFullscreenChrome"
        @mousemove="revealFullscreenChrome"
      />

      <!-- Top Cinema Bar (52px, draggable empty space, preserves 152px right clearance for Windows buttons) -->
      <header
        v-else
        class="app-drag flex h-[52px] shrink-0 items-center justify-between gap-3 border-b border-white/[0.06] bg-[#0B0D12] pl-3.5"
        :class="isFullscreen ? 'pr-4' : 'pr-[152px]'"
        @mouseenter="handleChromeMouseEnter"
        @mousemove="revealFullscreenChrome"
        @mouseleave="handleChromeMouseLeave"
      >
        <!-- Left: Back + Title + Quiet Status Pill -->
        <div class="flex min-w-0 flex-1 items-center gap-2.5">
          <button
            type="button"
            class="app-no-drag ghost-btn flex h-8 shrink-0 items-center gap-1.5 rounded-[9px] px-2.5 text-xs font-medium"
            title="返回影库并停止播放"
            @click="handleExitPlayer"
          >
            <ArrowLeft class="h-3.5 w-3.5 text-[#E5B869]" />
            <span>返回</span>
          </button>

          <h2 class="min-w-0 truncate text-[14px] font-semibold text-[#EEF0F5]">
            {{ session.playback.displayTitle }}
          </h2>

          <span
            class="hidden shrink-0 items-center gap-1.5 rounded-[7px] px-2 py-0.5 text-[11px] font-medium sm:inline-flex"
            :class="statusPill.cls"
          >
            <Loader2 v-if="statusPill.spinning" class="h-3 w-3 animate-spin" />
            <span>{{ statusPill.label }}</span>
            <span class="opacity-40">·</span>
            <span class="max-w-[100px] truncate">{{ session.lineName }}</span>
          </span>
        </div>

        <!-- Right Action Controls -->
        <div class="app-no-drag flex shrink-0 items-center gap-1.5">
          <button
            type="button"
            class="flex h-8 items-center gap-1.5 rounded-[9px] border px-2.5 text-xs font-medium transition-colors"
            :class="
              activePanel === 'lines'
                ? 'border-[#E5B869]/55 bg-[#191D28] text-[#F3D396]'
                : 'border-white/[0.08] bg-[#141822] text-[#D6DAE4] hover:border-white/[0.15] hover:bg-[#1B202C]'
            "
            title="切换观影线路并保留当前进度续播"
            @click="togglePanel('lines')"
          >
            <Radio class="h-3.5 w-3.5 text-[#E5B869]" />
            <span class="hidden sm:inline">换线</span>
          </button>

          <button
            v-if="canRestartFromStart"
            type="button"
            class="ghost-btn flex h-8 items-center gap-1.5 rounded-[9px] px-2.5 text-xs font-medium"
            title="忽略当前断点，从影片开头重新播放"
            @click="restartNativeMpvFromBeginning()"
          >
            <RotateCcw class="h-3.5 w-3.5 text-[#E5B869]" />
            <span class="hidden md:inline">从头播放</span>
          </button>

          <button
            type="button"
            class="flex h-8 w-8 items-center justify-center rounded-[9px] border transition-colors"
            :class="
              activePanel === 'stats'
                ? 'border-[#E5B869]/55 bg-[#191D28] text-[#F3D396]'
                : 'border-white/[0.08] bg-[#141822] text-[#D6DAE4] hover:border-white/[0.15] hover:bg-[#1B202C]'
            "
            title="实时播放参数 (I)"
            @click="togglePanel('stats')"
          >
            <Activity class="h-3.5 w-3.5 text-[#E5B869]" />
          </button>

          <button
            type="button"
            class="ghost-btn flex h-8 w-8 items-center justify-center rounded-[9px]"
            title="快捷键与手势说明 (?)"
            @click="showShortcutsModal = true"
          >
            <HelpCircle class="h-3.5 w-3.5 text-[#D6DAE4]" />
          </button>

          <button
            type="button"
            class="ghost-btn flex h-8 items-center gap-1.5 rounded-[9px] px-2.5 text-xs font-medium"
            title="改用本机已安装的 PotPlayer / mpv / VLC 打开"
            @click="handleOpenExternal"
          >
            <ExternalLink class="h-3.5 w-3.5 text-[#A0A7B7]" />
            <span class="hidden lg:inline">外部打开</span>
          </button>

          <button
            type="button"
            class="ghost-btn flex h-8 w-8 items-center justify-center rounded-[9px]"
            :title="isFullscreen ? '退出全屏 (F)' : '全屏观影 (F)'"
            @click="handleToggleFullscreen"
          >
            <Minimize v-if="isFullscreen" class="h-3.5 w-3.5 text-[#E5B869]" />
            <Maximize v-else class="h-3.5 w-3.5 text-[#D6DAE4]" />
          </button>
        </div>
      </header>

      <!-- Non-overlapping Slow Buffering & Smart Failover Helper Strip -->
      <div
        v-if="showSlowBufferHint"
        class="flex shrink-0 flex-wrap items-center justify-between gap-2 border-b border-[#E5B869]/25 bg-[#17130C] px-4 py-2 text-xs text-[#F3D396]"
      >
        <div class="flex items-center gap-2">
          <Loader2 class="h-3.5 w-3.5 shrink-0 animate-spin text-[#E5B869]" />
          <span class="tabular-nums">
            已缓冲 {{ bufferingElapsedSec }} 秒，大体积原盘定位断点或当前线路可能较慢
          </span>
        </div>
        <div class="flex flex-wrap items-center gap-2">
          <button
            v-if="showSmartFailoverHighlight && bestAlternateLine"
            type="button"
            class="gold-btn flex items-center gap-1.5 rounded-[8px] px-2.5 py-1 text-[11px]"
            @click="switchNativeMpvLine(bestAlternateLine.id)"
          >
            <Zap class="h-3 w-3" />
            <span>切换更快/备用线路（{{ bestAlternateLineHint }}）</span>
          </button>
          <button
            type="button"
            class="ghost-btn rounded-[8px] px-2.5 py-1 text-[11px]"
            @click="restartNativeMpvFromBeginning()"
          >
            从头播放（忽略断点）
          </button>
          <button
            type="button"
            class="ghost-btn rounded-[8px] px-2.5 py-1 text-[11px]"
            @click="togglePanel('lines')"
          >
            查看全部线路
          </button>
        </div>
      </div>

      <!-- Middle Row: Embedded Video Stage + Optional Right Docked Side Panel (100% Win32 HWND Z-Order Safe) -->
      <div class="flex min-h-0 flex-1 overflow-hidden bg-black">
        <!-- Video Stage Hole (ResizeObserver syncs mpvHostWin pixel-for-pixel) -->
        <div
          ref="stageRef"
          class="relative flex min-w-0 flex-1 items-center justify-center overflow-hidden bg-black"
        >
          <!-- Full-stage Error Card (mpvHostWin automatically hides whenever session.lastError is set) -->
          <div
            v-if="session.lastError"
            class="mx-4 w-full max-w-lg rounded-[20px] border border-[#E5484D]/25 bg-[#11141C] p-6 shadow-cinema"
          >
            <div class="flex items-start gap-3">
              <div
                class="flex h-10 w-10 shrink-0 items-center justify-center rounded-[12px] bg-[#E5484D]/15 text-[#F28488]"
              >
                <AlertCircle class="h-5 w-5" />
              </div>
              <div class="min-w-0 flex-1">
                <h3 class="text-[15px] font-semibold text-[#EEF0F5]">影片暂时无法播放</h3>
                <p class="mt-1.5 text-xs leading-relaxed text-[#B6BDCC]">
                  {{ session.lastError }}
                </p>
              </div>
            </div>

            <!-- 1-Click Smart Failover Highlight -->
            <div
              v-if="bestAlternateLine"
              class="mt-4 rounded-[12px] border border-[#E5B869]/30 bg-[#E5B869]/[0.08] p-3"
            >
              <div class="flex flex-wrap items-center justify-between gap-2">
                <div class="min-w-0 flex-1">
                  <p class="text-xs font-medium text-[#F3D396]">检测到可用备用观影线路</p>
                  <p class="mt-0.5 truncate text-[11px] text-[#B6BDCC]">
                    一键切换并保留当前秒数继续观看
                  </p>
                </div>
                <button
                  type="button"
                  class="gold-btn flex shrink-0 items-center gap-1.5 rounded-[9px] px-3 py-1.5 text-xs"
                  @click="switchNativeMpvLine(bestAlternateLine.id)"
                >
                  <Zap class="h-3.5 w-3.5" />
                  <span>切换更快/备用线路（{{ bestAlternateLineHint }}）</span>
                </button>
              </div>
            </div>

            <div class="mt-4 flex flex-wrap gap-2">
              <button
                type="button"
                class="gold-btn flex items-center gap-1.5 rounded-[10px] px-3.5 py-2 text-xs"
                @click="restartNativeMpvFromBeginning()"
              >
                <RotateCcw class="h-3.5 w-3.5" />
                <span>从头播放（忽略断点）</span>
              </button>

              <button
                type="button"
                class="ghost-btn flex items-center gap-1.5 rounded-[10px] px-3.5 py-2 text-xs"
                @click="togglePanel('lines')"
              >
                <Radio class="h-3.5 w-3.5 text-[#E5B869]" />
                <span>切换线路重试</span>
              </button>

              <button
                type="button"
                class="ghost-btn flex items-center gap-1.5 rounded-[10px] px-3.5 py-2 text-xs"
                @click="retryNativeMpvCurrentLine()"
              >
                <RefreshCw class="h-3.5 w-3.5" />
                <span>重试当前线路</span>
              </button>

              <button
                type="button"
                class="ghost-btn flex items-center gap-1.5 rounded-[10px] px-3.5 py-2 text-xs"
                @click="handleOpenExternal"
              >
                <ExternalLink class="h-3.5 w-3.5" />
                <span>外部播放器打开</span>
              </button>

              <button
                type="button"
                class="ghost-btn flex items-center gap-1.5 rounded-[10px] px-3.5 py-2 text-xs"
                @click="switchNativeMpvToWebPlayer"
              >
                <MonitorPlay class="h-3.5 w-3.5" />
                <span>网页兼容播放</span>
              </button>
            </div>
          </div>

          <!-- Initial Connecting Placeholder (shown under mpvHostWin until video renders) -->
          <div
            v-else-if="!session.connected"
            class="flex flex-col items-center gap-3 text-center text-[#A0A7B7]"
          >
            <Loader2 class="h-8 w-8 animate-spin text-[#E5B869]" />
            <p class="text-sm font-medium text-[#EEF0F5]">正在启动内置全格式硬解引擎...</p>
            <p class="text-xs text-[#7E8597]">支持 4K HDR / 杜比视界 / 全景声 / 内嵌特效字幕直出</p>
          </div>
        </div>

        <!-- Right Docked Side Panel (shrinks stageRef cleanly so live video never overlaps!) -->
        <aside
          v-if="activePanel"
          class="flex w-80 shrink-0 flex-col overflow-hidden border-l border-white/[0.08] bg-[#0B0D12]"
          @mouseenter="handleChromeMouseEnter"
          @mouseleave="handleChromeMouseLeave"
        >
          <!-- Panel Header -->
          <div class="flex items-center justify-between border-b border-white/[0.06] px-4 py-3">
            <div class="flex items-center gap-2 text-[13px] font-semibold text-[#EEF0F5]">
              <Radio v-if="activePanel === 'lines'" class="h-4 w-4 text-[#E5B869]" />
              <ListVideo v-else-if="activePanel === 'episodes'" class="h-4 w-4 text-[#E5B869]" />
              <Subtitles v-else-if="activePanel === 'subtitles'" class="h-4 w-4 text-[#E5B869]" />
              <Headphones v-else-if="activePanel === 'audio'" class="h-4 w-4 text-[#E5B869]" />
              <Monitor v-else-if="activePanel === 'video'" class="h-4 w-4 text-[#E5B869]" />
              <Activity v-else-if="activePanel === 'stats'" class="h-4 w-4 text-[#E5B869]" />
              <Gauge v-else class="h-4 w-4 text-[#E5B869]" />
              <span>
                {{
                  activePanel === 'lines'
                    ? '切换观影线路'
                    : activePanel === 'episodes'
                      ? `选集列表（${session.episodes.length}）`
                      : activePanel === 'subtitles'
                        ? `字幕与在线搜字幕`
                        : activePanel === 'audio'
                          ? `音轨切换（${audioTracks.length}）`
                          : activePanel === 'video'
                            ? '画面与片头跳过'
                            : activePanel === 'stats'
                              ? '实时播放参数'
                              : '播放倍速'
                }}
              </span>
            </div>

            <div class="flex items-center gap-1">
              <button
                v-if="activePanel === 'lines'"
                type="button"
                class="ghost-btn flex items-center gap-1 rounded-[7px] px-2 py-1 text-[11px]"
                :disabled="testingLines"
                @click="handleSpeedTestLines"
              >
                <RefreshCw class="h-3 w-3" :class="{ 'animate-spin text-[#E5B869]': testingLines }" />
                <span>{{ testingLines ? '测速中' : '测速' }}</span>
              </button>
              <button
                type="button"
                class="rounded-[7px] p-1 text-[#8C93A4] transition-colors hover:bg-white/[0.08] hover:text-[#EEF0F5]"
                title="收起侧栏 (Esc)"
                @click="activePanel = null"
              >
                <X class="h-4 w-4" />
              </button>
            </div>
          </div>

          <!-- Panel Body: Edge Lines -->
          <div v-if="activePanel === 'lines'" class="flex-1 space-y-2.5 overflow-y-auto p-3.5">
            <p class="text-[11px] leading-relaxed text-[#7E8597]">
              选择其他观影节点将自动保留当前观看秒数无缝续播。
            </p>

            <button
              v-for="line in activeProfile?.lines || []"
              :key="line.id"
              type="button"
              class="flex w-full items-center justify-between gap-2.5 rounded-[11px] border px-3 py-2.5 text-left transition-colors"
              :class="
                session.lineId === line.id
                  ? 'border-[#E5B869]/50 bg-[#171B25]'
                  : 'border-white/[0.06] bg-[#11141C] hover:border-white/[0.14]'
              "
              @click="switchNativeMpvLine(line.id, { forceSameLine: Boolean(session.lastError) })"
            >
              <div class="min-w-0 flex-1">
                <div class="flex items-center gap-1.5">
                  <Check v-if="session.lineId === line.id" class="h-3.5 w-3.5 shrink-0 text-[#E5B869]" />
                  <span
                    class="truncate text-xs font-medium"
                    :class="session.lineId === line.id ? 'text-[#F3D396]' : 'text-[#EEF0F5]'"
                  >
                    {{ line.name }}
                  </span>
                </div>
                <p class="mt-0.5 truncate text-[11px] text-[#6F7687]">{{ line.url }}</p>
              </div>
              <span
                v-if="latencies[line.id]"
                class="shrink-0 rounded-[6px] px-1.5 py-0.5 text-[11px] font-medium tabular-nums"
                :class="
                  latencies[line.id].ok
                    ? (latencies[line.id].ms || 0) < 150
                      ? 'bg-[#4CC38A]/12 text-[#4CC38A]'
                      : 'bg-[#E5B869]/15 text-[#F3D396]'
                    : 'bg-[#E5484D]/12 text-[#F28488]'
                "
              >
                {{ latencies[line.id].ok ? `${latencies[line.id].ms}ms` : '不可达' }}
              </span>
            </button>

            <button
              type="button"
              class="ghost-btn mt-2 flex w-full items-center justify-center gap-1.5 rounded-[10px] py-2 text-xs"
              @click="handleOpenLineManagerModal"
            >
              <SlidersHorizontal class="h-3.5 w-3.5 text-[#E5B869]" />
              <span>新增或管理观影线路</span>
            </button>
          </div>

          <!-- Panel Body: Episodes -->
          <div v-else-if="activePanel === 'episodes'" class="flex-1 space-y-2 overflow-y-auto p-3.5">
            <div v-if="session.episodesLoading" class="flex items-center gap-2 py-6 text-xs text-[#8C93A4]">
              <Loader2 class="h-4 w-4 animate-spin text-[#E5B869]" />
              <span>正在加载本季剧集列表...</span>
            </div>
            <button
              v-for="ep in session.episodes"
              :key="ep.Id"
              type="button"
              class="flex w-full items-center justify-between gap-2 rounded-[11px] border px-3 py-2.5 text-left transition-colors"
              :class="
                ep.Id === session.playback.item.Id
                  ? 'border-[#E5B869]/50 bg-[#171B25]'
                  : 'border-white/[0.06] bg-[#11141C] hover:border-white/[0.14]'
              "
              @click="playNativeMpvEpisode(ep)"
            >
              <div class="min-w-0 flex-1">
                <p
                  class="truncate text-xs font-medium"
                  :class="ep.Id === session.playback.item.Id ? 'text-[#F3D396]' : 'text-[#EEF0F5]'"
                >
                  第 {{ ep.IndexNumber ?? '?' }} 集 · {{ ep.Name }}
                </p>
                <p v-if="ep.RunTimeTicks" class="mt-0.5 text-[11px] text-[#7E8597]">
                  {{ formatRuntimeTicks(ep.RunTimeTicks) }}
                </p>
              </div>
              <Check v-if="ep.Id === session.playback.item.Id" class="h-3.5 w-3.5 shrink-0 text-[#E5B869]" />
            </button>
          </div>

          <!-- Panel Body: Subtitles (Local Mount + Live Tracks + Built-in Online Subtitle Search) -->
          <div v-else-if="activePanel === 'subtitles'" class="flex min-h-0 flex-1 flex-col">
            <!-- Sub-tab switcher -->
            <div class="grid grid-cols-2 gap-1.5 border-b border-white/[0.06] p-3">
              <button
                type="button"
                class="rounded-[9px] py-1.5 text-xs font-medium transition-colors"
                :class="
                  subtitlePanelTab === 'tracks'
                    ? 'bg-[#E5B869]/20 text-[#F3D396] ring-1 ring-[#E5B869]/45'
                    : 'bg-[#11141C] text-[#9AA1B2] hover:bg-[#171B25] hover:text-[#EEF0F5]'
                "
                @click="subtitlePanelTab = 'tracks'"
              >
                字幕轨道（{{ subTracks.length }}）
              </button>
              <button
                type="button"
                class="flex items-center justify-center gap-1 rounded-[9px] py-1.5 text-xs font-medium transition-colors"
                :class="
                  subtitlePanelTab === 'online'
                    ? 'bg-[#E5B869]/20 text-[#F3D396] ring-1 ring-[#E5B869]/45'
                    : 'bg-[#11141C] text-[#9AA1B2] hover:bg-[#171B25] hover:text-[#EEF0F5]'
                "
                @click="openOnlineSubtitleSearchTab"
              >
                <Search class="h-3 w-3" />
                <span>在线搜字幕</span>
              </button>
            </div>

            <!-- Tab 1: Tracks & Local Mount -->
            <div v-if="subtitlePanelTab === 'tracks'" class="flex-1 space-y-4 overflow-y-auto p-3.5">
              <div class="grid grid-cols-1 gap-2">
                <button
                  type="button"
                  class="gold-btn flex w-full items-center justify-center gap-1.5 rounded-[10px] px-3 py-2 text-xs"
                  @click="mountNativeMpvLocalSubtitle()"
                >
                  <Upload class="h-3.5 w-3.5" />
                  <span>挂载本地字幕（SRT / ASS / VTT）</span>
                </button>
                <button
                  type="button"
                  class="ghost-btn flex w-full items-center justify-center gap-1.5 rounded-[10px] px-3 py-1.5 text-xs"
                  @click="openOnlineSubtitleSearchTab"
                >
                  <Search class="h-3.5 w-3.5 text-[#E5B869]" />
                  <span>在线搜索并一键下载字幕</span>
                </button>
              </div>

              <!-- Subtitle Timing Offset -->
              <div class="space-y-2.5 rounded-[12px] border border-white/[0.06] bg-[#11141C] p-3">
                <div class="flex items-center justify-between text-xs">
                  <span class="font-medium text-[#D6DAE4]">字幕时间微调</span>
                  <span class="text-[11px] font-medium tabular-nums text-[#F3D396]">{{ subDelayLabel }}</span>
                </div>
                <div class="grid grid-cols-3 gap-1.5">
                  <button
                    type="button"
                    class="ghost-btn rounded-[8px] py-1.5 text-[11px]"
                    @click="adjustNativeMpvSubDelay(-0.5)"
                  >
                    提前 0.5 秒
                  </button>
                  <button
                    type="button"
                    class="ghost-btn rounded-[8px] py-1.5 text-[11px]"
                    @click="adjustNativeMpvSubDelay(0)"
                  >
                    重置同步
                  </button>
                  <button
                    type="button"
                    class="ghost-btn rounded-[8px] py-1.5 text-[11px]"
                    @click="adjustNativeMpvSubDelay(0.5)"
                  >
                    延后 0.5 秒
                  </button>
                </div>
              </div>

              <!-- Live Subtitle Tracks -->
              <div class="space-y-1.5">
                <p class="text-[11px] font-medium text-[#8C93A4]">可选字幕轨道</p>
                <button
                  type="button"
                  class="flex w-full items-center justify-between rounded-[10px] border px-3 py-2 text-left text-xs transition-colors"
                  :class="
                    session.sid === 'no' || session.sid === false
                      ? 'border-[#E5B869]/50 bg-[#171B25] text-[#F3D396]'
                      : 'border-white/[0.06] bg-[#11141C] text-[#C8CDD8] hover:border-white/[0.14]'
                  "
                  @click="selectNativeMpvSubTrack('no')"
                >
                  <span>关闭字幕</span>
                  <Check v-if="session.sid === 'no' || session.sid === false" class="h-3.5 w-3.5 text-[#E5B869]" />
                </button>

                <button
                  v-for="track in subTracks"
                  :key="`s-${track.id}`"
                  type="button"
                  class="flex w-full items-center justify-between gap-2 rounded-[10px] border px-3 py-2 text-left text-xs transition-colors"
                  :class="
                    isTrackSelected('sub', track)
                      ? 'border-[#E5B869]/50 bg-[#171B25] text-[#F3D396]'
                      : 'border-white/[0.06] bg-[#11141C] text-[#C8CDD8] hover:border-white/[0.14]'
                  "
                  @click="selectNativeMpvSubTrack(track.id)"
                >
                  <span class="min-w-0 flex-1 break-words leading-snug">{{ trackLabel(track, '字幕') }}</span>
                  <Check v-if="isTrackSelected('sub', track)" class="h-3.5 w-3.5 shrink-0 text-[#E5B869]" />
                </button>

                <p v-if="subTracks.length === 0" class="pt-1 text-[11px] leading-relaxed text-[#6F7687]">
                  影片起播后将自动读取文件内嵌字幕与外挂字幕，也可以直接拖入本地字幕文件或在线搜索下载。
                </p>
              </div>
            </div>

            <!-- Tab 2: Online Subtitle Search (Emby RemoteSearch) -->
            <div v-else class="flex-1 space-y-3 overflow-y-auto p-3.5">
              <div class="flex items-center gap-1.5">
                <button
                  v-for="opt in onlineSubLangOptions"
                  :key="opt.value"
                  type="button"
                  class="flex-1 rounded-[8px] border py-1.5 text-xs font-medium transition-colors"
                  :class="
                    onlineSubLang === opt.value
                      ? 'border-[#E5B869]/55 bg-[#191D28] text-[#F3D396]'
                      : 'border-white/[0.07] bg-[#11141C] text-[#9AA1B2] hover:text-[#EEF0F5]'
                  "
                  @click="
                    onlineSubLang = opt.value;
                    searchOnlineSubtitles();
                  "
                >
                  {{ opt.label }}
                </button>
                <button
                  type="button"
                  class="gold-btn flex h-8 items-center gap-1 rounded-[8px] px-2.5 text-xs"
                  :disabled="onlineSubSearching"
                  @click="searchOnlineSubtitles"
                >
                  <Loader2 v-if="onlineSubSearching" class="h-3.5 w-3.5 animate-spin" />
                  <Search v-else class="h-3.5 w-3.5" />
                  <span>搜索</span>
                </button>
              </div>

              <div v-if="onlineSubSearching" class="flex items-center justify-center gap-2 py-8 text-xs text-[#9AA1B2]">
                <Loader2 class="h-4 w-4 animate-spin text-[#E5B869]" />
                <span>正在通过影库检索在线字幕...</span>
              </div>

              <div
                v-else-if="onlineSubError"
                class="rounded-[11px] border border-[#E5484D]/25 bg-[#E5484D]/10 p-3 text-xs leading-relaxed text-[#F28488]"
              >
                {{ onlineSubError }}
              </div>

              <div
                v-else-if="onlineSubSearchedOnce && onlineSubResults.length === 0"
                class="rounded-[11px] border border-white/[0.06] bg-[#11141C] p-3.5 text-xs leading-relaxed text-[#8C93A4]"
              >
                暂未检索到匹配的在线字幕。可尝试切换语言，或检查影库服务端是否已安装在线字幕插件。
              </div>

              <div v-else class="space-y-2">
                <div
                  v-for="(sub, idx) in onlineSubResults"
                  :key="sub.Id || idx"
                  class="rounded-[11px] border border-white/[0.07] bg-[#11141C] p-2.5"
                >
                  <p class="break-words text-xs font-medium leading-snug text-[#EEF0F5]">
                    {{ sub.Name || '在线匹配字幕' }}
                  </p>
                  <div class="mt-1.5 flex flex-wrap items-center gap-1.5 text-[10px] text-[#8C93A4]">
                    <span
                      v-if="sub.Format"
                      class="rounded bg-white/[0.08] px-1.5 py-0.5 font-medium uppercase text-[#D6DAE4]"
                    >
                      {{ sub.Format }}
                    </span>
                    <span
                      v-if="sub.IsHashMatch"
                      class="rounded bg-[#4CC38A]/15 px-1.5 py-0.5 font-medium text-[#4CC38A]"
                    >
                      精准匹配
                    </span>
                    <span v-if="sub.ProviderName">{{ sub.ProviderName }}</span>
                    <span v-if="sub.DownloadCount" class="tabular-nums">{{ sub.DownloadCount }} 次下载</span>
                  </div>
                  <button
                    type="button"
                    class="mt-2 flex w-full items-center justify-center gap-1.5 rounded-[8px] py-1.5 text-[11px] font-medium transition-colors"
                    :class="
                      sub.Id && downloadedSubIds.includes(sub.Id)
                        ? 'border border-[#4CC38A]/35 bg-[#4CC38A]/12 text-[#4CC38A]'
                        : 'gold-btn'
                    "
                    :disabled="Boolean(downloadingSubId)"
                    @click="downloadAndApplyOnlineSubtitle(sub)"
                  >
                    <Loader2 v-if="downloadingSubId === sub.Id" class="h-3.5 w-3.5 animate-spin" />
                    <Check v-else-if="sub.Id && downloadedSubIds.includes(sub.Id)" class="h-3.5 w-3.5" />
                    <Download v-else class="h-3.5 w-3.5" />
                    <span>
                      {{
                        downloadingSubId === sub.Id
                          ? '正在下载并加载...'
                          : sub.Id && downloadedSubIds.includes(sub.Id)
                            ? '已下载并应用'
                            : '一键下载并应用'
                      }}
                    </span>
                  </button>
                </div>
              </div>
            </div>
          </div>

          <!-- Panel Body: Audio Tracks -->
          <div v-else-if="activePanel === 'audio'" class="flex-1 space-y-2 overflow-y-auto p-3.5">
            <p class="text-[11px] text-[#7E8597]">
              内置引擎原生解码全景声、次时代多声道与无损音轨，点击即可即时切换。
            </p>
            <button
              v-for="track in audioTracks"
              :key="`a-${track.id}`"
              type="button"
              class="flex w-full items-center justify-between gap-2 rounded-[10px] border px-3 py-2.5 text-left text-xs transition-colors"
              :class="
                isTrackSelected('audio', track)
                  ? 'border-[#E5B869]/50 bg-[#171B25] text-[#F3D396]'
                  : 'border-white/[0.06] bg-[#11141C] text-[#C8CDD8] hover:border-white/[0.14]'
              "
              @click="selectNativeMpvAudioTrack(track.id)"
            >
              <span class="min-w-0 flex-1 break-words leading-snug">{{ trackLabel(track, '音轨') }}</span>
              <Check v-if="isTrackSelected('audio', track)" class="h-3.5 w-3.5 shrink-0 text-[#E5B869]" />
            </button>

            <p v-if="audioTracks.length === 0" class="pt-2 text-[11px] text-[#6F7687]">
              影片加载完成后将自动列出全部可选音轨。
            </p>
          </div>

          <!-- Panel Body: Video Geometry + Skip Intro/Outro Settings -->
          <div v-else-if="activePanel === 'video'" class="flex-1 space-y-4 overflow-y-auto p-3.5">
            <!-- Aspect Ratio -->
            <div class="space-y-2">
              <div class="flex items-center justify-between">
                <p class="text-xs font-medium text-[#D6DAE4]">画面比例</p>
                <button
                  v-if="hasCustomGeometry"
                  type="button"
                  class="text-[11px] text-[#E5B869] hover:underline"
                  @click="resetVideoGeometry"
                >
                  恢复默认
                </button>
              </div>
              <div class="grid grid-cols-2 gap-1.5">
                <button
                  v-for="opt in aspectOptions"
                  :key="opt.value"
                  type="button"
                  class="flex items-center justify-between rounded-[9px] border px-3 py-2 text-xs font-medium transition-colors"
                  :class="
                    videoAspect === opt.value
                      ? 'border-[#E5B869]/55 bg-[#171B25] text-[#F3D396]'
                      : 'border-white/[0.06] bg-[#11141C] text-[#C8CDD8] hover:border-white/[0.14]'
                  "
                  @click="applyVideoAspect(opt.value)"
                >
                  <span>{{ opt.label }}</span>
                  <Check v-if="videoAspect === opt.value" class="h-3.5 w-3.5 text-[#E5B869]" />
                </button>
              </div>
            </div>

            <!-- Zoom -->
            <div class="space-y-2">
              <p class="text-xs font-medium text-[#D6DAE4]">画面缩放</p>
              <div class="grid grid-cols-4 gap-1.5">
                <button
                  v-for="pct in zoomOptions"
                  :key="pct"
                  type="button"
                  class="rounded-[9px] border py-2 text-xs font-medium tabular-nums transition-colors"
                  :class="
                    videoZoomPct === pct
                      ? 'border-[#E5B869]/55 bg-[#171B25] text-[#F3D396]'
                      : 'border-white/[0.06] bg-[#11141C] text-[#C8CDD8] hover:border-white/[0.14]'
                  "
                  @click="applyVideoZoom(pct)"
                >
                  {{ pct }}%
                </button>
              </div>
            </div>

            <!-- Rotate -->
            <div class="space-y-2">
              <p class="text-xs font-medium text-[#D6DAE4]">画面旋转</p>
              <div class="grid grid-cols-4 gap-1.5">
                <button
                  v-for="deg in rotateOptions"
                  :key="deg"
                  type="button"
                  class="rounded-[9px] border py-2 text-xs font-medium tabular-nums transition-colors"
                  :class="
                    videoRotateDeg === deg
                      ? 'border-[#E5B869]/55 bg-[#171B25] text-[#F3D396]'
                      : 'border-white/[0.06] bg-[#11141C] text-[#C8CDD8] hover:border-white/[0.14]'
                  "
                  @click="applyVideoRotate(deg)"
                >
                  {{ deg }}°
                </button>
              </div>
            </div>

            <!-- Skip Intro / Outro Per-Series Settings -->
            <div class="space-y-3 rounded-[12px] border border-white/[0.07] bg-[#11141C] p-3">
              <div class="flex items-center justify-between gap-2">
                <div>
                  <p class="text-xs font-semibold text-[#EEF0F5]">跳过片头 / 片尾</p>
                  <p class="mt-0.5 text-[10px] text-[#7E8597]">
                    按当前剧集记忆设置，按 S 键一键跳过
                  </p>
                </div>
                <button
                  type="button"
                  role="switch"
                  :aria-checked="skipEnabled"
                  class="relative h-5 w-10 shrink-0 rounded-full transition-colors"
                  :class="skipEnabled ? 'bg-[#E5B869]' : 'bg-white/20'"
                  @click="toggleSkipEnabled"
                >
                  <span
                    class="absolute top-0.5 h-4 w-4 rounded-full bg-white shadow transition-transform"
                    :class="skipEnabled ? 'translate-x-5' : 'translate-x-0.5'"
                  />
                </button>
              </div>

              <p
                v-if="chapterDetectedLabel"
                class="rounded-[8px] bg-[#E5B869]/12 px-2.5 py-1.5 text-[10px] text-[#F3D396]"
              >
                {{ chapterDetectedLabel }}
              </p>

              <div class="space-y-2">
                <div class="flex items-center justify-between text-xs">
                  <span class="text-[#9AA1B2]">片头时长</span>
                  <div class="flex items-center gap-1.5">
                    <button
                      type="button"
                      class="ghost-btn rounded-[7px] px-2 py-0.5 text-[11px]"
                      @click="adjustSkipIntroSec(-15)"
                    >
                      -15s
                    </button>
                    <span class="w-12 text-center text-xs font-medium tabular-nums text-[#F3D396]">
                      {{ skipIntroSec }} 秒
                    </span>
                    <button
                      type="button"
                      class="ghost-btn rounded-[7px] px-2 py-0.5 text-[11px]"
                      @click="adjustSkipIntroSec(15)"
                    >
                      +15s
                    </button>
                  </div>
                </div>

                <div class="flex items-center justify-between text-xs">
                  <span class="text-[#9AA1B2]">片尾时长</span>
                  <div class="flex items-center gap-1.5">
                    <button
                      type="button"
                      class="ghost-btn rounded-[7px] px-2 py-0.5 text-[11px]"
                      @click="adjustSkipOutroSec(-15)"
                    >
                      -15s
                    </button>
                    <span class="w-12 text-center text-xs font-medium tabular-nums text-[#F3D396]">
                      {{ skipOutroSec }} 秒
                    </span>
                    <button
                      type="button"
                      class="ghost-btn rounded-[7px] px-2 py-0.5 text-[11px]"
                      @click="adjustSkipOutroSec(15)"
                    >
                      +15s
                    </button>
                  </div>
                </div>
              </div>
            </div>
          </div>

          <!-- Panel Body: Live Telemetry Stats -->
          <div v-else-if="activePanel === 'stats'" class="flex-1 overflow-y-auto p-3.5">
            <PlayerStatsOverlay :visible="true" variant="docked" :stats="mpvStatsInfo" />
          </div>

          <!-- Panel Body: Speed -->
          <div v-else-if="activePanel === 'speed'" class="flex-1 space-y-2 overflow-y-auto p-3.5">
            <button
              v-for="rate in speedOptions"
              :key="rate"
              type="button"
              class="flex w-full items-center justify-between rounded-[10px] border px-3.5 py-2.5 text-xs font-medium tabular-nums transition-colors"
              :class="
                Math.abs(session.speed - rate) < 0.05
                  ? 'border-[#E5B869]/50 bg-[#171B25] text-[#F3D396]'
                  : 'border-white/[0.06] bg-[#11141C] text-[#C8CDD8] hover:border-white/[0.14]'
              "
              @click="handleSetSpeed(rate)"
            >
              <span>{{ rate === 1 ? '1.0x（正常速度）' : `${rate}x` }}</span>
              <Check v-if="Math.abs(session.speed - rate) < 0.05" class="h-3.5 w-3.5 text-[#E5B869]" />
            </button>
          </div>
        </aside>
      </div>

      <!-- Fullscreen Bottom Wake Strip (6px black strip outside mpvHostWin so mouse to bottom edge ALWAYS wakes chrome) -->
      <div
        v-if="isChromeAutoHidden"
        class="h-[6px] w-full shrink-0 bg-black"
        @mouseenter="revealFullscreenChrome"
        @mousemove="revealFullscreenChrome"
      />

      <!-- Bottom Cinema Control Dock (100% outside stageRef, zero HWND overlap) -->
      <footer
        v-else
        class="shrink-0 border-t border-white/[0.06] bg-[#0B0D12] px-5 pt-1.5 pb-3.5"
        @mouseenter="handleChromeMouseEnter"
        @mousemove="revealFullscreenChrome"
        @mouseleave="handleChromeMouseLeave"
      >
        <!-- Non-overlapping Skip Intro / Skip Outro Action Pill Row (sits inside bottom dock above timeline) -->
        <div
          v-if="showSkipIntroPill || showSkipOutroPill"
          class="mb-1 flex items-center justify-between gap-2 pt-0.5"
        >
          <span class="text-[11px] text-[#7E8597]">
            {{ showSkipIntroPill ? '当前处于片头区间' : '即将进入片尾区间' }}
          </span>
          <button
            v-if="showSkipIntroPill"
            type="button"
            class="gold-btn flex items-center gap-1.5 rounded-full px-3 py-1 text-xs shadow-md"
            @click="handleSkipIntroNow"
          >
            <FastForward class="h-3.5 w-3.5" />
            <span>跳过片头 (+{{ skipIntroDeltaSec }}s)</span>
            <kbd class="rounded bg-black/20 px-1 py-0.5 font-mono text-[10px]">S</kbd>
          </button>
          <button
            v-else-if="showSkipOutroPill"
            type="button"
            class="gold-btn flex items-center gap-1.5 rounded-full px-3 py-1 text-xs shadow-md"
            @click="handleSkipOutroNow"
          >
            <SkipForward class="h-3.5 w-3.5" />
            <span>跳过片尾 · 下一集</span>
            <kbd class="rounded bg-black/20 px-1 py-0.5 font-mono text-[10px]">S</kbd>
          </button>
        </div>

        <!-- Interactive Champagne-Gold Timeline Scrubber -->
        <div
          ref="scrubberRef"
          class="group relative flex h-9 cursor-pointer items-end pb-2 touch-none"
          :class="{ 'pointer-events-none opacity-45': !session.duration }"
          @pointerenter="hoveringScrub = true"
          @pointerleave="hoveringScrub = false"
          @pointermove="handleScrubPointerMove"
          @pointerdown="handleScrubPointerDown"
          @pointerup="handleScrubPointerUp"
        >
          <!-- Hover Timestamp Pill (100% inside bottom dock above bar, never clipped by HWND) -->
          <div
            v-if="(hoveringScrub || draggingScrub) && session.duration > 0"
            class="pointer-events-none absolute top-0 -translate-x-1/2 rounded-[6px] border border-[#E5B869]/35 bg-[#161A24] px-2 py-0.5 text-[10px] font-medium leading-tight tabular-nums text-[#F3D396] shadow-lg"
            :style="{ left: `${Math.min(95, Math.max(5, hoverScrubPercent))}%` }"
          >
            {{ formatClock(hoverScrubSec) }}
          </div>

          <div class="relative h-1.5 w-full rounded-full bg-white/[0.12] transition-all group-hover:h-2">
            <div
              class="absolute inset-y-0 left-0 rounded-full bg-[#E5B869]"
              :style="{ width: `${progressPercent}%` }"
            />
            <div
              class="absolute top-1/2 h-3.5 w-3.5 -translate-x-1/2 -translate-y-1/2 rounded-full border-2 border-[#0B0D12] bg-[#F3D396] shadow-[0_0_10px_rgba(229,184,105,0.65)] transition-transform group-hover:scale-110"
              :style="{ left: `${progressPercent}%` }"
            />
          </div>
        </div>

        <!-- Bottom Control Buttons Row -->
        <div class="mt-1.5 flex flex-wrap items-center justify-between gap-3">
          <!-- Left: Transport + Clock -->
          <div class="flex items-center gap-1.5">
            <button
              v-if="isEpisode && prevEpisode"
              type="button"
              class="ghost-btn flex h-8 w-8 items-center justify-center rounded-[9px]"
              title="播放上一集 (P)"
              @click="playNativeMpvEpisode(prevEpisode)"
            >
              <SkipBack class="h-3.5 w-3.5" />
            </button>

            <button
              type="button"
              class="ghost-btn flex h-8 w-8 items-center justify-center rounded-[9px]"
              title="快退 10 秒 (←)"
              @click="handleSeekRelative(-10)"
            >
              <RotateCcw class="h-3.5 w-3.5" />
            </button>

            <button
              type="button"
              class="gold-btn flex h-9 w-9 items-center justify-center rounded-full"
              :title="session.paused || session.eofReached ? '播放 (Space)' : '暂停 (Space)'"
              @click="handleTogglePause"
            >
              <Play v-if="session.paused || session.eofReached" class="ml-0.5 h-4 w-4 fill-current" />
              <Pause v-else class="h-4 w-4 fill-current" />
            </button>

            <button
              type="button"
              class="ghost-btn flex h-8 w-8 items-center justify-center rounded-[9px]"
              title="快进 10 秒 (→)"
              @click="handleSeekRelative(10)"
            >
              <RotateCw class="h-3.5 w-3.5" />
            </button>

            <button
              v-if="isEpisode && nextEpisode"
              type="button"
              class="ghost-btn flex h-8 w-8 items-center justify-center rounded-[9px]"
              title="播放下一集 (N)"
              @click="playNativeMpvEpisode(nextEpisode)"
            >
              <SkipForward class="h-3.5 w-3.5" />
            </button>

            <span class="ml-2 text-xs font-medium tabular-nums text-[#A0A7B7]">
              {{ formatClock(effectiveTimeSec) }}
              <span class="mx-1 text-[#5E6577]">/</span>
              <span class="text-[#7E8597]">
                {{ session.duration > 0 ? formatClock(session.duration) : '--:--' }}
              </span>
            </span>
          </div>

          <!-- Right: Panels + Volume + Fullscreen -->
          <div class="flex flex-wrap items-center gap-1.5">
            <button
              v-if="isEpisode && session.episodes.length > 0"
              type="button"
              class="flex h-8 items-center gap-1.5 rounded-[9px] border px-2.5 text-xs font-medium transition-colors"
              :class="
                activePanel === 'episodes'
                  ? 'border-[#E5B869]/55 bg-[#191D28] text-[#F3D396]'
                  : 'border-white/[0.08] bg-[#141822] text-[#D6DAE4] hover:border-white/[0.15]'
              "
              @click="togglePanel('episodes')"
            >
              <ListVideo class="h-3.5 w-3.5 text-[#E5B869]" />
              <span>选集</span>
            </button>

            <button
              type="button"
              class="flex h-8 items-center gap-1.5 rounded-[9px] border px-2.5 text-xs font-medium transition-colors"
              :class="
                activePanel === 'subtitles'
                  ? 'border-[#E5B869]/55 bg-[#191D28] text-[#F3D396]'
                  : 'border-white/[0.08] bg-[#141822] text-[#D6DAE4] hover:border-white/[0.15]'
              "
              @click="togglePanel('subtitles')"
            >
              <Subtitles class="h-3.5 w-3.5 text-[#E5B869]" />
              <span>字幕</span>
              <span
                v-if="subTracks.length > 0"
                class="rounded-[5px] bg-white/[0.08] px-1 text-[10px] tabular-nums text-[#A0A7B7]"
              >
                {{ subTracks.length }}
              </span>
            </button>

            <button
              type="button"
              class="flex h-8 items-center gap-1.5 rounded-[9px] border px-2.5 text-xs font-medium transition-colors"
              :class="
                activePanel === 'audio'
                  ? 'border-[#E5B869]/55 bg-[#191D28] text-[#F3D396]'
                  : 'border-white/[0.08] bg-[#141822] text-[#D6DAE4] hover:border-white/[0.15]'
              "
              @click="togglePanel('audio')"
            >
              <Headphones class="h-3.5 w-3.5 text-[#E5B869]" />
              <span>音轨</span>
              <span
                v-if="audioTracks.length > 0"
                class="rounded-[5px] bg-white/[0.08] px-1 text-[10px] tabular-nums text-[#A0A7B7]"
              >
                {{ audioTracks.length }}
              </span>
            </button>

            <button
              type="button"
              class="flex h-8 items-center gap-1.5 rounded-[9px] border px-2.5 text-xs font-medium transition-colors"
              :class="
                activePanel === 'video' || hasCustomGeometry
                  ? 'border-[#E5B869]/55 bg-[#191D28] text-[#F3D396]'
                  : 'border-white/[0.08] bg-[#141822] text-[#D6DAE4] hover:border-white/[0.15]'
              "
              title="画面比例、缩放、旋转与跳过片头设置"
              @click="togglePanel('video')"
            >
              <Monitor class="h-3.5 w-3.5 text-[#E5B869]" />
              <span>画面</span>
            </button>

            <button
              type="button"
              class="flex h-8 items-center gap-1.5 rounded-[9px] border px-2.5 text-xs font-medium tabular-nums transition-colors"
              :class="
                activePanel === 'speed'
                  ? 'border-[#E5B869]/55 bg-[#191D28] text-[#F3D396]'
                  : 'border-white/[0.08] bg-[#141822] text-[#D6DAE4] hover:border-white/[0.15]'
              "
              @click="togglePanel('speed')"
            >
              <Gauge class="h-3.5 w-3.5 text-[#E5B869]" />
              <span>{{ session.speed }}x</span>
            </button>

            <!-- Volume -->
            <div class="ml-1 hidden items-center gap-1.5 sm:flex">
              <button
                type="button"
                class="ghost-btn flex h-8 w-8 items-center justify-center rounded-[9px]"
                :title="session.volume === 0 ? '取消静音 (M)' : '静音 (M)'"
                @click="handleToggleMute"
              >
                <VolumeX v-if="session.volume === 0" class="h-4 w-4 text-[#8C93A4]" />
                <Volume1 v-else-if="session.volume < 55" class="h-4 w-4 text-[#E5B869]" />
                <Volume2 v-else class="h-4 w-4 text-[#E5B869]" />
              </button>
              <input
                type="range"
                min="0"
                max="130"
                :value="session.volume"
                class="h-1.5 w-20 cursor-pointer appearance-none rounded-full bg-white/12 accent-[#E5B869]"
                @input="handleVolumeInput"
              />
              <span class="w-8 text-right text-[11px] tabular-nums text-[#8C93A4]">
                {{ session.volume }}%
              </span>
            </div>

            <button
              type="button"
              class="ghost-btn flex h-8 w-8 items-center justify-center rounded-[9px]"
              :title="isFullscreen ? '退出全屏 (F)' : '全屏观影 (F)'"
              @click="handleToggleFullscreen"
            >
              <Minimize v-if="isFullscreen" class="h-3.5 w-3.5 text-[#E5B869]" />
              <Maximize v-else class="h-3.5 w-3.5 text-[#D6DAE4]" />
            </button>
          </div>
        </div>
      </footer>

      <!-- Dragging Local Subtitle Indicator Bar -->
      <div
        v-if="isDraggingSubFile"
        class="pointer-events-none fixed inset-x-0 bottom-24 z-[95] flex justify-center px-4"
      >
        <div
          class="flex items-center gap-2 rounded-full border border-[#E5B869]/65 bg-[#101319]/95 px-5 py-2.5 text-xs font-medium text-[#F3D396] shadow-2xl backdrop-blur-xl"
        >
          <Upload class="h-4 w-4 text-[#E5B869]" />
          <span>松手即可挂载本地字幕文件（SRT / ASS / VTT）</span>
        </div>
      </div>

      <!-- Shortcuts Help Modal (automatically hides mpvHostWin while open -> zero z-order overlap!) -->
      <ShortcutsHelpModal :open="showShortcutsModal" @close="showShortcutsModal = false" />
    </div>
  </Teleport>
</template>
