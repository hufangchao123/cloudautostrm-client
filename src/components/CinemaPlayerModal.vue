<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import Hls from 'hls.js';
import {
  Activity,
  AlertCircle,
  ArrowLeft,
  Check,
  ChevronDown,
  Copy,
  Download,
  ExternalLink,
  FastForward,
  Headphones,
  HelpCircle,
  ListVideo,
  Loader2,
  Maximize,
  Minimize,
  Monitor,
  Pause,
  PictureInPicture2,
  Play,
  Radio,
  RefreshCw,
  RotateCcw,
  RotateCw,
  Search,
  SkipBack,
  SkipForward,
  Subtitles,
  Upload,
  Volume1,
  Volume2,
  VolumeX,
  X,
} from 'lucide-vue-next';
import {
  activeLine,
  activePlayback,
  activeProfile,
  authContext,
  closeBuiltInPlayer,
  copyPlaybackDirectLink,
  latencies,
  openBuiltInPlayer,
  platformKind,
  playWithExternalPlayer,
  preferredPlayMode,
  pushToast,
  switchActiveLine,
} from '@/stores/appState';
import {
  buildEmbyHeaders,
  fetchSeasonEpisodes,
  formatRuntimeTicks,
  getItemBackdropUrl,
  normalizeBaseUrl,
  remapStreamUrlToLine,
  reportPlaybackEvent,
} from '@/services/emby';
import { platformRequest } from '@/services/platform';
import type { EmbyItem, EmbyMediaStream } from '@/types/media';
import {
  findActiveSubtitleLines,
  formatSubtitleClock,
  parseSubtitleFile,
  parseSubtitleText,
  type SubtitleCue,
} from '@/utils/subtitles';
import PlayerStatsOverlay, { type PlayerStatsInfo } from '@/components/PlayerStatsOverlay.vue';
import ShortcutsHelpModal from '@/components/ShortcutsHelpModal.vue';

/* ------------------------------------------------------------------ */
/* DOM 引用与基础播放状态                                              */
/* ------------------------------------------------------------------ */

const playerRootRef = ref<HTMLDivElement | null>(null);
const videoRef = ref<HTMLVideoElement | null>(null);
const fileInputRef = ref<HTMLInputElement | null>(null);
const progressBarRef = ref<HTMLDivElement | null>(null);

/** 播放模式：原画直连 / 兼容流畅 */
const playMode = ref<'direct' | 'compat'>(preferredPlayMode.value === 'compat' ? 'compat' : 'direct');
/** 播放倍速 */
const playbackRate = ref<number>(1);
/** 播放状态 */
const isPlaying = ref<boolean>(false);
const currentTime = ref<number>(0);
const duration = ref<number>(0);
const bufferedEnd = ref<number>(0);
const volume = ref<number>(1);
const muted = ref<boolean>(false);

/** 加载与错误提示 */
const statusHint = ref<string>('正在准备播放');
const errorText = ref<string>('');
const switchedFallbackOnce = ref<boolean>(false);
const startedReported = ref<boolean>(false);

/** 音轨切换保留进度状态 */
const selectedAudioIndex = ref<number | null>(null);
const pendingAudioSeekSec = ref<number | null>(null);
const pendingAudioItemId = ref<string>('');
const pendingForceCompat = ref<boolean>(false);

/** 顶部/底部控制栏自动隐藏 */
const IDLE_MS = 3000;
const controlsVisible = ref<boolean>(true);
const pointerHidden = ref<boolean>(false);

/** 菜单与抽屉展开状态 */
const showLineMenu = ref<boolean>(false);
const showSpeedMenu = ref<boolean>(false);
const showSubtitlePanel = ref<boolean>(false);
const showAudioMenu = ref<boolean>(false);
const showAspectMenu = ref<boolean>(false);
const showEpisodeDrawer = ref<boolean>(false);
const showStatsOverlay = ref<boolean>(false);
const showShortcutsModal = ref<boolean>(false);

/** 画面比例、缩放与旋转 */
type AspectMode = 'fit' | 'fill' | 'stretch';
const aspectMode = ref<AspectMode>('fit');
const videoZoom = ref<number>(1);
const videoRotate = ref<number>(0);

/** 移动端触控手势（左侧亮度 / 右侧音量 / 横向快进 / 长按 2.0x） */
const softwareBrightness = ref<number>(1);
const isSpeedBoosting = ref<boolean>(false);
type TouchGestureMode = 'idle' | 'pending' | 'brightness' | 'volume' | 'seek' | 'speed_boost';
let touchMode: TouchGestureMode = 'idle';
let touchStartX = 0;
let touchStartY = 0;
let touchStageWidth = 1;
let touchStageHeight = 1;
let touchInitialBrightness = 1;
let touchInitialVolume = 1;
let touchInitialTime = 0;
let touchSeekTarget = 0;
let preBoostSpeed = 1;
let longPressTimer: number | null = null;
let suppressNextClickUntil = 0;

/** 跳过片头 / 片尾（Emby Chapters + 按剧集记忆 cas_skip_prefs_v1） */
const SKIP_PREFS_STORAGE_KEY = 'cas_skip_prefs_v1';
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
const skipEnabled = ref<boolean>(false);
const skipIntroSec = ref<number>(90);
const skipOutroSec = ref<number>(120);
const skipHasCustomPref = ref<boolean>(false);
const chapterIntroStart = ref<number | null>(null);
const chapterIntroEnd = ref<number | null>(null);
const chapterOutroStart = ref<number | null>(null);
const chapterDetectedLabel = ref<string>('');
let chapterFetchSeq = 0;

/** 在线字幕搜索状态（内嵌于字幕弹窗） */
type SubtitlePopoverTab = 'settings' | 'online';
interface EmbyRemoteSubtitle {
  Id?: string;
  Name?: string;
  ProviderName?: string;
  Format?: string;
  Language?: string;
  DownloadCount?: number;
  IsHashMatch?: boolean;
}
const subtitlePopoverTab = ref<SubtitlePopoverTab>('settings');
const onlineSubLang = ref<string>('chi');
const onlineSubSearching = ref<boolean>(false);
const onlineSubSearchedOnce = ref<boolean>(false);
const onlineSubResults = ref<EmbyRemoteSubtitle[]>([]);
const onlineSubError = ref<string>('');
const downloadingSubId = ref<string>('');
const downloadedSubIds = ref<string[]>([]);
let onlineSubSearchSeq = 0;

/** 全屏状态 */
const isFullscreen = ref<boolean>(false);

/** 中央手势提示条 */
const hudVisible = ref<boolean>(false);
const hudText = ref<string>('');

/** 进度条拖拽与悬停预览状态 */
const hoveringProgress = ref<boolean>(false);
const draggingProgress = ref<boolean>(false);
const hoverProgressSec = ref<number>(0);
const displayedTime = ref<number>(0);

/** 本地字幕拖拽蒙层状态 */
const isDraggingFiles = ref<boolean>(false);
let dragDepth = 0;

/** 剧集列表与自动连播倒计时 */
const episodeList = ref<EmbyItem[]>([]);
const episodeListLoading = ref<boolean>(false);
const episodeListLoaded = ref<boolean>(false);
const nextEpisodeCountdown = ref<number>(0);
const nextCountdownTotal = ref<number>(15);
const showNextEpisodePrompt = ref<boolean>(false);
const nextPromptDismissed = ref<boolean>(false);

/** 字幕状态 */
interface LoadedSubtitleTrack {
  id: string;
  label: string;
  source: 'server' | 'local';
  cues: SubtitleCue[];
  detectedEncoding: string;
}

type SubtitleSize = 'sm' | 'md' | 'lg' | 'xl';

const subtitleTracks = ref<LoadedSubtitleTrack[]>([]);
const activeSubtitleId = ref<string>('');
const loadingSubtitleId = ref<string>('');
const subtitleSize = ref<SubtitleSize>('md');
const subtitleBgEnabled = ref<boolean>(false);
/** 字幕时间偏移（秒，正值延后显示） */
const subtitleOffset = ref<number>(0);

/** 内部句柄与防竞态序号 */
let hlsInstance: Hls | null = null;
let progressTimer: number | null = null;
let idleTimer: number | null = null;
let hudTimer: number | null = null;
let nextEpTimer: number | null = null;
let singleClickTimer: number | null = null;
let pendingMountTimer: number | null = null;
let pendingMetadataHandler: (() => void) | null = null;
let activePointerId: number | null = null;
let episodeFetchSeq = 0;
let subtitleFetchSeq = 0;

/* ------------------------------------------------------------------ */
/* 派生数据                                                            */
/* ------------------------------------------------------------------ */

const isDesktopWindow = computed<boolean>(() => platformKind.value === 'windows');

const availableLines = computed(() => activeProfile.value?.lines || []);

const currentDirectUrl = computed<string>(() => {
  const pb = activePlayback.value;
  const ctx = authContext.value;
  if (!pb || !ctx) return '';
  return remapStreamUrlToLine(pb.directUrl, ctx.baseUrl, ctx.accessToken, ctx.userId);
});

const currentHlsUrl = computed<string>(() => {
  const pb = activePlayback.value;
  const ctx = authContext.value;
  if (!pb || !ctx) return '';
  return remapStreamUrlToLine(pb.hlsUrl, ctx.baseUrl, ctx.accessToken, ctx.userId);
});

const mediaStreams = computed<EmbyMediaStream[]>(() => {
  const pb = activePlayback.value;
  if (!pb) return [];
  return pb.mediaSource.MediaStreams || [];
});

const audioStreams = computed<EmbyMediaStream[]>(() =>
  mediaStreams.value.filter((s) => s && s.Type === 'Audio')
);

const subtitleStreams = computed<EmbyMediaStream[]>(() =>
  mediaStreams.value.filter((s) => s && s.Type === 'Subtitle')
);

const localSubtitleTracks = computed<LoadedSubtitleTrack[]>(() =>
  subtitleTracks.value.filter((t) => t.source === 'local')
);

const currentAudioIndex = computed<number>(() => {
  if (!activePlayback.value || audioStreams.value.length === 0) return -1;
  if (
    selectedAudioIndex.value !== null &&
    audioStreams.value.some((s) => s.Index === selectedAudioIndex.value)
  ) {
    return selectedAudioIndex.value;
  }
  const def = audioStreams.value.find((s) => s.IsDefault);
  return def ? def.Index : audioStreams.value[0].Index;
});

const isEpisode = computed<boolean>(() => activePlayback.value?.item.Type === 'Episode');

const currentEpisodeIndex = computed<number>(() => {
  const cur = activePlayback.value?.item;
  if (!cur) return -1;
  return episodeList.value.findIndex((ep) => ep.Id === cur.Id);
});

const prevEpisode = computed<EmbyItem | null>(() => {
  const idx = currentEpisodeIndex.value;
  return idx > 0 ? episodeList.value[idx - 1] : null;
});

const nextEpisode = computed<EmbyItem | null>(() => {
  const idx = currentEpisodeIndex.value;
  return idx >= 0 && idx < episodeList.value.length - 1 ? episodeList.value[idx + 1] : null;
});

const activeSubtitleCues = computed<SubtitleCue[]>(() => {
  if (!activeSubtitleId.value) return [];
  const track = subtitleTracks.value.find((t) => t.id === activeSubtitleId.value);
  return track ? track.cues : [];
});

const activeSubtitleLines = computed<string[]>(() => {
  const cues = activeSubtitleCues.value;
  if (cues.length === 0) return [];
  const t = currentTime.value - subtitleOffset.value;
  return findActiveSubtitleLines(cues, t).map((c) => c.text);
});

const subtitleSizeClass = computed<string>(() => {
  switch (subtitleSize.value) {
    case 'sm':
      return 'text-[15px] sm:text-[18px] leading-snug';
    case 'lg':
      return 'text-[24px] sm:text-[30px] leading-snug';
    case 'xl':
      return 'text-[30px] sm:text-[38px] leading-tight';
    case 'md':
    default:
      return 'text-[19px] sm:text-[24px] leading-snug';
  }
});

const subtitleLiftClass = computed<string>(() =>
  controlsVisible.value ? 'bottom-[116px] sm:bottom-[130px]' : 'bottom-[34px] sm:bottom-[46px]'
);

const pipSupported = computed<boolean>(() => {
  if (typeof document === 'undefined') return false;
  return Boolean(
    (document as Document & { pictureInPictureEnabled?: boolean }).pictureInPictureEnabled
  );
});

const isBuffering = computed<boolean>(() => Boolean(statusHint.value) && !errorText.value);

const progressPercent = computed<number>(() => {
  if (!duration.value || duration.value <= 0) return 0;
  return Math.max(0, Math.min(100, (displayedTime.value / duration.value) * 100));
});

const bufferedPercent = computed<number>(() => {
  if (!duration.value || duration.value <= 0) return 0;
  return Math.max(0, Math.min(100, (bufferedEnd.value / duration.value) * 100));
});

const hoverPercent = computed<number>(() => {
  if (!duration.value || duration.value <= 0) return 0;
  return Math.max(0, Math.min(100, (hoverProgressSec.value / duration.value) * 100));
});

const hoverTooltipLeftPercent = computed<number>(() =>
  Math.max(4, Math.min(96, hoverPercent.value))
);

const showScrubPreview = computed<boolean>(
  () => (hoveringProgress.value || draggingProgress.value) && duration.value > 0
);

const currentTimeLabel = computed<string>(() => formatSubtitleClock(displayedTime.value));

const durationLabel = computed<string>(() => {
  const v = videoRef.value?.duration;
  if (v && Number.isFinite(v) && v > 0) return formatSubtitleClock(v);
  return formatSubtitleClock(duration.value);
});

const hoverTimeLabel = computed<string>(() => formatSubtitleClock(hoverProgressSec.value));

const nextCountdownProgress = computed<number>(() => {
  if (nextCountdownTotal.value <= 0) return 0;
  return Math.max(0, Math.min(1, nextEpisodeCountdown.value / nextCountdownTotal.value));
});

const speedOptions = [0.5, 0.75, 1, 1.25, 1.5, 2, 3];

const aspectOptions: Array<{ value: AspectMode; label: string; desc: string }> = [
  { value: 'fit', label: '适应', desc: '完整显示画面，保持原比例' },
  { value: 'fill', label: '裁切', desc: '等比放大填满，消除黑边' },
  { value: 'stretch', label: '铺满', desc: '拉伸铺满整个窗口画面' },
];

const zoomOptions: Array<{ value: number; label: string }> = [
  { value: 1, label: '100%' },
  { value: 1.05, label: '105%' },
  { value: 1.1, label: '110%' },
  { value: 1.2, label: '120%' },
];

const rotateOptions = [0, 90, 180, 270];

const onlineSubLangOptions: Array<{ value: string; label: string }> = [
  { value: 'chi', label: '中文' },
  { value: 'eng', label: '英文' },
  { value: 'jpn', label: '日文' },
];

const hasCustomGeometry = computed<boolean>(
  () => aspectMode.value !== 'fit' || videoZoom.value !== 1 || videoRotate.value !== 0
);

const skipSeriesKey = computed<string>(() => {
  const item = activePlayback.value?.item;
  if (!item) return '';
  return item.SeriesId || item.Id || '';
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
  if (!skipHasCustomPref.value && chapterOutroStart.value !== null && duration.value > chapterOutroStart.value) {
    return Math.max(10, Math.round(duration.value - chapterOutroStart.value));
  }
  return skipOutroSec.value;
});

const showSkipIntroPill = computed<boolean>(() => {
  if (!activePlayback.value || errorText.value || !skipEnabled.value) return false;
  if (effectiveIntroEnd.value <= 5) return false;
  if (duration.value > 0 && duration.value <= effectiveIntroEnd.value + 20) return false;
  return currentTime.value >= effectiveIntroStart.value && currentTime.value < effectiveIntroEnd.value;
});

const showSkipOutroPill = computed<boolean>(() => {
  if (!activePlayback.value || errorText.value || !skipEnabled.value || !nextEpisode.value) return false;
  if (effectiveOutroSec.value <= 5 || !duration.value || duration.value <= effectiveOutroSec.value + 45) {
    return false;
  }
  const remaining = duration.value - currentTime.value;
  return remaining <= effectiveOutroSec.value && remaining > 2;
});

const skipIntroDeltaSec = computed<number>(() =>
  Math.max(1, Math.round(effectiveIntroEnd.value - effectiveIntroStart.value))
);

const cinemaStatsInfo = computed<PlayerStatsInfo>(() => {
  const pb = activePlayback.value;
  const videoStream = mediaStreams.value.find((s) => s.Type === 'Video');
  const activeAudio =
    audioStreams.value.find((s) => s.Index === currentAudioIndex.value) || audioStreams.value[0];

  const liveW = videoRef.value?.videoWidth || videoStream?.Width || 0;
  const liveH = videoRef.value?.videoHeight || videoStream?.Height || 0;
  const resTag =
    liveH >= 4320
      ? '8K'
      : liveH >= 2160
        ? '4K'
        : liveH >= 1440
          ? '2K'
          : liveH >= 1080
            ? '1080P'
            : liveH >= 720
              ? '720P'
              : liveH > 0
                ? `${liveH}P`
                : '';
  const resFull = liveW > 0 && liveH > 0 ? `${resTag ? `${resTag} ` : ''}(${liveW}×${liveH})` : resTag || '解析中';

  const vCodec = (videoStream?.Codec || '').toUpperCase();
  const vMeta = [
    videoStream?.VideoRangeType,
    videoStream?.VideoRange,
    videoStream?.ColorTransfer,
    videoStream?.DisplayTitle,
  ]
    .filter(Boolean)
    .join(' ')
    .toLowerCase();
  let hdrTag = '';
  if (/dovi|dolby|dvhe|dvh1/.test(vMeta)) hdrTag = '杜比视界';
  else if (/hdr10\+/.test(vMeta)) hdrTag = 'HDR10+';
  else if (/pq|smpte2084|hdr/.test(vMeta)) hdrTag = 'HDR';
  else if (/hlg/.test(vMeta)) hdrTag = 'HLG';

  const videoSpec = [resFull, vCodec, hdrTag].filter(Boolean).join(' · ') || '解析中';

  const aCodec = (activeAudio?.Codec || '').toUpperCase();
  const ch = activeAudio?.Channels || 0;
  const chLabel =
    ch >= 8 ? '7.1 声道' : ch >= 6 ? '5.1 声道' : ch === 2 ? '立体声' : ch === 1 ? '单声道' : ch > 0 ? `${ch} 声道` : '';
  const audioSpec = [aCodec, chLabel].filter(Boolean).join(' · ') || activeAudio?.DisplayTitle || '默认音轨';

  const bps = videoStream?.BitRate || pb?.mediaSource.Bitrate || 0;
  const bitrateText =
    bps >= 1_000_000
      ? `${(bps / 1_000_000).toFixed(1)} Mbps`
      : bps >= 1000
        ? `${Math.round(bps / 1000)} Kbps`
        : '自适应码率';

  const pct = duration.value > 0 ? Math.round((currentTime.value / duration.value) * 100) : 0;
  const progressText =
    duration.value > 0
      ? `${currentTimeLabel.value} / ${durationLabel.value} (${pct}%)`
      : currentTimeLabel.value;

  const subCount = subtitleStreams.value.length + localSubtitleTracks.value.length;
  const tracksText = `音轨 ${audioStreams.value.length} 条 · 字幕 ${subCount} 条`;

  const aheadSec = Math.max(0, Math.round(bufferedEnd.value - currentTime.value));
  let bufferStatus = aheadSec > 0 ? `流畅（已缓存 ${aheadSec} 秒）` : '播放流畅';
  let bufferHealthy = true;
  if (errorText.value) {
    bufferStatus = '加载异常';
    bufferHealthy = false;
  } else if (isBuffering.value) {
    bufferStatus = '正在缓冲中...';
    bufferHealthy = false;
  } else if (!isPlaying.value) {
    bufferStatus = aheadSec > 0 ? `已暂停（已缓存 ${aheadSec} 秒）` : '已暂停';
  }

  const line = activeLine.value;
  const lat = line ? latencies[line.id] : undefined;
  const aspectLabel = aspectOptions.find((o) => o.value === aspectMode.value)?.label || '适应';

  return {
    engineLabel: playMode.value === 'direct' ? '网页原画直连' : '兼容流畅模式',
    lineName: line?.name || '当前线路',
    latencyMs: lat?.ok ? lat.ms : null,
    latencyOk: lat ? lat.ok : undefined,
    videoSpec,
    audioSpec,
    bitrateText,
    progressText,
    tracksText,
    bufferStatus,
    bufferHealthy,
    extraNote: `画面：${aspectLabel} · 缩放 ${Math.round(videoZoom.value * 100)}% · 旋转 ${videoRotate.value}°`,
  };
});

const sizeOptions: Array<{ value: SubtitleSize; label: string }> = [
  { value: 'sm', label: '小' },
  { value: 'md', label: '标准' },
  { value: 'lg', label: '大' },
  { value: 'xl', label: '特大' },
];

const headerSubtitle = computed<string>(() => {
  const pb = activePlayback.value;
  if (!pb) return '';
  const parts: string[] = [];
  if (activeLine.value?.name) parts.push(activeLine.value.name);
  parts.push(playMode.value === 'direct' ? '原画直连' : '兼容流畅');
  const videoStream = mediaStreams.value.find(
    (s) => s.Type === 'Video' && typeof s.Height === 'number' && s.Height > 0
  );
  if (videoStream?.Height) {
    if (videoStream.Height >= 4320) parts.push('8K');
    else if (videoStream.Height >= 2160) parts.push('4K');
    else if (videoStream.Height >= 1440) parts.push('2K');
    else if (videoStream.Height >= 1080) parts.push('1080P');
    else if (videoStream.Height >= 720) parts.push('720P');
    else parts.push(`${videoStream.Height}P`);
  }
  return parts.join(' · ');
});

const episodeBadgeLabel = computed<string>(() => {
  const item = activePlayback.value?.item;
  if (!item || item.Type !== 'Episode') return '';
  const season =
    item.ParentIndexNumber != null ? `第${item.ParentIndexNumber}季` : '';
  const ep = item.IndexNumber != null ? `第${item.IndexNumber}集` : '';
  return [season, ep].filter(Boolean).join(' ');
});

const episodeRuntimeLabel = computed<string>(() => {
  const item = activePlayback.value?.item;
  if (!item?.RunTimeTicks) return '';
  try {
    return formatRuntimeTicks(item.RunTimeTicks) || '';
  } catch {
    return '';
  }
});

const backdropUrl = computed<string>(() => {
  const pb = activePlayback.value;
  const ctx = authContext.value;
  if (!pb || !ctx) return '';
  try {
    return getItemBackdropUrl(ctx, pb.item);
  } catch {
    return '';
  }
});

/* ------------------------------------------------------------------ */
/* 播放内核挂载与清理                                                  */
/* ------------------------------------------------------------------ */

function clearPendingMetadataListener(): void {
  if (pendingMetadataHandler && videoRef.value) {
    videoRef.value.removeEventListener('loadedmetadata', pendingMetadataHandler);
  }
  pendingMetadataHandler = null;
}

function destroyHls(): void {
  clearPendingMetadataListener();
  if (hlsInstance) {
    try {
      hlsInstance.destroy();
    } catch {
      // ignore
    }
    hlsInstance = null;
  }
}

function sendReport(kind: 'start' | 'progress' | 'stop'): void {
  const pb = activePlayback.value;
  const ctx = authContext.value;
  if (!pb || !ctx) return;
  const seconds = videoRef.value?.currentTime ?? pb.resumeSeconds ?? 0;
  reportPlaybackEvent(ctx, kind, {
    itemId: pb.item.Id,
    mediaSourceId: pb.mediaSource.Id || pb.item.Id,
    playSessionId: pb.playSessionId,
    positionSeconds: seconds,
    isPaused: Boolean(videoRef.value?.paused),
  });
}

function applyAspectMode(): void {
  const video = videoRef.value;
  if (!video) return;
  if (aspectMode.value === 'fill') {
    video.style.objectFit = 'cover';
  } else if (aspectMode.value === 'stretch') {
    video.style.objectFit = 'fill';
  } else {
    video.style.objectFit = 'contain';
  }

  const transforms: string[] = [];
  const scaleFactor =
    videoZoom.value !== 1
      ? videoZoom.value
      : aspectMode.value === 'fill' && videoRotate.value === 0
        ? 1.001
        : 1;
  if (scaleFactor !== 1) {
    transforms.push(`scale(${scaleFactor})`);
  }
  if (videoRotate.value !== 0) {
    transforms.push(`rotate(${videoRotate.value}deg)`);
  }
  video.style.transformOrigin = 'center center';
  video.style.transform = transforms.length > 0 ? transforms.join(' ') : 'none';
}

function mountSource(startAtSeconds: number, autoPlay = true): void {
  const video = videoRef.value;
  const pb = activePlayback.value;
  if (!video || !pb) return;

  destroyHls();
  errorText.value = '';
  statusHint.value =
    playMode.value === 'compat' ? '正在以兼容流畅方式加载...' : '正在以原画直连方式加载...';

  const applyPlaybackState = () => {
    clearPendingMetadataListener();
    if (Number.isFinite(video.duration) && video.duration > 0) {
      duration.value = video.duration;
    }
    if (startAtSeconds > 1) {
      try {
        video.currentTime =
          Number.isFinite(video.duration) && video.duration > 0
            ? Math.min(startAtSeconds, Math.max(0, video.duration - 2))
            : startAtSeconds;
      } catch {
        // ignore
      }
    }
    video.playbackRate = playbackRate.value;
    video.volume = volume.value;
    video.muted = muted.value;
    applyAspectMode();
    if (autoPlay) {
      video.play().catch(() => {
        statusHint.value = '点击画面即可开始播放';
        isPlaying.value = false;
      });
    }
  };

  if (playMode.value === 'compat') {
    const hlsUrl = currentHlsUrl.value;
    if (!hlsUrl) {
      errorText.value = '当前线路没有可用的兼容流畅播放地址，建议切换线路或使用本机播放器';
      statusHint.value = '';
      return;
    }
    if (Hls.isSupported()) {
      const hls = new Hls({
        enableWorker: true,
        lowLatencyMode: false,
        startPosition: startAtSeconds > 1 ? startAtSeconds : -1,
      });
      hlsInstance = hls;
      hls.loadSource(hlsUrl);
      hls.attachMedia(video);
      hls.on(Hls.Events.MANIFEST_PARSED, () => {
        statusHint.value = '';
        video.playbackRate = playbackRate.value;
        video.volume = volume.value;
        video.muted = muted.value;
        applyAspectMode();
        if (autoPlay) {
          video.play().catch(() => {
            statusHint.value = '点击画面即可开始播放';
            isPlaying.value = false;
          });
        }
      });
      hls.on(Hls.Events.ERROR, (_evt, data) => {
        if (data.fatal) {
          statusHint.value = '';
          errorText.value =
            '内置播放暂时无法顺畅解码当前影片，建议改用本机播放器或切换线路重试';
        }
      });
    } else if (video.canPlayType('application/vnd.apple.mpegurl')) {
      video.src = hlsUrl;
      pendingMetadataHandler = applyPlaybackState;
      video.addEventListener('loadedmetadata', applyPlaybackState, { once: true });
    } else {
      statusHint.value = '';
      errorText.value = '当前环境不支持兼容流畅播放，建议使用本机播放器或切换线路';
    }
    return;
  }

  const directUrl = currentDirectUrl.value;
  if (!directUrl) {
    errorText.value = '当前线路没有可用的播放地址，请尝试切换其他观影线路';
    statusHint.value = '';
    return;
  }
  video.src = directUrl;
  video.load();
  pendingMetadataHandler = applyPlaybackState;
  video.addEventListener('loadedmetadata', applyPlaybackState, { once: true });
}

/* ------------------------------------------------------------------ */
/* 视频事件处理                                                        */
/* ------------------------------------------------------------------ */

function handleVideoPlaying(): void {
  isPlaying.value = true;
  statusHint.value = '';
  errorText.value = '';
  if (!startedReported.value) {
    startedReported.value = true;
    sendReport('start');
  }
  resetIdleTimer();
}

function handleVideoPause(): void {
  isPlaying.value = false;
  if (startedReported.value) sendReport('progress');
  controlsVisible.value = true;
  pointerHidden.value = false;
  if (idleTimer !== null) {
    window.clearTimeout(idleTimer);
    idleTimer = null;
  }
}

function handleVideoEnded(): void {
  isPlaying.value = false;
  controlsVisible.value = true;
  pointerHidden.value = false;
  sendReport('stop');
  if (duration.value > 0) {
    currentTime.value = duration.value;
    displayedTime.value = duration.value;
  }
  if (isEpisode.value && nextEpisode.value && !showNextEpisodePrompt.value) {
    triggerNextEpisodeCountdown(5);
  }
}

function handleVideoError(): void {
  if (playMode.value === 'direct' && !switchedFallbackOnce.value) {
    switchedFallbackOnce.value = true;
    const savedTime = videoRef.value?.currentTime || activePlayback.value?.resumeSeconds || 0;
    playMode.value = 'compat';
    pushToast('info', '当前片源格式内置直连暂不支持，已自动切至兼容流畅模式');
    mountSource(savedTime, true);
    return;
  }
  statusHint.value = '';
  controlsVisible.value = true;
  pointerHidden.value = false;
  errorText.value =
    '内置播放加载失败，可能是片源编码暂不兼容或线路波动，可尝试切换线路或改用本机播放器';
}

function handleVideoLoadedMetadata(): void {
  const v = videoRef.value;
  if (!v) return;
  if (Number.isFinite(v.duration) && v.duration > 0) {
    duration.value = v.duration;
  }
  applyAspectMode();
}

function handleVideoCanPlay(): void {
  if (!errorText.value) {
    statusHint.value = '';
  }
}

function handleVideoWaiting(): void {
  if (!errorText.value && isPlaying.value) {
    statusHint.value = '正在缓冲...';
  }
}

function handleVideoTimeUpdate(): void {
  if (!draggingProgress.value) {
    currentTime.value = videoRef.value?.currentTime || 0;
    displayedTime.value = currentTime.value;
  }
  checkNearEndForCountdown();
}

function handleVideoDurationChange(): void {
  const d = videoRef.value?.duration;
  if (d && Number.isFinite(d) && d > 0) {
    duration.value = d;
  }
}

function handleVideoVolumeChange(): void {
  const v = videoRef.value;
  if (!v) return;
  muted.value = v.muted;
  if (!v.muted) {
    volume.value = v.volume;
  }
}

function handleVideoProgress(): void {
  const v = videoRef.value;
  if (!v || v.buffered.length === 0) return;
  const cur = v.currentTime || 0;
  let end = v.buffered.end(v.buffered.length - 1);
  for (let i = 0; i < v.buffered.length; i += 1) {
    if (v.buffered.start(i) <= cur && v.buffered.end(i) >= cur) {
      end = v.buffered.end(i);
      break;
    }
  }
  bufferedEnd.value = end;
}

/* ------------------------------------------------------------------ */
/* 播放与音量控制                                                      */
/* ------------------------------------------------------------------ */

function showHud(text: string): void {
  hudText.value = text;
  hudVisible.value = true;
  if (hudTimer !== null) {
    window.clearTimeout(hudTimer);
  }
  hudTimer = window.setTimeout(() => {
    hudVisible.value = false;
  }, 900);
}

function togglePlay(): void {
  const v = videoRef.value;
  if (!v) return;
  if (v.paused) {
    v.play().catch(() => {
      statusHint.value = '点击画面即可开始播放';
    });
    showHud('继续播放');
  } else {
    v.pause();
    showHud('已暂停');
  }
}

function seekRelative(delta: number): void {
  const v = videoRef.value;
  if (!v) return;
  const maxSec = Number.isFinite(v.duration) && v.duration > 0 ? v.duration : Number.MAX_SAFE_INTEGER;
  const target = Math.max(0, Math.min(maxSec, v.currentTime + delta));
  try {
    v.currentTime = target;
  } catch {
    // ignore
  }
  currentTime.value = target;
  displayedTime.value = target;
  showHud(`${delta > 0 ? '快进' : '快退'} ${Math.abs(Math.round(delta))} 秒`);
  resetIdleTimer();
}

function jumpToTime(sec: number): void {
  const v = videoRef.value;
  if (!v) return;
  const maxSec = duration.value > 0 ? duration.value : sec;
  const clamped = Math.max(0, Math.min(maxSec, sec));
  try {
    v.currentTime = clamped;
  } catch {
    // ignore
  }
  currentTime.value = clamped;
  displayedTime.value = clamped;
}

function nudgeVolume(delta: number): void {
  const v = videoRef.value;
  if (!v) return;
  const baseVol = v.muted ? 0 : v.volume;
  const next = Math.max(0, Math.min(1, Math.round((baseVol + delta) * 100) / 100));
  v.volume = next;
  v.muted = next === 0;
  volume.value = next;
  muted.value = v.muted;
  showHud(v.muted ? '已静音' : `音量 ${Math.round(next * 100)}%`);
}

function toggleMute(): void {
  const v = videoRef.value;
  if (!v) return;
  if (v.muted || v.volume <= 0.01) {
    const restore = volume.value > 0.05 ? volume.value : 0.7;
    v.muted = false;
    v.volume = restore;
    volume.value = restore;
    muted.value = false;
    showHud(`音量 ${Math.round(restore * 100)}%`);
  } else {
    v.muted = true;
    muted.value = true;
    showHud('已静音');
  }
  resetIdleTimer();
}

function handleVolumeSlide(e: Event): void {
  const input = e.target as HTMLInputElement;
  const v = videoRef.value;
  if (!v) return;
  const next = Math.max(0, Math.min(1, Number(input.value) / 100));
  v.volume = next;
  v.muted = next === 0;
  volume.value = next;
  muted.value = v.muted;
  resetIdleTimer();
}

function setPlaybackRate(rate: number): void {
  playbackRate.value = rate;
  if (videoRef.value) {
    videoRef.value.playbackRate = rate;
  }
  showHud(`播放速度 ${rate}×`);
  showSpeedMenu.value = false;
  resetIdleTimer();
}

function togglePlayMode(): void {
  const savedTime = videoRef.value?.currentTime || currentTime.value || 0;
  const wasPlaying = videoRef.value ? !videoRef.value.paused : true;
  switchedFallbackOnce.value = true;
  playMode.value = playMode.value === 'direct' ? 'compat' : 'direct';
  const label = playMode.value === 'direct' ? '原画直连' : '兼容流畅';
  pushToast('info', `已切换为${label}模式`);
  showHud(label);
  mountSource(savedTime, wasPlaying);
  resetIdleTimer();
}

function handleLiveSwitchLine(lineId: string): void {
  showLineMenu.value = false;
  if (activeLine.value?.id === lineId) return;
  const savedTime = videoRef.value?.currentTime || currentTime.value || 0;
  const wasPlaying = videoRef.value ? !videoRef.value.paused : true;
  switchActiveLine(lineId, true);
  pushToast('success', `已无缝切至线路：${activeLine.value?.name || ''}`);
  showHud(`线路：${activeLine.value?.name || '已切换'}`);
  mountSource(savedTime, wasPlaying);
  resetIdleTimer();
}

function retryPlayback(): void {
  const savedTime = videoRef.value?.currentTime || currentTime.value || activePlayback.value?.resumeSeconds || 0;
  errorText.value = '';
  mountSource(savedTime, true);
}

function retryWithCompatMode(): void {
  const savedTime = videoRef.value?.currentTime || currentTime.value || activePlayback.value?.resumeSeconds || 0;
  switchedFallbackOnce.value = true;
  playMode.value = 'compat';
  errorText.value = '';
  mountSource(savedTime, true);
}

/* ------------------------------------------------------------------ */
/* 进度条指针拖拽交互                                                  */
/* ------------------------------------------------------------------ */

function pointerToTime(e: PointerEvent | MouseEvent): number {
  const rect = progressBarRef.value?.getBoundingClientRect();
  if (!rect || rect.width <= 0) return 0;
  const x = Math.max(0, Math.min(rect.width, e.clientX - rect.left));
  return (x / rect.width) * (duration.value || 0);
}

function handleProgressPointerDown(e: PointerEvent): void {
  if (!duration.value || duration.value <= 0) return;
  activePointerId = e.pointerId;
  draggingProgress.value = true;
  hoveringProgress.value = true;
  try {
    progressBarRef.value?.setPointerCapture(e.pointerId);
  } catch {
    // ignore
  }
  const t = pointerToTime(e);
  displayedTime.value = t;
  hoverProgressSec.value = t;
  resetIdleTimer();
}

function handleProgressPointerMove(e: PointerEvent): void {
  if (!duration.value || duration.value <= 0) return;
  const t = pointerToTime(e);
  hoverProgressSec.value = t;
  hoveringProgress.value = true;
  if (draggingProgress.value) {
    displayedTime.value = t;
  }
  resetIdleTimer();
}

function handleProgressPointerUp(e: PointerEvent): void {
  if (!draggingProgress.value) return;
  draggingProgress.value = false;
  if (activePointerId !== null) {
    try {
      progressBarRef.value?.releasePointerCapture(activePointerId);
    } catch {
      // ignore
    }
    activePointerId = null;
  }
  const t = pointerToTime(e);
  jumpToTime(t);
  resetIdleTimer();
}

function handleProgressPointerLeave(): void {
  if (!draggingProgress.value) {
    hoveringProgress.value = false;
  }
}

/* ------------------------------------------------------------------ */
/* 全屏 / 画中画 / 画面比例                                            */
/* ------------------------------------------------------------------ */

function toggleFullscreen(): void {
  const root = playerRootRef.value;
  if (!root) return;
  if (document.fullscreenElement) {
    document.exitFullscreen().catch(() => undefined);
  } else {
    root.requestFullscreen().catch(() => {
      pushToast('info', '当前环境无法切换全屏，可改用本机播放器');
    });
  }
}

function handleFullscreenChange(): void {
  isFullscreen.value = Boolean(document.fullscreenElement);
  applyAspectMode();
}

async function togglePip(): Promise<void> {
  const v = videoRef.value;
  if (!v) return;
  try {
    if (document.pictureInPictureElement) {
      await document.exitPictureInPicture();
    } else if (pipSupported.value) {
      await v.requestPictureInPicture();
    }
  } catch {
    pushToast('info', '当前环境暂不支持画中画模式');
  }
}

function setAspectMode(mode: AspectMode): void {
  aspectMode.value = mode;
  applyAspectMode();
  const found = aspectOptions.find((o) => o.value === mode);
  showHud(`画面比例：${found?.label || '适应'}`);
  resetIdleTimer();
}

function setVideoZoom(zoom: number): void {
  videoZoom.value = zoom;
  applyAspectMode();
  showHud(`画面缩放：${Math.round(zoom * 100)}%`);
  resetIdleTimer();
}

function setVideoRotate(deg: number): void {
  videoRotate.value = deg;
  applyAspectMode();
  showHud(`画面旋转：${deg}°`);
  resetIdleTimer();
}

function resetVideoGeometry(): void {
  aspectMode.value = 'fit';
  videoZoom.value = 1;
  videoRotate.value = 0;
  applyAspectMode();
  showHud('已恢复默认画面设置');
  resetIdleTimer();
}

/* ------------------------------------------------------------------ */
/* 跳过片头 / 片尾（Emby Chapters + cas_skip_prefs_v1）                */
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
    // ignore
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
    // ignore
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
    if (cSec > 60) chapterOutroStart.value = cSec;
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
  if (chapterIntroEnd.value !== null) tags.push(`片头至 ${formatSubtitleClock(chapterIntroEnd.value)}`);
  if (chapterOutroStart.value !== null) tags.push(`片尾自 ${formatSubtitleClock(chapterOutroStart.value)}`);
  if (tags.length > 0) chapterDetectedLabel.value = `已识别影库章节：${tags.join(' · ')}`;
}

async function loadSkipPrefsAndChapters(): Promise<void> {
  const pb = activePlayback.value;
  const ctx = authContext.value;
  chapterIntroStart.value = null;
  chapterIntroEnd.value = null;
  chapterOutroStart.value = null;
  chapterDetectedLabel.value = '';
  if (!pb) return;

  const key = skipSeriesKey.value;
  const saved = key ? readSkipPrefMap()[key] : undefined;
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
  const itemId = pb.item.Id;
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
    if (reqSeq !== chapterFetchSeq || activePlayback.value?.item.Id !== itemId) return;
    if (res.ok && res.data && Array.isArray(res.data.Chapters)) {
      parseEmbyChapters(res.data.Chapters);
      if (!saved && (chapterIntroEnd.value !== null || chapterOutroStart.value !== null)) {
        skipEnabled.value = true;
      }
    }
  } catch {
    // Non-fatal fallback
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
  jumpToTime(target);
  showHud(`已跳过片头至 ${formatSubtitleClock(target)}`);
  resetIdleTimer();
}

function handleSkipOutroNow(): void {
  if (nextEpisode.value) {
    playNextEpisode();
    return;
  }
  if (duration.value > 5) {
    jumpToTime(Math.max(0, duration.value - 2));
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
  if (effectiveIntroEnd.value > 5 && currentTime.value < effectiveIntroEnd.value) {
    handleSkipIntroNow();
    return;
  }
  if (nextEpisode.value && duration.value > 0 && duration.value - currentTime.value <= Math.max(effectiveOutroSec.value, 150)) {
    handleSkipOutroNow();
    return;
  }
  showHud('当前进度不在片头或片尾区间');
}

/* ------------------------------------------------------------------ */
/* 在线搜字幕（内嵌于字幕弹窗标签页）                                  */
/* ------------------------------------------------------------------ */

async function searchOnlineSubtitles(): Promise<void> {
  const pb = activePlayback.value;
  const ctx = authContext.value;
  if (!pb || !ctx) return;

  const reqSeq = ++onlineSubSearchSeq;
  const itemId = pb.item.Id;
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

    if (reqSeq !== onlineSubSearchSeq || activePlayback.value?.item.Id !== itemId) return;

    if (!res.ok) {
      onlineSubError.value =
        res.status === 404
          ? '当前影库未启用在线字幕搜索，或暂未找到匹配字幕'
          : res.error || '搜索在线字幕失败，请稍后重试';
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
  const pb = activePlayback.value;
  const ctx = authContext.value;
  if (!pb || !ctx || !sub.Id || downloadingSubId.value) return;

  const subId = sub.Id;
  const itemId = pb.item.Id;
  const sourceId = pb.mediaSource.Id || itemId;
  downloadingSubId.value = subId;

  const prevExternalIndices = new Set(
    subtitleStreams.value.filter((st) => st.IsExternal).map((st) => st.Index)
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
      pushToast('error', postRes.error || '下载该在线字幕失败，可尝试换一条');
      return;
    }

    if (!downloadedSubIds.value.includes(subId)) {
      downloadedSubIds.value = [...downloadedSubIds.value, subId];
    }

    // Try refreshing item streams so our built-in renderer loads the newly added server subtitle
    let loaded = false;
    for (let attempt = 0; attempt < 2; attempt += 1) {
      await new Promise((r) => window.setTimeout(r, attempt === 0 ? 650 : 1200));
      if (activePlayback.value?.item.Id !== itemId) return;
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
          await loadServerSubtitle(newExternal, false);
          loaded = true;
          break;
        }
      }
    }

    // Direct provider text fallback if Emby hasn't indexed the downloaded file yet
    if (!loaded && activePlayback.value?.item.Id === itemId) {
      const rawRes = await platformRequest<string>({
        url: `${cleanBase}/Providers/Subtitles/Subtitles/${encodeURIComponent(subId)}?api_key=${encodeURIComponent(ctx.accessToken)}`,
        method: 'GET',
        headers: { ...headers, Accept: 'text/plain, text/vtt, */*' },
        timeoutMs: 15000,
        responseType: 'text',
      });
      if (rawRes.ok && typeof rawRes.data === 'string' && rawRes.data.trim()) {
        const parsed = parseSubtitleText(rawRes.data, `${sub.Name || 'online'}.${sub.Format || 'srt'}`);
        if (parsed.cues.length > 0) {
          const trackId = `online-${subId}`;
          const track: LoadedSubtitleTrack = {
            id: trackId,
            label: sub.Name || '在线字幕',
            source: 'local',
            cues: parsed.cues,
            detectedEncoding: parsed.detectedEncoding,
          };
          subtitleTracks.value = [...subtitleTracks.value.filter((t) => t.id !== trackId), track];
          activeSubtitleId.value = trackId;
          loaded = true;
          showHud(`已加载在线字幕：${track.label}`);
        }
      }
    }

    if (loaded) {
      pushToast('success', '在线字幕已下载并即时生效');
    } else {
      pushToast('info', '字幕已提交影库下载，稍后重播或切换轨道即可显示');
    }
  } catch {
    pushToast('error', '在线字幕下载失败，请稍后重试');
  } finally {
    if (downloadingSubId.value === subId) {
      downloadingSubId.value = '';
    }
  }
}

function openOnlineSubtitleTab(): void {
  subtitlePopoverTab.value = 'online';
  if (!onlineSubSearchedOnce.value && !onlineSubSearching.value) {
    void searchOnlineSubtitles();
  }
}

/* ------------------------------------------------------------------ */
/* 移动端触控手势（左亮 / 右音 / 横拖进度 / 长按 2.0x 倍速）            */
/* ------------------------------------------------------------------ */

function clearLongPressTimer(): void {
  if (longPressTimer !== null) {
    window.clearTimeout(longPressTimer);
    longPressTimer = null;
  }
}

function endSpeedBoostIfActive(): void {
  if (!isSpeedBoosting.value) return;
  isSpeedBoosting.value = false;
  if (videoRef.value) {
    videoRef.value.playbackRate = preBoostSpeed;
  }
}

function handleStageTouchStart(e: TouchEvent): void {
  if (controlsVisible.value) {
    resetIdleTimer();
  }
  if (e.touches.length !== 1) {
    clearLongPressTimer();
    endSpeedBoostIfActive();
    touchMode = 'idle';
    return;
  }
  const target = e.target as HTMLElement | null;
  if (target && target.closest('[data-control="1"]')) return;
  if (isMenuOpen() || errorText.value) return;

  const rect = playerRootRef.value?.getBoundingClientRect();
  if (!rect) return;
  const touch = e.touches[0];

  touchStartX = touch.clientX;
  touchStartY = touch.clientY;
  touchStageWidth = Math.max(1, rect.width);
  touchStageHeight = Math.max(1, rect.height);
  touchInitialBrightness = softwareBrightness.value;
  touchInitialVolume = muted.value ? 0 : volume.value;
  touchInitialTime = currentTime.value;
  touchSeekTarget = currentTime.value;
  touchMode = 'pending';

  clearLongPressTimer();
  longPressTimer = window.setTimeout(() => {
    longPressTimer = null;
    if (touchMode !== 'pending') return;
    const v = videoRef.value;
    if (!v || v.paused) return;
    touchMode = 'speed_boost';
    preBoostSpeed = playbackRate.value;
    isSpeedBoosting.value = true;
    v.playbackRate = 2.0;
    suppressNextClickUntil = Date.now() + 500;
  }, 450);
}

function handleStageTouchMove(e: TouchEvent): void {
  if (touchMode === 'idle' || e.touches.length !== 1) return;
  if (touchMode === 'speed_boost') {
    e.preventDefault();
    return;
  }

  const touch = e.touches[0];
  const dx = touch.clientX - touchStartX;
  const dy = touch.clientY - touchStartY;

  if (touchMode === 'pending') {
    if (Math.hypot(dx, dy) < 14) return;
    clearLongPressTimer();
    if (Math.abs(dx) > Math.abs(dy) * 1.15) {
      if (duration.value > 0) {
        touchMode = 'seek';
      } else {
        touchMode = 'idle';
        return;
      }
    } else {
      const rectLeft = playerRootRef.value?.getBoundingClientRect().left || 0;
      touchMode = touchStartX - rectLeft < touchStageWidth / 2 ? 'brightness' : 'volume';
    }
  }

  e.preventDefault();

  if (touchMode === 'brightness') {
    const delta = (-dy / Math.max(180, touchStageHeight * 0.55)) * 0.75;
    const nextB = Math.max(0.25, Math.min(1, Number((touchInitialBrightness + delta).toFixed(2))));
    softwareBrightness.value = nextB;
    showHud(`亮度 ${Math.round(nextB * 100)}%`);
  } else if (touchMode === 'volume') {
    const v = videoRef.value;
    if (!v) return;
    const delta = -dy / Math.max(180, touchStageHeight * 0.55);
    const nextV = Math.max(0, Math.min(1, Math.round((touchInitialVolume + delta) * 100) / 100));
    v.volume = nextV;
    v.muted = nextV <= 0.01;
    volume.value = nextV;
    muted.value = v.muted;
    showHud(v.muted ? '已静音' : `音量 ${Math.round(nextV * 100)}%`);
  } else if (touchMode === 'seek') {
    const deltaSec = Math.round((dx / Math.max(240, touchStageWidth)) * 120);
    const target = Math.max(0, Math.min(duration.value, touchInitialTime + deltaSec));
    touchSeekTarget = target;
    const actualDelta = Math.round(target - touchInitialTime);
    const sign = actualDelta >= 0 ? '+' : '';
    showHud(`${sign}${actualDelta}s → ${formatSubtitleClock(target)}`);
  }
}

function handleStageTouchEnd(): void {
  clearLongPressTimer();
  const mode = touchMode;
  touchMode = 'idle';

  if (mode === 'speed_boost') {
    endSpeedBoostIfActive();
    suppressNextClickUntil = Date.now() + 350;
    return;
  }
  if (mode === 'seek') {
    jumpToTime(touchSeekTarget);
    suppressNextClickUntil = Date.now() + 350;
    resetIdleTimer();
    return;
  }
  if (mode === 'brightness' || mode === 'volume') {
    suppressNextClickUntil = Date.now() + 350;
    resetIdleTimer();
  }
}

function handleStageTouchCancel(): void {
  clearLongPressTimer();
  endSpeedBoostIfActive();
  touchMode = 'idle';
}

/* ------------------------------------------------------------------ */
/* 字幕加载、本地上传与拖拽挂载                                        */
/* ------------------------------------------------------------------ */

async function loadServerSubtitle(stream: EmbyMediaStream, silent = false): Promise<void> {
  const pb = activePlayback.value;
  const ctx = authContext.value;
  if (!pb || !ctx) return;

  const trackId = `server-${stream.Index}`;
  if (subtitleTracks.value.some((t) => t.id === trackId)) {
    activeSubtitleId.value = trackId;
    if (!silent) {
      const existing = subtitleTracks.value.find((t) => t.id === trackId);
      showHud(`已切换字幕：${existing?.label || '在线字幕'}`);
    }
    return;
  }

  const reqSeq = ++subtitleFetchSeq;
  const itemId = pb.item.Id;
  loadingSubtitleId.value = trackId;

  try {
    let url = '';
    if (stream.DeliveryUrl) {
      url = remapStreamUrlToLine(stream.DeliveryUrl, ctx.baseUrl, ctx.accessToken);
    } else {
      const base = normalizeBaseUrl(ctx.baseUrl);
      const msId = pb.mediaSource.Id || pb.item.Id;
      url = `${base}/Videos/${pb.item.Id}/${msId}/Subtitles/${stream.Index}/0/Stream.vtt?api_key=${encodeURIComponent(ctx.accessToken)}`;
    }

    const headers = await buildEmbyHeaders(ctx.accessToken);
    headers.Accept = 'text/vtt, text/plain, */*';

    const res = await platformRequest<string>({
      url,
      method: 'GET',
      headers,
      timeoutMs: 15000,
      responseType: 'text',
    });

    if (reqSeq !== subtitleFetchSeq || activePlayback.value?.item.Id !== itemId) {
      return;
    }

    const rawText = res.ok && typeof res.data === 'string' ? res.data : '';
    if (!rawText.trim()) {
      if (!silent) {
        pushToast('info', '这条在线字幕暂不支持内置直接显示，可换一条或挂载本地字幕');
      }
      return;
    }

    const parsed = parseSubtitleText(rawText, stream.DeliveryUrl || `server-${stream.Index}.vtt`);
    if (parsed.cues.length === 0) {
      if (!silent) {
        pushToast('info', '这条字幕没有可显示的文字内容');
      }
      return;
    }

    const label =
      stream.DisplayTitle ||
      stream.Title ||
      stream.Language ||
      `在线字幕 ${subtitleTracks.value.length + 1}`;
    const track: LoadedSubtitleTrack = {
      id: trackId,
      label,
      source: 'server',
      cues: parsed.cues,
      detectedEncoding: parsed.detectedEncoding,
    };
    subtitleTracks.value = [...subtitleTracks.value.filter((t) => t.id !== trackId), track];
    activeSubtitleId.value = trackId;
    if (!silent) {
      showHud(`已开启字幕：${label}`);
    }
  } catch {
    if (!silent) {
      pushToast('error', '获取在线字幕失败，可尝试挂载本地字幕');
    }
  } finally {
    if (loadingSubtitleId.value === trackId) {
      loadingSubtitleId.value = '';
    }
  }
}

function selectSubtitleTrack(trackId: string): void {
  activeSubtitleId.value = trackId;
  const target = subtitleTracks.value.find((t) => t.id === trackId);
  showHud(target ? `已切换字幕：${target.label}` : '已关闭字幕');
}

function turnOffSubtitle(): void {
  activeSubtitleId.value = '';
  showHud('已关闭字幕');
}

function handleEnableFirstSubtitle(): void {
  if (subtitleTracks.value.length > 0) {
    activeSubtitleId.value = subtitleTracks.value[0].id;
    showHud(`已开启字幕：${subtitleTracks.value[0].label}`);
    return;
  }
  if (subtitleStreams.value.length > 0) {
    const def = subtitleStreams.value.find((s) => s.IsDefault) || subtitleStreams.value[0];
    void loadServerSubtitle(def);
    return;
  }
  pushToast('info', '当前影片未附带在线字幕，请点击下方按钮挂载本地字幕');
}

function triggerLocalSubtitleUpload(): void {
  fileInputRef.value?.click();
}

async function handleLocalSubtitleFiles(files: FileList | File[] | null): Promise<void> {
  if (!files) return;
  const list = Array.from(files as ArrayLike<File>);
  if (list.length === 0) return;

  for (const file of list) {
    try {
      const parsed = await parseSubtitleFile(file);
      if (parsed.cues.length === 0) {
        pushToast('error', `「${file.name}」里没有找到可显示的字幕文字`);
        continue;
      }
      const id = `local-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
      const label = file.name.replace(/\.(srt|vtt|ass|ssa)$/i, '');
      const track: LoadedSubtitleTrack = {
        id,
        label,
        source: 'local',
        cues: parsed.cues,
        detectedEncoding: parsed.detectedEncoding,
      };
      subtitleTracks.value = [...subtitleTracks.value, track];
      activeSubtitleId.value = id;
      pushToast('success', `已挂载本地字幕：${file.name}`);
      showHud('本地字幕已挂载');
    } catch {
      pushToast('error', `「${file.name}」解析失败，请确认是常见字幕文件`);
    }
  }
}

function handleFileInputChange(e: Event): void {
  const input = e.target as HTMLInputElement;
  if (input.files && input.files.length > 0) {
    void handleLocalSubtitleFiles(input.files);
  }
  input.value = '';
}

function handleRootDragEnter(e: DragEvent): void {
  if (!e.dataTransfer) return;
  if (Array.from(e.dataTransfer.types || []).includes('Files')) {
    e.preventDefault();
    dragDepth += 1;
    isDraggingFiles.value = true;
  }
}

function handleRootDragOver(e: DragEvent): void {
  if (!e.dataTransfer) return;
  if (Array.from(e.dataTransfer.types || []).includes('Files')) {
    e.preventDefault();
    e.dataTransfer.dropEffect = 'copy';
  }
}

function handleRootDragLeave(e: DragEvent): void {
  if (!e.dataTransfer) return;
  if (Array.from(e.dataTransfer.types || []).includes('Files')) {
    dragDepth = Math.max(0, dragDepth - 1);
    if (dragDepth === 0) {
      isDraggingFiles.value = false;
    }
  }
}

function handleRootDrop(e: DragEvent): void {
  e.preventDefault();
  dragDepth = 0;
  isDraggingFiles.value = false;
  const files = e.dataTransfer?.files;
  if (files && files.length > 0) {
    void handleLocalSubtitleFiles(files);
  }
}

function applySubtitleOffset(delta: number): void {
  const next = Math.max(-30, Math.min(30, Math.round((subtitleOffset.value + delta) * 10) / 10));
  subtitleOffset.value = next;
  showHud(`字幕时间偏移 ${next > 0 ? '+' : ''}${next.toFixed(1)} 秒`);
}

function resetSubtitleOffset(): void {
  subtitleOffset.value = 0;
  showHud('字幕时间已归零');
}

/* ------------------------------------------------------------------ */
/* 音轨切换（严格 3 参数调用 openBuiltInPlayer 并保留当前进度）        */
/* ------------------------------------------------------------------ */

function handleSwitchAudio(stream: EmbyMediaStream): void {
  const pb = activePlayback.value;
  if (!pb) return;
  showAudioMenu.value = false;
  if (stream.Index === currentAudioIndex.value) return;

  sendReport('progress');
  pendingAudioItemId.value = pb.item.Id;
  pendingAudioSeekSec.value = videoRef.value?.currentTime || currentTime.value || 0;
  pendingForceCompat.value = true;
  selectedAudioIndex.value = stream.Index;
  showHud(`正在切换音轨：${stream.DisplayTitle || stream.Language || '默认音轨'}`);
  void openBuiltInPlayer(pb.item, pb.mediaSource.Id, stream.Index);
}

/* ------------------------------------------------------------------ */
/* 剧集加载与切集 / 片尾连播倒计时                                     */
/* ------------------------------------------------------------------ */

async function ensureEpisodeListLoaded(): Promise<void> {
  const pb = activePlayback.value;
  const ctx = authContext.value;
  if (!pb || !ctx || !isEpisode.value) return;
  if (episodeListLoaded.value || episodeListLoading.value) return;
  if (!pb.item.SeriesId) return;

  const reqSeq = ++episodeFetchSeq;
  episodeListLoading.value = true;
  try {
    const eps = await fetchSeasonEpisodes(ctx, pb.item.SeriesId, pb.item.SeasonId);
    if (reqSeq !== episodeFetchSeq) return;
    episodeList.value = Array.isArray(eps) ? eps : [];
    episodeListLoaded.value = true;
  } catch {
    if (reqSeq !== episodeFetchSeq) return;
    episodeList.value = [];
    episodeListLoaded.value = true;
  } finally {
    if (reqSeq === episodeFetchSeq) {
      episodeListLoading.value = false;
    }
  }
}

function switchEpisode(ep: EmbyItem): void {
  const pb = activePlayback.value;
  if (!pb || !ep || pb.item.Id === ep.Id) return;
  sendReport('progress');
  cancelNextEpisodeCountdown(false);
  showEpisodeDrawer.value = false;
  showHud(ep.IndexNumber != null ? `即将播放第 ${ep.IndexNumber} 集` : '正在切换剧集');
  void openBuiltInPlayer(ep);
}

function playPreviousEpisode(): void {
  if (prevEpisode.value) {
    switchEpisode(prevEpisode.value);
  }
}

function playNextEpisode(): void {
  if (nextEpisode.value) {
    switchEpisode(nextEpisode.value);
  }
}

function triggerNextEpisodeCountdown(seconds: number): void {
  if (!nextEpisode.value) return;
  if (nextEpTimer !== null) {
    window.clearInterval(nextEpTimer);
    nextEpTimer = null;
  }
  const total = Math.max(3, Math.min(15, Math.round(seconds)));
  nextCountdownTotal.value = total;
  nextEpisodeCountdown.value = total;
  showNextEpisodePrompt.value = true;

  nextEpTimer = window.setInterval(() => {
    nextEpisodeCountdown.value -= 1;
    if (nextEpisodeCountdown.value <= 0) {
      cancelNextEpisodeCountdown(false);
      playNextEpisode();
    }
  }, 1000);
}

function cancelNextEpisodeCountdown(userDismissed = true): void {
  if (nextEpTimer !== null) {
    window.clearInterval(nextEpTimer);
    nextEpTimer = null;
  }
  showNextEpisodePrompt.value = false;
  nextEpisodeCountdown.value = 0;
  if (userDismissed) {
    nextPromptDismissed.value = true;
  }
}

function checkNearEndForCountdown(): void {
  if (!isEpisode.value || !nextEpisode.value) return;
  if (showNextEpisodePrompt.value || nextPromptDismissed.value) return;
  const v = videoRef.value;
  if (!v || !Number.isFinite(v.duration) || v.duration <= 30 || v.paused) return;
  const remaining = v.duration - v.currentTime;
  if (remaining > 0 && remaining <= 15) {
    triggerNextEpisodeCountdown(Math.ceil(remaining));
  }
}

/* ------------------------------------------------------------------ */
/* 本机播放器 / 复制播放地址                                           */
/* ------------------------------------------------------------------ */

async function handleLaunchExternal(): Promise<void> {
  const pb = activePlayback.value;
  if (!pb) return;
  if (videoRef.value && !videoRef.value.paused) {
    videoRef.value.pause();
  }
  await playWithExternalPlayer(pb.item, {
    directUrlOverride: currentDirectUrl.value,
    titleOverride: pb.displayTitle,
  });
}

async function handleCopyLink(): Promise<void> {
  const pb = activePlayback.value;
  if (!pb) return;
  await copyPlaybackDirectLink(pb.item, {
    directUrlOverride: currentDirectUrl.value,
  });
  showHud('播放地址已复制');
}

/* ------------------------------------------------------------------ */
/* 菜单切换、控制栏自动隐藏与手势                                      */
/* ------------------------------------------------------------------ */

function isMenuOpen(): boolean {
  return (
    showLineMenu.value ||
    showSpeedMenu.value ||
    showSubtitlePanel.value ||
    showAudioMenu.value ||
    showAspectMenu.value ||
    showEpisodeDrawer.value ||
    showNextEpisodePrompt.value ||
    showShortcutsModal.value
  );
}

function closeAllMenus(): void {
  showLineMenu.value = false;
  showSpeedMenu.value = false;
  showSubtitlePanel.value = false;
  showAudioMenu.value = false;
  showAspectMenu.value = false;
}

function toggleLineMenu(): void {
  const next = !showLineMenu.value;
  closeAllMenus();
  showEpisodeDrawer.value = false;
  showLineMenu.value = next;
  resetIdleTimer();
}

function toggleEpisodeDrawer(): void {
  const next = !showEpisodeDrawer.value;
  closeAllMenus();
  showEpisodeDrawer.value = next;
  if (next) {
    void ensureEpisodeListLoaded();
  }
  resetIdleTimer();
}

function toggleSubtitlePanel(): void {
  const next = !showSubtitlePanel.value;
  closeAllMenus();
  showEpisodeDrawer.value = false;
  showSubtitlePanel.value = next;
  resetIdleTimer();
}

function toggleSpeedMenu(): void {
  const next = !showSpeedMenu.value;
  closeAllMenus();
  showEpisodeDrawer.value = false;
  showSpeedMenu.value = next;
  resetIdleTimer();
}

function toggleAudioMenu(): void {
  const next = !showAudioMenu.value;
  closeAllMenus();
  showEpisodeDrawer.value = false;
  showAudioMenu.value = next;
  resetIdleTimer();
}

function toggleAspectMenu(): void {
  const next = !showAspectMenu.value;
  closeAllMenus();
  showEpisodeDrawer.value = false;
  showAspectMenu.value = next;
  resetIdleTimer();
}

function resetIdleTimer(): void {
  controlsVisible.value = true;
  pointerHidden.value = false;
  if (idleTimer !== null) {
    window.clearTimeout(idleTimer);
    idleTimer = null;
  }
  idleTimer = window.setTimeout(() => {
    if (draggingProgress.value || isMenuOpen() || errorText.value) return;
    if (videoRef.value && videoRef.value.paused) return;
    controlsVisible.value = false;
    pointerHidden.value = true;
  }, IDLE_MS);
}

function handleRootMouseMove(): void {
  resetIdleTimer();
}

function handleRootMouseLeave(): void {
  if (videoRef.value && !videoRef.value.paused && !draggingProgress.value && !isMenuOpen() && !errorText.value) {
    if (idleTimer !== null) window.clearTimeout(idleTimer);
    idleTimer = window.setTimeout(() => {
      if (draggingProgress.value || isMenuOpen() || errorText.value) return;
      if (videoRef.value && videoRef.value.paused) return;
      controlsVisible.value = false;
      pointerHidden.value = true;
    }, 900);
  }
}

function handleStageClick(e: MouseEvent): void {
  if (Date.now() < suppressNextClickUntil) return;
  const target = e.target as HTMLElement | null;
  if (target && target.closest('[data-control="1"]')) return;

  if (showLineMenu.value || showSpeedMenu.value || showSubtitlePanel.value || showAudioMenu.value || showAspectMenu.value || showEpisodeDrawer.value) {
    closeAllMenus();
    showEpisodeDrawer.value = false;
    resetIdleTimer();
    return;
  }

  if (singleClickTimer !== null) {
    window.clearTimeout(singleClickTimer);
    singleClickTimer = null;
  }

  if (!controlsVisible.value) {
    resetIdleTimer();
    return;
  }

  singleClickTimer = window.setTimeout(() => {
    singleClickTimer = null;
    if (videoRef.value && !videoRef.value.paused && !isMenuOpen()) {
      controlsVisible.value = false;
      pointerHidden.value = true;
      if (idleTimer !== null) {
        window.clearTimeout(idleTimer);
        idleTimer = null;
      }
    }
  }, 210);
}

function handleStageDoubleClick(e: MouseEvent): void {
  if (singleClickTimer !== null) {
    window.clearTimeout(singleClickTimer);
    singleClickTimer = null;
  }
  const root = playerRootRef.value;
  if (!root) return;
  const rect = root.getBoundingClientRect();
  const ratio = (e.clientX - rect.left) / rect.width;
  if (ratio < 1 / 3) {
    seekRelative(-10);
  } else if (ratio > 2 / 3) {
    seekRelative(10);
  } else {
    toggleFullscreen();
  }
}

/* ------------------------------------------------------------------ */
/* 关闭与键盘快捷键                                                    */
/* ------------------------------------------------------------------ */

function handleClose(): void {
  sendReport('stop');
  destroyHls();
  cancelNextEpisodeCountdown(false);
  if (document.fullscreenElement) {
    document.exitFullscreen().catch(() => undefined);
  }
  closeBuiltInPlayer();
}

function handleKeydown(e: KeyboardEvent): void {
  if (!activePlayback.value) return;

  if (showShortcutsModal.value) {
    if (e.key === 'Escape' || e.key === '?' || e.key.toLowerCase() === 'h') {
      e.preventDefault();
      showShortcutsModal.value = false;
    }
    return;
  }

  const target = e.target as HTMLElement | null;
  if (target) {
    const tag = target.tagName;
    if (tag === 'TEXTAREA' || tag === 'SELECT') return;
    if (tag === 'INPUT' && (target as HTMLInputElement).type !== 'range') return;
  }

  if (e.key === 'Escape') {
    if (isMenuOpen()) {
      closeAllMenus();
      showEpisodeDrawer.value = false;
      cancelNextEpisodeCountdown(true);
      return;
    }
    if (document.fullscreenElement) {
      document.exitFullscreen().catch(() => undefined);
      return;
    }
    handleClose();
    return;
  }

  if (e.key === ' ') {
    e.preventDefault();
    togglePlay();
    return;
  }
  if (e.key === 'ArrowRight') {
    e.preventDefault();
    seekRelative(e.shiftKey ? 30 : 10);
    return;
  }
  if (e.key === 'ArrowLeft') {
    e.preventDefault();
    seekRelative(e.shiftKey ? -30 : -10);
    return;
  }
  if (e.key === 'ArrowUp') {
    e.preventDefault();
    nudgeVolume(0.05);
    return;
  }
  if (e.key === 'ArrowDown') {
    e.preventDefault();
    nudgeVolume(-0.05);
    return;
  }

  if (e.key === '?') {
    e.preventDefault();
    showShortcutsModal.value = !showShortcutsModal.value;
    return;
  }

  const k = e.key.toLowerCase();
  if (k === 'm') {
    e.preventDefault();
    toggleMute();
    return;
  }
  if (k === 'f') {
    e.preventDefault();
    toggleFullscreen();
    return;
  }
  if (k === 'c') {
    e.preventDefault();
    if (activeSubtitleId.value) {
      turnOffSubtitle();
    } else {
      handleEnableFirstSubtitle();
    }
    return;
  }
  if (k === 'i') {
    e.preventDefault();
    showStatsOverlay.value = !showStatsOverlay.value;
    showHud(showStatsOverlay.value ? '已显示实时播放参数' : '已隐藏播放参数');
    return;
  }
  if (k === 's') {
    e.preventDefault();
    handleSmartSkipShortcut();
    return;
  }
  if (k === 'h') {
    e.preventDefault();
    showShortcutsModal.value = !showShortcutsModal.value;
    return;
  }
  if (k === 'n' && nextEpisode.value) {
    e.preventDefault();
    playNextEpisode();
    return;
  }
  if (k === 'p' && prevEpisode.value) {
    e.preventDefault();
    playPreviousEpisode();
  }
}

/* ------------------------------------------------------------------ */
/* 初始化单个播放会话                                                  */
/* ------------------------------------------------------------------ */

function bootstrapPlaybackSession(): void {
  const pb = activePlayback.value;
  if (!pb) return;

  const isAudioSwitch =
    pendingAudioItemId.value === pb.item.Id && pendingAudioSeekSec.value !== null;
  const startSec = isAudioSwitch ? pendingAudioSeekSec.value ?? 0 : pb.resumeSeconds || 0;

  if (isAudioSwitch && pendingForceCompat.value) {
    playMode.value = 'compat';
    switchedFallbackOnce.value = true;
  } else {
    playMode.value = preferredPlayMode.value === 'compat' ? 'compat' : 'direct';
    switchedFallbackOnce.value = false;
    selectedAudioIndex.value = null;
  }

  pendingAudioItemId.value = '';
  pendingAudioSeekSec.value = null;
  pendingForceCompat.value = false;

  currentTime.value = startSec;
  displayedTime.value = startSec;
  duration.value = 0;
  bufferedEnd.value = 0;

  mountSource(startSec, true);

  if (pb.item.Type === 'Episode' && pb.item.SeriesId) {
    void ensureEpisodeListLoaded();
  }

  void loadSkipPrefsAndChapters();

  if (!isAudioSwitch) {
    const defaultSub = subtitleStreams.value.find((s) => s.IsDefault);
    if (defaultSub) {
      void loadServerSubtitle(defaultSub, true);
    }
  }
}

/* ------------------------------------------------------------------ */
/* 监听与生命周期（位于全部引用与方法声明之后，杜绝 TDZ）              */
/* ------------------------------------------------------------------ */

watch(activePlayback, (pb, prev) => {
  if (pendingMountTimer !== null) {
    window.clearTimeout(pendingMountTimer);
    pendingMountTimer = null;
  }
  clearLongPressTimer();
  endSpeedBoostIfActive();
  touchMode = 'idle';

  const sameItemAudioSwitch =
    Boolean(pb && prev && pb.item.Id === prev.item.Id && pendingAudioItemId.value === pb.item.Id);

  startedReported.value = false;
  errorText.value = '';
  statusHint.value = pb ? '正在准备播放...' : '';
  cancelNextEpisodeCountdown(false);
  closeAllMenus();
  showEpisodeDrawer.value = false;
  showShortcutsModal.value = false;

  if (!sameItemAudioSwitch) {
    playbackRate.value = 1;
    aspectMode.value = 'fit';
    videoZoom.value = 1;
    videoRotate.value = 0;
    subtitleOffset.value = 0;
    subtitleTracks.value = [];
    activeSubtitleId.value = '';
    loadingSubtitleId.value = '';
    subtitlePopoverTab.value = 'settings';
    onlineSubResults.value = [];
    onlineSubError.value = '';
    onlineSubSearchedOnce.value = false;
    downloadedSubIds.value = [];
    onlineSubSearchSeq += 1;
    subtitleFetchSeq += 1;
    nextPromptDismissed.value = false;
    episodeList.value = [];
    episodeListLoaded.value = false;
    episodeFetchSeq += 1;
  }

  if (pb) {
    resetIdleTimer();
    pendingMountTimer = window.setTimeout(() => {
      pendingMountTimer = null;
      bootstrapPlaybackSession();
    }, 30);
  } else {
    destroyHls();
  }
});

onMounted(() => {
  window.addEventListener('keydown', handleKeydown);
  document.addEventListener('fullscreenchange', handleFullscreenChange);

  progressTimer = window.setInterval(() => {
    if (activePlayback.value && videoRef.value && !videoRef.value.paused && startedReported.value) {
      sendReport('progress');
    }
  }, 10000);

  resetIdleTimer();

  if (activePlayback.value) {
    bootstrapPlaybackSession();
  }
});

onBeforeUnmount(() => {
  window.removeEventListener('keydown', handleKeydown);
  document.removeEventListener('fullscreenchange', handleFullscreenChange);

  if (progressTimer !== null) {
    window.clearInterval(progressTimer);
    progressTimer = null;
  }
  if (idleTimer !== null) {
    window.clearTimeout(idleTimer);
    idleTimer = null;
  }
  if (hudTimer !== null) {
    window.clearTimeout(hudTimer);
    hudTimer = null;
  }
  if (singleClickTimer !== null) {
    window.clearTimeout(singleClickTimer);
    singleClickTimer = null;
  }
  if (pendingMountTimer !== null) {
    window.clearTimeout(pendingMountTimer);
    pendingMountTimer = null;
  }
  clearLongPressTimer();
  endSpeedBoostIfActive();
  cancelNextEpisodeCountdown(false);

  if (activePlayback.value) {
    sendReport('stop');
  }
  destroyHls();
});
</script>

<template>
  <Teleport to="body">
    <div
      v-if="activePlayback"
      ref="playerRootRef"
      data-cinema-dark="true"
      class="fixed inset-0 z-[90] select-none overflow-hidden bg-black text-[#EEF0F5]"
      :class="pointerHidden && !controlsVisible ? 'cursor-none' : ''"
      @mousemove="handleRootMouseMove"
      @mouseleave="handleRootMouseLeave"
      @dragenter="handleRootDragEnter"
      @dragover="handleRootDragOver"
      @dragleave="handleRootDragLeave"
      @drop="handleRootDrop"
      @touchstart.passive="controlsVisible && resetIdleTimer()"
    >
      <!-- 背景层：片源剧照微暗氛围 -->
      <div
        v-if="backdropUrl"
        class="pointer-events-none absolute inset-0 scale-110 bg-cover bg-center opacity-15 blur-3xl"
        :style="{ backgroundImage: `url(${backdropUrl})` }"
      />
      <div
        class="pointer-events-none absolute inset-0 bg-gradient-to-b from-black/35 via-transparent to-black/65"
      />

      <!-- 无边框全幅视频画布（禁用浏览器原生控件） -->
      <video
        ref="videoRef"
        playsinline
        preload="auto"
        class="pointer-events-none absolute inset-0 h-full w-full bg-black transition-transform duration-150 ease-out"
        @playing="handleVideoPlaying"
        @pause="handleVideoPause"
        @ended="handleVideoEnded"
        @timeupdate="handleVideoTimeUpdate"
        @loadedmetadata="handleVideoLoadedMetadata"
        @durationchange="handleVideoDurationChange"
        @volumechange="handleVideoVolumeChange"
        @canplay="handleVideoCanPlay"
        @waiting="handleVideoWaiting"
        @progress="handleVideoProgress"
        @error="handleVideoError"
      />

      <!-- 移动端软件亮度调暗层（25%-100%，不影响控制栏与字幕） -->
      <div
        class="pointer-events-none absolute inset-0 z-[4] bg-black transition-opacity duration-75"
        :style="{ opacity: Math.max(0, Math.min(0.75, 1 - softwareBrightness)) }"
      />

      <!-- 空白画布手势捕获层（单击/双击/左滑亮度/右滑音量/横滑快进/长按 2x 倍速） -->
      <div
        class="absolute inset-0 z-[5] touch-none"
        :class="pointerHidden && !controlsVisible ? 'cursor-none' : 'cursor-default'"
        @click="handleStageClick"
        @dblclick="handleStageDoubleClick"
        @touchstart="handleStageTouchStart"
        @touchmove="handleStageTouchMove"
        @touchend="handleStageTouchEnd"
        @touchcancel="handleStageTouchCancel"
      />

      <!-- 长按 2.0x 临时倍速提示胶囊 -->
      <transition
        enter-active-class="transition duration-150 ease-out"
        enter-from-class="opacity-0 -translate-y-2 scale-95"
        enter-to-class="opacity-100 translate-y-0 scale-100"
        leave-active-class="transition duration-150 ease-in"
        leave-from-class="opacity-100 translate-y-0 scale-100"
        leave-to-class="opacity-0 -translate-y-2 scale-95"
      >
        <div
          v-if="isSpeedBoosting"
          class="pointer-events-none absolute left-1/2 top-5 z-40 -translate-x-1/2"
        >
          <div
            class="flex items-center gap-1.5 rounded-full border border-[#E5B869]/50 bg-[#0D0F14]/88 px-4 py-1.5 text-xs font-semibold text-[#F3D396] shadow-2xl backdrop-blur-xl"
          >
            <FastForward class="h-3.5 w-3.5 text-[#E5B869]" />
            <span>2.0x 倍速播放中</span>
          </div>
        </div>
      </transition>

      <!-- 实时播放参数透明角标 HUD (按 I 键切换) -->
      <PlayerStatsOverlay
        :visible="showStatsOverlay"
        variant="hud"
        :stats="cinemaStatsInfo"
      />

      <!-- 加载与缓冲提示 -->
      <div
        v-if="isBuffering"
        class="pointer-events-none absolute inset-0 z-10 flex items-center justify-center"
      >
        <div
          class="flex flex-col items-center gap-3 rounded-2xl border border-white/10 bg-[#0D0F14]/75 px-6 py-5 backdrop-blur-xl"
        >
          <Loader2 class="h-8 w-8 animate-spin text-[#E5B869]" />
          <span class="text-sm text-[#EEF0F5]/85">{{ statusHint }}</span>
        </div>
      </div>

      <!-- 顶部渐隐控制栏（Windows 非全屏右侧严格预留 152px 避让窗口标题按钮；iPhone 刘海/灵动岛自动避让） -->
      <div
        class="safe-pt-header safe-px pointer-events-none absolute inset-x-0 top-0 z-40 flex items-start justify-between gap-3 bg-gradient-to-b from-black/85 via-black/45 to-transparent pb-12 transition-opacity duration-300 sm:pl-6 sm:pt-4"
        :class="[
          controlsVisible || errorText ? 'opacity-100' : 'opacity-0',
          isDesktopWindow && !isFullscreen ? 'pr-[152px]' : 'pr-4 sm:pr-6',
        ]"
      >
        <!-- 左侧：返回 + 影片标题与规格摘要 -->
        <div
          class="flex min-w-0 flex-1 items-center gap-2.5"
          :class="controlsVisible || errorText ? 'pointer-events-auto' : 'pointer-events-none'"
        >
          <button
            type="button"
            data-control="1"
            class="grid h-9 w-9 shrink-0 place-items-center rounded-full border border-white/10 bg-black/40 text-white/90 backdrop-blur-md transition hover:border-[#E5B869]/50 hover:bg-white/15 hover:text-[#E5B869]"
            title="返回"
            @click.stop="handleClose"
          >
            <ArrowLeft class="h-4 w-4" />
          </button>

          <div class="min-w-0">
            <div class="flex items-center gap-2">
              <h2 class="truncate text-sm font-semibold text-white sm:text-base">
                {{ activePlayback.displayTitle }}
              </h2>
              <span
                v-if="episodeBadgeLabel"
                class="shrink-0 rounded-md border border-[#E5B869]/30 bg-[#E5B869]/15 px-2 py-0.5 text-[11px] font-medium text-[#F3D396]"
              >
                {{ episodeBadgeLabel }}
              </span>
              <span
                v-if="episodeRuntimeLabel"
                class="hidden shrink-0 rounded-md bg-white/10 px-2 py-0.5 text-[11px] text-white/70 sm:inline-block"
              >
                {{ episodeRuntimeLabel }}
              </span>
            </div>
            <p class="mt-0.5 truncate text-xs text-white/60">{{ headerSubtitle }}</p>
          </div>
        </div>

        <!-- 右侧：实时切线 + 原画/兼容切换 + 本机播放器 + 复制播放地址 -->
        <div
          class="flex shrink-0 items-center gap-1.5 sm:gap-2"
          :class="controlsVisible || errorText ? 'pointer-events-auto' : 'pointer-events-none'"
        >
          <!-- 实时观影线路切换 -->
          <div v-if="availableLines.length > 0" class="relative" data-control="1">
            <button
              type="button"
              data-control="1"
              class="flex h-9 items-center gap-1.5 rounded-full border px-3 text-xs font-medium backdrop-blur-md transition"
              :class="
                showLineMenu
                  ? 'border-[#E5B869]/60 bg-[#E5B869]/20 text-[#F3D396]'
                  : 'border-white/10 bg-black/40 text-white/90 hover:border-white/20 hover:bg-white/15'
              "
              title="播放中随时切换观影线路"
              @click.stop="toggleLineMenu"
            >
              <Radio class="h-3.5 w-3.5 text-[#E5B869]" />
              <span class="max-w-[96px] truncate">{{ activeLine?.name || '切换线路' }}</span>
              <ChevronDown
                class="h-3.5 w-3.5 text-white/60 transition-transform duration-150"
                :class="showLineMenu ? 'rotate-180' : ''"
              />
            </button>

            <transition
              enter-active-class="transition duration-150 ease-out"
              enter-from-class="opacity-0 -translate-y-1.5"
              enter-to-class="opacity-100 translate-y-0"
              leave-active-class="transition duration-150 ease-in"
              leave-from-class="opacity-100 translate-y-0"
              leave-to-class="opacity-0 -translate-y-1.5"
            >
              <div
                v-if="showLineMenu"
                class="absolute right-0 top-full mt-2 w-64 overflow-hidden rounded-2xl border border-white/10 bg-[#101319]/92 p-1.5 shadow-2xl backdrop-blur-xl"
                @click.stop
              >
                <div class="px-2.5 py-1.5 text-[11px] font-medium text-white/45">
                  切换观影线路（保持当前进度）
                </div>
                <div class="max-h-60 space-y-1 overflow-y-auto">
                  <button
                    v-for="line in availableLines"
                    :key="line.id"
                    type="button"
                    class="flex w-full items-center justify-between gap-2 rounded-xl px-2.5 py-2 text-left text-xs transition"
                    :class="
                      activeLine?.id === line.id
                        ? 'bg-[#E5B869]/18 text-[#F3D396] ring-1 ring-[#E5B869]/40'
                        : 'text-white/85 hover:bg-white/10'
                    "
                    @click.stop="handleLiveSwitchLine(line.id)"
                  >
                    <div class="min-w-0 flex-1">
                      <div class="flex items-center gap-1.5">
                        <span class="truncate font-medium">{{ line.name }}</span>
                        <span
                          v-if="line.tag"
                          class="shrink-0 rounded bg-white/10 px-1.5 py-0.5 text-[10px] text-white/65"
                        >
                          {{ line.tag }}
                        </span>
                      </div>
                    </div>
                    <div class="flex shrink-0 items-center gap-1.5">
                      <span
                        v-if="latencies[line.id]?.ok"
                        class="text-[11px] tabular-nums"
                        :class="
                          (latencies[line.id].ms || 0) < 150
                            ? 'text-[#4CC38A]'
                            : 'text-[#E5B869]'
                        "
                      >
                        {{ latencies[line.id].ms }} ms
                      </span>
                      <Check
                        v-if="activeLine?.id === line.id"
                        class="h-3.5 w-3.5 text-[#E5B869]"
                      />
                    </div>
                  </button>
                </div>
              </div>
            </transition>
          </div>

          <!-- 原画直连 / 兼容流畅切换 -->
          <button
            type="button"
            data-control="1"
            class="flex h-9 items-center gap-1.5 rounded-full border px-3 text-xs font-medium backdrop-blur-md transition"
            :class="
              playMode === 'compat'
                ? 'border-[#E5B869]/50 bg-[#E5B869]/18 text-[#F3D396]'
                : 'border-white/10 bg-black/40 text-white/90 hover:border-white/20 hover:bg-white/15'
            "
            title="切换原画直连或兼容流畅模式"
            @click.stop="togglePlayMode"
          >
            <RefreshCw class="h-3.5 w-3.5 text-[#E5B869]" />
            <span>{{ playMode === 'direct' ? '原画直连' : '兼容流畅' }}</span>
          </button>

          <!-- 实时播放参数 (I) -->
          <button
            type="button"
            data-control="1"
            class="grid h-9 w-9 place-items-center rounded-full border backdrop-blur-md transition"
            :class="
              showStatsOverlay
                ? 'border-[#E5B869]/60 bg-[#E5B869]/20 text-[#F3D396]'
                : 'border-white/10 bg-black/40 text-white/90 hover:border-[#E5B869]/50 hover:bg-white/15 hover:text-[#E5B869]'
            "
            title="实时播放参数 (I)"
            @click.stop="showStatsOverlay = !showStatsOverlay"
          >
            <Activity class="h-4 w-4" />
          </button>

          <!-- 快捷键与手势说明 (?) -->
          <button
            type="button"
            data-control="1"
            class="grid h-9 w-9 place-items-center rounded-full border border-white/10 bg-black/40 text-white/90 backdrop-blur-md transition hover:border-[#E5B869]/50 hover:bg-white/15 hover:text-[#E5B869]"
            title="快捷键与手势说明 (?)"
            @click.stop="showShortcutsModal = true"
          >
            <HelpCircle class="h-4 w-4" />
          </button>

          <!-- 本机播放器打开 -->
          <button
            type="button"
            data-control="1"
            class="grid h-9 w-9 place-items-center rounded-full border border-white/10 bg-black/40 text-white/90 backdrop-blur-md transition hover:border-[#E5B869]/50 hover:bg-white/15 hover:text-[#E5B869]"
            title="用本机播放器打开"
            @click.stop="handleLaunchExternal"
          >
            <ExternalLink class="h-4 w-4" />
          </button>

          <!-- 复制播放地址 -->
          <button
            type="button"
            data-control="1"
            class="grid h-9 w-9 place-items-center rounded-full border border-white/10 bg-black/40 text-white/90 backdrop-blur-md transition hover:border-[#E5B869]/50 hover:bg-white/15 hover:text-[#E5B869]"
            title="复制播放地址"
            @click.stop="handleCopyLink"
          >
            <Copy class="h-4 w-4" />
          </button>
        </div>
      </div>

      <!-- 中央手势操作提示 -->
      <transition
        enter-active-class="transition duration-150 ease-out"
        enter-from-class="opacity-0 scale-95"
        enter-to-class="opacity-100 scale-100"
        leave-active-class="transition duration-200 ease-in"
        leave-from-class="opacity-100 scale-100"
        leave-to-class="opacity-0 scale-95"
      >
        <div
          v-if="hudVisible"
          class="pointer-events-none absolute left-1/2 top-1/2 z-30 -translate-x-1/2 -translate-y-1/2"
        >
          <div
            class="rounded-2xl border border-white/10 bg-[#0D0F14]/75 px-5 py-2.5 text-sm font-medium text-white shadow-xl backdrop-blur-md"
          >
            {{ hudText }}
          </div>
        </div>
      </transition>

      <!-- 跳过片头 / 跳过片尾浮动快捷胶囊 (S) -->
      <transition
        enter-active-class="transition duration-200 ease-out"
        enter-from-class="opacity-0 translate-y-2 scale-95"
        enter-to-class="opacity-100 translate-y-0 scale-100"
        leave-active-class="transition duration-150 ease-in"
        leave-from-class="opacity-100 translate-y-0 scale-100"
        leave-to-class="opacity-0 translate-y-2 scale-95"
      >
        <div
          v-if="showSkipIntroPill || showSkipOutroPill"
          data-control="1"
          class="absolute left-4 z-30 transition-all duration-200 sm:left-6"
          :class="controlsVisible ? 'bottom-[120px] sm:bottom-[132px]' : 'bottom-6 sm:bottom-8'"
          @click.stop
        >
          <button
            v-if="showSkipIntroPill"
            type="button"
            class="gold-btn flex items-center gap-1.5 rounded-full px-4 py-2 text-xs shadow-2xl"
            @click.stop="handleSkipIntroNow"
          >
            <FastForward class="h-3.5 w-3.5" />
            <span>跳过片头 (+{{ skipIntroDeltaSec }}s)</span>
            <kbd class="hidden rounded bg-black/20 px-1.5 py-0.5 font-mono text-[10px] sm:inline">S</kbd>
          </button>
          <button
            v-else-if="showSkipOutroPill"
            type="button"
            class="gold-btn flex items-center gap-1.5 rounded-full px-4 py-2 text-xs shadow-2xl"
            @click.stop="handleSkipOutroNow"
          >
            <SkipForward class="h-3.5 w-3.5" />
            <span>跳过片尾 · 下一集</span>
            <kbd class="hidden rounded bg-black/20 px-1.5 py-0.5 font-mono text-[10px] sm:inline">S</kbd>
          </button>
        </div>
      </transition>

      <!-- 自绘影院字幕渲染层（控制栏弹出时自动上移避让） -->
      <div
        class="pointer-events-none absolute inset-x-0 z-10 flex justify-center px-6 transition-all duration-200"
        :class="subtitleLiftClass"
      >
        <div
          v-if="activeSubtitleLines.length > 0"
          class="max-w-[86%] space-y-1 text-center font-medium text-white"
          :class="[
            subtitleSizeClass,
            subtitleBgEnabled ? 'rounded-xl bg-black/68 px-3.5 py-1.5 backdrop-blur-sm' : '',
          ]"
          style="text-shadow: 0 2px 8px rgba(0, 0, 0, 0.92), 0 0 2px rgba(0, 0, 0, 0.98);"
        >
          <p
            v-for="(line, idx) in activeSubtitleLines"
            :key="idx"
            class="whitespace-pre-line"
          >
            {{ line }}
          </p>
        </div>
      </div>

      <!-- 底部渐隐控制区 -->
      <div
        class="absolute inset-x-0 bottom-0 z-20 bg-gradient-to-t from-black/92 via-black/60 to-transparent px-3 pb-3 pt-16 transition-opacity duration-300 sm:px-6 sm:pb-4"
        :class="controlsVisible ? 'opacity-100' : 'pointer-events-none opacity-0'"
      >
        <!-- 香槟金指针拖拽进度条 + 缓冲条 + 悬停时间预览 -->
        <div
          ref="progressBarRef"
          data-control="1"
          class="group relative mb-2.5 flex h-6 cursor-pointer touch-none items-center"
          @pointerdown="handleProgressPointerDown"
          @pointermove="handleProgressPointerMove"
          @pointerup="handleProgressPointerUp"
          @pointercancel="handleProgressPointerUp"
          @pointerleave="handleProgressPointerLeave"
        >
          <!-- 进度轨道底 -->
          <div
            class="relative h-1.5 w-full overflow-hidden rounded-full bg-white/20 transition-all duration-150 group-hover:h-2"
            :class="draggingProgress ? 'h-2' : ''"
          >
            <!-- 已缓冲进度 -->
            <div
              class="absolute inset-y-0 left-0 rounded-full bg-white/35 transition-[width] duration-150"
              :style="{ width: bufferedPercent + '%' }"
            />
            <!-- 香槟金已播进度 -->
            <div
              class="absolute inset-y-0 left-0 rounded-full bg-gradient-to-r from-[#D4A24E] to-[#E5B869]"
              :style="{ width: progressPercent + '%' }"
            />
          </div>

          <!-- 悬停预览竖线 -->
          <div
            v-if="showScrubPreview"
            class="pointer-events-none absolute top-1/2 h-3.5 w-0.5 -translate-x-1/2 -translate-y-1/2 rounded-full bg-white/75"
            :style="{ left: hoverPercent + '%' }"
          />

          <!-- 悬停时间气泡 -->
          <div
            v-if="showScrubPreview"
            class="pointer-events-none absolute bottom-full mb-2 -translate-x-1/2 rounded-lg border border-white/10 bg-[#101319]/92 px-2.5 py-1 text-xs font-medium tabular-nums text-[#F3D396] shadow-lg backdrop-blur-md"
            :style="{ left: hoverTooltipLeftPercent + '%' }"
          >
            {{ hoverTimeLabel }}
          </div>

          <!-- 香槟金拖拽圆点 -->
          <div
            class="pointer-events-none absolute top-1/2 h-3.5 w-3.5 -translate-x-1/2 -translate-y-1/2 rounded-full bg-[#E5B869] shadow-[0_0_10px_rgba(229,184,105,0.65)] ring-2 ring-white/80 transition-all duration-150"
            :class="
              draggingProgress
                ? 'scale-125 opacity-100'
                : 'opacity-0 group-hover:opacity-100'
            "
            :style="{ left: progressPercent + '%' }"
          />
        </div>

        <!-- 底部按钮栏 -->
        <div class="flex flex-wrap items-center justify-between gap-2">
          <!-- 左侧：上下集 + 快退/播放/快进 + 时间 -->
          <div class="flex min-w-0 items-center gap-0.5 sm:gap-1">
            <button
              v-if="isEpisode"
              type="button"
              data-control="1"
              class="grid h-9 w-9 place-items-center rounded-full text-white/85 transition hover:bg-white/15 hover:text-white disabled:pointer-events-none disabled:opacity-30"
              title="上一集 (P)"
              :disabled="!prevEpisode"
              @click.stop="playPreviousEpisode"
            >
              <SkipBack class="h-4 w-4" />
            </button>

            <button
              type="button"
              data-control="1"
              class="grid h-9 w-9 place-items-center rounded-full text-white/85 transition hover:bg-white/15 hover:text-white"
              title="快退 10 秒 (←)"
              @click.stop="seekRelative(-10)"
            >
              <RotateCcw class="h-[18px] w-[18px]" />
            </button>

            <button
              type="button"
              data-control="1"
              class="grid h-10 w-10 place-items-center rounded-full bg-[#E5B869] text-[#0A0C10] shadow-md transition hover:bg-[#ECC57D] active:scale-95"
              :title="isPlaying ? '暂停 (空格)' : '播放 (空格)'"
              @click.stop="togglePlay"
            >
              <Pause v-if="isPlaying" class="h-5 w-5 fill-current" />
              <Play v-else class="ml-0.5 h-5 w-5 fill-current" />
            </button>

            <button
              type="button"
              data-control="1"
              class="grid h-9 w-9 place-items-center rounded-full text-white/85 transition hover:bg-white/15 hover:text-white"
              title="快进 10 秒 (→)"
              @click.stop="seekRelative(10)"
            >
              <RotateCw class="h-[18px] w-[18px]" />
            </button>

            <button
              v-if="isEpisode"
              type="button"
              data-control="1"
              class="grid h-9 w-9 place-items-center rounded-full text-white/85 transition hover:bg-white/15 hover:text-white disabled:pointer-events-none disabled:opacity-30"
              title="下一集 (N)"
              :disabled="!nextEpisode"
              @click.stop="playNextEpisode"
            >
              <SkipForward class="h-4 w-4" />
            </button>

            <!-- 当前时间 / 总时长 -->
            <div class="ml-1.5 flex shrink-0 items-center gap-1 text-xs tabular-nums text-white/90 sm:text-sm">
              <span>{{ currentTimeLabel }}</span>
              <span class="text-white/35">/</span>
              <span class="text-white/60">{{ durationLabel }}</span>
            </div>
          </div>

          <!-- 右侧：选集 + 字幕 + 倍速 + 音轨 + 音量 + 比例 + 画中画 + 全屏 -->
          <div class="flex shrink-0 items-center gap-0.5 sm:gap-1">
            <!-- 选集 -->
            <button
              v-if="isEpisode"
              type="button"
              data-control="1"
              class="flex h-9 items-center gap-1 rounded-full px-2.5 text-xs font-medium transition hover:bg-white/15"
              :class="showEpisodeDrawer ? 'bg-[#E5B869]/20 text-[#F3D396]' : 'text-white/85'"
              title="选集"
              @click.stop="toggleEpisodeDrawer"
            >
              <ListVideo class="h-4 w-4" />
              <span class="hidden sm:inline">选集</span>
            </button>

            <!-- 字幕 -->
            <button
              type="button"
              data-control="1"
              class="grid h-9 w-9 place-items-center rounded-full transition hover:bg-white/15"
              :class="
                showSubtitlePanel || activeSubtitleId
                  ? 'bg-[#E5B869]/18 text-[#E5B869]'
                  : 'text-white/85'
              "
              title="字幕设置 (C)"
              @click.stop="toggleSubtitlePanel"
            >
              <Subtitles class="h-[18px] w-[18px]" />
            </button>

            <!-- 倍速 -->
            <button
              type="button"
              data-control="1"
              class="grid h-9 min-w-[44px] place-items-center rounded-full px-2 text-xs font-medium tabular-nums transition hover:bg-white/15"
              :class="
                showSpeedMenu || playbackRate !== 1
                  ? 'bg-[#E5B869]/18 text-[#F3D396]'
                  : 'text-white/85'
              "
              title="播放倍速"
              @click.stop="toggleSpeedMenu"
            >
              {{ playbackRate === 1 ? '倍速' : `${playbackRate}×` }}
            </button>

            <!-- 音轨 -->
            <button
              v-if="audioStreams.length > 0"
              type="button"
              data-control="1"
              class="grid h-9 w-9 place-items-center rounded-full transition hover:bg-white/15"
              :class="showAudioMenu ? 'bg-[#E5B869]/18 text-[#E5B869]' : 'text-white/85'"
              title="切换音轨"
              @click.stop="toggleAudioMenu"
            >
              <Headphones class="h-[18px] w-[18px]" />
            </button>

            <!-- 音量控制 -->
            <div class="flex items-center" data-control="1">
              <button
                type="button"
                class="grid h-9 w-9 place-items-center rounded-full text-white/85 transition hover:bg-white/15 hover:text-white"
                :title="muted || volume <= 0.01 ? '取消静音 (M)' : '静音 (M)'"
                @click.stop="toggleMute"
              >
                <VolumeX v-if="muted || volume <= 0.01" class="h-[18px] w-[18px]" />
                <Volume1 v-else-if="volume < 0.5" class="h-[18px] w-[18px]" />
                <Volume2 v-else class="h-[18px] w-[18px]" />
              </button>
              <div class="hidden w-20 items-center px-1 sm:flex">
                <input
                  type="range"
                  min="0"
                  max="100"
                  step="1"
                  :value="muted ? 0 : Math.round(volume * 100)"
                  class="volume-slider h-1 w-full cursor-pointer rounded-full bg-white/25"
                  aria-label="音量调节"
                  @input="handleVolumeSlide"
                />
              </div>
            </div>

            <!-- 画面比例、缩放与旋转 -->
            <button
              type="button"
              data-control="1"
              class="grid h-9 w-9 place-items-center rounded-full transition hover:bg-white/15"
              :class="
                showAspectMenu || hasCustomGeometry
                  ? 'bg-[#E5B869]/18 text-[#E5B869]'
                  : 'text-white/85'
              "
              title="画面比例、缩放、旋转与片头跳过"
              @click.stop="toggleAspectMenu"
            >
              <Monitor class="h-[18px] w-[18px]" />
            </button>

            <!-- 画中画 -->
            <button
              v-if="pipSupported"
              type="button"
              data-control="1"
              class="grid h-9 w-9 place-items-center rounded-full text-white/85 transition hover:bg-white/15 hover:text-white"
              title="画中画"
              @click.stop="togglePip"
            >
              <PictureInPicture2 class="h-[18px] w-[18px]" />
            </button>

            <!-- 全屏 -->
            <button
              type="button"
              data-control="1"
              class="grid h-9 w-9 place-items-center rounded-full text-white/85 transition hover:bg-white/15 hover:text-white"
              :title="isFullscreen ? '退出全屏 (F)' : '全屏播放 (F)'"
              @click.stop="toggleFullscreen"
            >
              <Minimize v-if="isFullscreen" class="h-[18px] w-[18px]" />
              <Maximize v-else class="h-[18px] w-[18px]" />
            </button>
          </div>
        </div>
      </div>

      <!-- 右侧毛玻璃选集抽屉 -->
      <transition
        enter-active-class="transition duration-200 ease-out"
        enter-from-class="translate-x-full"
        enter-to-class="translate-x-0"
        leave-active-class="transition duration-200 ease-in"
        leave-from-class="translate-x-0"
        leave-to-class="translate-x-full"
      >
        <aside
          v-if="showEpisodeDrawer"
          class="absolute right-0 top-0 z-50 flex h-full w-80 max-w-[85vw] flex-col border-l border-white/10 bg-[#0D0F14]/92 backdrop-blur-xl"
          :class="isDesktopWindow && !isFullscreen ? 'pt-[40px]' : ''"
          @click.stop
        >
          <div class="flex items-center justify-between border-b border-white/10 px-4 py-3.5">
            <div>
              <h3 class="text-sm font-semibold text-white">选集播放</h3>
              <p class="mt-0.5 text-xs text-white/50 tabular-nums">
                {{ episodeListLoaded ? `本季共 ${episodeList.length} 集` : '正在加载剧集列表...' }}
              </p>
            </div>
            <button
              type="button"
              class="grid h-8 w-8 place-items-center rounded-full bg-white/10 text-white/80 transition hover:bg-white/20 hover:text-white"
              title="关闭"
              @click.stop="showEpisodeDrawer = false"
            >
              <X class="h-4 w-4" />
            </button>
          </div>

          <div class="flex-1 overflow-y-auto px-3 py-3">
            <div v-if="episodeListLoading" class="flex items-center justify-center py-12">
              <Loader2 class="h-6 w-6 animate-spin text-[#E5B869]" />
            </div>
            <div v-else-if="episodeList.length === 0" class="py-12 text-center text-sm text-white/50">
              暂时没有更多剧集
            </div>
            <div v-else class="space-y-1.5">
              <button
                v-for="ep in episodeList"
                :key="ep.Id"
                type="button"
                class="flex w-full items-center gap-3 rounded-xl px-3 py-2.5 text-left transition"
                :class="
                  ep.Id === activePlayback.item.Id
                    ? 'bg-[#E5B869]/18 ring-1 ring-[#E5B869]/55'
                    : 'bg-white/[0.04] hover:bg-white/10'
                "
                @click.stop="switchEpisode(ep)"
              >
                <span
                  class="grid h-8 w-8 shrink-0 place-items-center rounded-lg text-xs font-semibold tabular-nums"
                  :class="
                    ep.Id === activePlayback.item.Id
                      ? 'bg-[#E5B869]/25 text-[#F3D396]'
                      : 'bg-white/10 text-white/70'
                  "
                >
                  {{ ep.IndexNumber != null ? ep.IndexNumber : '—' }}
                </span>
                <span class="min-w-0 flex-1">
                  <span class="block truncate text-sm text-white/92">{{ ep.Name || '未命名剧集' }}</span>
                  <span class="mt-0.5 block truncate text-xs text-white/45">
                    {{
                      [
                        ep.IndexNumber != null ? `第 ${ep.IndexNumber} 集` : '',
                        ep.RunTimeTicks ? formatRuntimeTicks(ep.RunTimeTicks) : '',
                      ]
                        .filter(Boolean)
                        .join(' · ')
                    }}
                  </span>
                </span>
                <Play
                  v-if="ep.Id === activePlayback.item.Id"
                  class="h-4 w-4 shrink-0 fill-[#E5B869] text-[#E5B869]"
                />
              </button>
            </div>
          </div>
        </aside>
      </transition>

      <!-- 字幕弹出设置面板 -->
      <transition
        enter-active-class="transition duration-150 ease-out"
        enter-from-class="opacity-0 translate-y-2"
        enter-to-class="opacity-100 translate-y-0"
        leave-active-class="transition duration-150 ease-in"
        leave-from-class="opacity-100 translate-y-0"
        leave-to-class="opacity-0 translate-y-2"
      >
        <div
          v-if="showSubtitlePanel"
          class="absolute bottom-24 right-4 z-40 w-80 max-w-[90vw] overflow-hidden rounded-2xl border border-white/10 bg-[#101319]/92 shadow-2xl backdrop-blur-xl sm:right-6"
          @click.stop
        >
          <div class="flex items-center justify-between border-b border-white/10 px-4 py-3">
            <h3 class="text-sm font-semibold text-white">字幕与在线搜字幕</h3>
            <button
              type="button"
              class="grid h-7 w-7 place-items-center rounded-full bg-white/10 text-white/80 transition hover:bg-white/20 hover:text-white"
              title="关闭"
              @click.stop="showSubtitlePanel = false"
            >
              <X class="h-4 w-4" />
            </button>
          </div>

          <!-- 字幕设置 / 在线搜字幕 切换条 -->
          <div class="grid grid-cols-2 gap-1.5 border-b border-white/10 px-4 py-2.5">
            <button
              type="button"
              class="rounded-xl py-1.5 text-xs font-medium transition"
              :class="
                subtitlePopoverTab === 'settings'
                  ? 'bg-[#E5B869]/22 text-[#F3D396] ring-1 ring-[#E5B869]/45'
                  : 'bg-white/[0.05] text-white/75 hover:bg-white/10'
              "
              @click.stop="subtitlePopoverTab = 'settings'"
            >
              字幕设置
            </button>
            <button
              type="button"
              class="flex items-center justify-center gap-1 rounded-xl py-1.5 text-xs font-medium transition"
              :class="
                subtitlePopoverTab === 'online'
                  ? 'bg-[#E5B869]/22 text-[#F3D396] ring-1 ring-[#E5B869]/45'
                  : 'bg-white/[0.05] text-white/75 hover:bg-white/10'
              "
              @click.stop="openOnlineSubtitleTab"
            >
              <Search class="h-3.5 w-3.5" />
              <span>在线搜字幕</span>
            </button>
          </div>

          <!-- 标签 2：在线搜索与一键下载字幕 -->
          <div
            v-if="subtitlePopoverTab === 'online'"
            class="max-h-[58vh] space-y-3 overflow-y-auto px-4 py-3.5"
          >
            <div class="flex items-center gap-1.5">
              <button
                v-for="opt in onlineSubLangOptions"
                :key="opt.value"
                type="button"
                class="flex-1 rounded-lg py-1.5 text-xs font-medium transition"
                :class="
                  onlineSubLang === opt.value
                    ? 'bg-[#E5B869]/22 text-[#F3D396] ring-1 ring-[#E5B869]/50'
                    : 'bg-white/[0.06] text-white/75 hover:bg-white/12'
                "
                @click.stop="
                  onlineSubLang = opt.value;
                  searchOnlineSubtitles();
                "
              >
                {{ opt.label }}
              </button>
              <button
                type="button"
                class="gold-btn flex h-8 items-center gap-1 rounded-lg px-2.5 text-xs"
                :disabled="onlineSubSearching"
                @click.stop="searchOnlineSubtitles"
              >
                <Loader2 v-if="onlineSubSearching" class="h-3.5 w-3.5 animate-spin" />
                <Search v-else class="h-3.5 w-3.5" />
                <span>搜索</span>
              </button>
            </div>

            <div
              v-if="onlineSubSearching"
              class="flex items-center justify-center gap-2 py-8 text-xs text-white/65"
            >
              <Loader2 class="h-4 w-4 animate-spin text-[#E5B869]" />
              <span>正在检索在线字幕...</span>
            </div>

            <div
              v-else-if="onlineSubError"
              class="rounded-xl border border-[#E5484D]/30 bg-[#E5484D]/12 px-3 py-2.5 text-xs leading-relaxed text-[#F28488]"
            >
              {{ onlineSubError }}
            </div>

            <div
              v-else-if="onlineSubSearchedOnce && onlineSubResults.length === 0"
              class="rounded-xl bg-white/[0.04] px-3 py-3 text-xs leading-relaxed text-white/55"
            >
              暂未检索到匹配的在线字幕，可切换语言或确认影库已配置字幕插件。
            </div>

            <div v-else class="space-y-2">
              <div
                v-for="(sub, idx) in onlineSubResults"
                :key="sub.Id || idx"
                class="rounded-xl border border-white/10 bg-white/[0.04] p-2.5"
              >
                <p class="break-words text-xs font-medium leading-snug text-white/92">
                  {{ sub.Name || '在线匹配字幕' }}
                </p>
                <div class="mt-1.5 flex flex-wrap items-center gap-1.5 text-[10px] text-white/55">
                  <span
                    v-if="sub.Format"
                    class="rounded bg-white/12 px-1.5 py-0.5 font-medium uppercase text-white/80"
                  >
                    {{ sub.Format }}
                  </span>
                  <span
                    v-if="sub.IsHashMatch"
                    class="rounded bg-[#4CC38A]/18 px-1.5 py-0.5 font-medium text-[#4CC38A]"
                  >
                    精准匹配
                  </span>
                  <span v-if="sub.ProviderName">{{ sub.ProviderName }}</span>
                  <span v-if="sub.DownloadCount" class="tabular-nums">{{ sub.DownloadCount }} 次下载</span>
                </div>
                <button
                  type="button"
                  class="mt-2 flex w-full items-center justify-center gap-1.5 rounded-lg py-1.5 text-[11px] font-medium transition"
                  :class="
                    sub.Id && downloadedSubIds.includes(sub.Id)
                      ? 'border border-[#4CC38A]/35 bg-[#4CC38A]/15 text-[#4CC38A]'
                      : 'gold-btn'
                  "
                  :disabled="Boolean(downloadingSubId)"
                  @click.stop="downloadAndApplyOnlineSubtitle(sub)"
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

          <!-- 标签 1：原有字幕设置 -->
          <div v-else class="max-h-[58vh] space-y-4 overflow-y-auto px-4 py-3.5">
            <!-- 字幕总开关 -->
            <div class="flex items-center justify-between">
              <span class="text-sm text-white/85">显示字幕</span>
              <button
                type="button"
                role="switch"
                :aria-checked="Boolean(activeSubtitleId)"
                class="relative h-6 w-11 rounded-full transition"
                :class="activeSubtitleId ? 'bg-[#E5B869]' : 'bg-white/20'"
                @click.stop="activeSubtitleId ? turnOffSubtitle() : handleEnableFirstSubtitle()"
              >
                <span
                  class="absolute top-0.5 h-5 w-5 rounded-full bg-white shadow transition-transform"
                  :class="activeSubtitleId ? 'translate-x-5' : 'translate-x-0.5'"
                />
              </button>
            </div>

            <!-- 影库在线字幕 -->
            <div v-if="subtitleStreams.length > 0" class="space-y-2">
              <p class="text-xs font-medium text-white/50">影库在线字幕</p>
              <div class="space-y-1.5">
                <button
                  v-for="s in subtitleStreams"
                  :key="`server-${s.Index}`"
                  type="button"
                  class="flex w-full items-center justify-between gap-2 rounded-xl px-3 py-2 text-left text-xs transition"
                  :class="
                    activeSubtitleId === `server-${s.Index}`
                      ? 'bg-[#E5B869]/18 text-[#F3D396] ring-1 ring-[#E5B869]/50'
                      : 'bg-white/[0.05] text-white/85 hover:bg-white/10'
                  "
                  :disabled="loadingSubtitleId === `server-${s.Index}`"
                  @click.stop="loadServerSubtitle(s)"
                >
                  <span class="truncate">{{ s.DisplayTitle || s.Title || s.Language || '在线字幕' }}</span>
                  <span class="flex shrink-0 items-center gap-1.5">
                    <Loader2
                      v-if="loadingSubtitleId === `server-${s.Index}`"
                      class="h-3.5 w-3.5 animate-spin text-[#E5B869]"
                    />
                    <span
                      v-else-if="s.IsDefault"
                      class="rounded bg-white/12 px-1.5 py-0.5 text-[10px] text-white/75"
                    >
                      默认
                    </span>
                    <Check
                      v-if="activeSubtitleId === `server-${s.Index}`"
                      class="h-3.5 w-3.5 text-[#E5B869]"
                    />
                  </span>
                </button>
              </div>
            </div>

            <!-- 已挂载的本地字幕 -->
            <div v-if="localSubtitleTracks.length > 0" class="space-y-2">
              <p class="text-xs font-medium text-white/50">已挂载本地字幕</p>
              <div class="space-y-1.5">
                <button
                  v-for="t in localSubtitleTracks"
                  :key="t.id"
                  type="button"
                  class="flex w-full items-center justify-between gap-2 rounded-xl px-3 py-2 text-left text-xs transition"
                  :class="
                    activeSubtitleId === t.id
                      ? 'bg-[#E5B869]/18 text-[#F3D396] ring-1 ring-[#E5B869]/50'
                      : 'bg-white/[0.05] text-white/85 hover:bg-white/10'
                  "
                  @click.stop="selectSubtitleTrack(t.id)"
                >
                  <span class="truncate">{{ t.label }}</span>
                  <Check v-if="activeSubtitleId === t.id" class="h-3.5 w-3.5 shrink-0 text-[#E5B869]" />
                </button>
              </div>
            </div>

            <p
              v-if="subtitleStreams.length === 0 && localSubtitleTracks.length === 0"
              class="rounded-xl bg-white/[0.04] px-3 py-2 text-xs text-white/50"
            >
              当前片源未附带在线字幕，可在下方挂载本地字幕文件。
            </p>

            <!-- 本地字幕上传 -->
            <div class="space-y-2">
              <p class="text-xs font-medium text-white/50">挂载本地字幕</p>
              <button
                type="button"
                class="flex w-full items-center justify-center gap-2 rounded-xl border border-dashed border-white/20 bg-white/[0.03] px-3 py-2.5 text-xs font-medium text-white/85 transition hover:border-[#E5B869]/60 hover:bg-[#E5B869]/10 hover:text-[#F3D396]"
                @click.stop="triggerLocalSubtitleUpload"
              >
                <Upload class="h-4 w-4 text-[#E5B869]" />
                选择本地字幕文件
              </button>
              <input
                ref="fileInputRef"
                type="file"
                accept=".srt,.vtt,.ass,.ssa"
                multiple
                class="hidden"
                @change="handleFileInputChange"
              />
              <p class="text-[11px] leading-relaxed text-white/45">
                支持常见字幕文件（.srt / .vtt / .ass），也可直接拖入播放窗口。
              </p>
            </div>

            <!-- 字幕字号 -->
            <div class="space-y-2">
              <p class="text-xs font-medium text-white/50">字幕字号</p>
              <div class="grid grid-cols-4 gap-1.5">
                <button
                  v-for="opt in sizeOptions"
                  :key="opt.value"
                  type="button"
                  class="rounded-lg px-2 py-1.5 text-xs font-medium transition"
                  :class="
                    subtitleSize === opt.value
                      ? 'bg-[#E5B869]/22 text-[#F3D396] ring-1 ring-[#E5B869]/55'
                      : 'bg-white/[0.05] text-white/75 hover:bg-white/10'
                  "
                  @click.stop="subtitleSize = opt.value"
                >
                  {{ opt.label }}
                </button>
              </div>
            </div>

            <!-- 字幕时间微调 -->
            <div class="space-y-2">
              <div class="flex items-center justify-between">
                <span class="text-xs font-medium text-white/50">时间微调（延后/提前）</span>
                <span class="text-xs tabular-nums text-[#F3D396]">
                  {{ subtitleOffset > 0 ? '+' : '' }}{{ subtitleOffset.toFixed(1) }} 秒
                </span>
              </div>
              <div class="flex items-center gap-2">
                <button
                  type="button"
                  class="flex-1 rounded-lg bg-white/[0.06] px-2 py-1.5 text-xs text-white/85 transition hover:bg-white/12"
                  @click.stop="applySubtitleOffset(-0.5)"
                >
                  −0.5 秒
                </button>
                <button
                  type="button"
                  class="rounded-lg bg-white/[0.06] px-2.5 py-1.5 text-xs text-white/75 transition hover:bg-white/12"
                  @click.stop="resetSubtitleOffset"
                >
                  归零
                </button>
                <button
                  type="button"
                  class="flex-1 rounded-lg bg-white/[0.06] px-2 py-1.5 text-xs text-white/85 transition hover:bg-white/12"
                  @click.stop="applySubtitleOffset(0.5)"
                >
                  +0.5 秒
                </button>
              </div>
            </div>

            <!-- 字幕背景底板 -->
            <div class="flex items-center justify-between">
              <span class="text-sm text-white/85">半透明字幕底色</span>
              <button
                type="button"
                role="switch"
                :aria-checked="subtitleBgEnabled"
                class="relative h-6 w-11 rounded-full transition"
                :class="subtitleBgEnabled ? 'bg-[#E5B869]' : 'bg-white/20'"
                @click.stop="subtitleBgEnabled = !subtitleBgEnabled"
              >
                <span
                  class="absolute top-0.5 h-5 w-5 rounded-full bg-white shadow transition-transform"
                  :class="subtitleBgEnabled ? 'translate-x-5' : 'translate-x-0.5'"
                />
              </button>
            </div>
          </div>
        </div>
      </transition>

      <!-- 倍速菜单 -->
      <transition
        enter-active-class="transition duration-150 ease-out"
        enter-from-class="opacity-0 translate-y-2"
        enter-to-class="opacity-100 translate-y-0"
        leave-active-class="transition duration-150 ease-in"
        leave-from-class="opacity-100 translate-y-0"
        leave-to-class="opacity-0 translate-y-2"
      >
        <div
          v-if="showSpeedMenu"
          class="absolute bottom-24 right-4 z-40 w-40 overflow-hidden rounded-2xl border border-white/10 bg-[#101319]/92 p-1.5 shadow-2xl backdrop-blur-xl sm:right-6"
          @click.stop
        >
          <div class="px-3 py-1.5 text-[11px] font-medium text-white/45">播放速度</div>
          <button
            v-for="rate in speedOptions"
            :key="rate"
            type="button"
            class="flex w-full items-center justify-between rounded-xl px-3 py-2 text-sm tabular-nums transition"
            :class="
              playbackRate === rate
                ? 'bg-[#E5B869]/18 text-[#F3D396]'
                : 'text-white/85 hover:bg-white/10'
            "
            @click.stop="setPlaybackRate(rate)"
          >
            <span>{{ rate }}×</span>
            <Check v-if="playbackRate === rate" class="h-4 w-4 text-[#E5B869]" />
          </button>
        </div>
      </transition>

      <!-- 音轨切换菜单 -->
      <transition
        enter-active-class="transition duration-150 ease-out"
        enter-from-class="opacity-0 translate-y-2"
        enter-to-class="opacity-100 translate-y-0"
        leave-active-class="transition duration-150 ease-in"
        leave-from-class="opacity-100 translate-y-0"
        leave-to-class="opacity-0 translate-y-2"
      >
        <div
          v-if="showAudioMenu"
          class="absolute bottom-24 right-4 z-40 w-64 overflow-hidden rounded-2xl border border-white/10 bg-[#101319]/92 p-1.5 shadow-2xl backdrop-blur-xl sm:right-6"
          @click.stop
        >
          <div class="px-3 py-1.5 text-[11px] font-medium text-white/45">选择音轨</div>
          <button
            v-for="a in audioStreams"
            :key="a.Index"
            type="button"
            class="flex w-full items-center justify-between gap-2 rounded-xl px-3 py-2 text-left text-xs transition"
            :class="
              currentAudioIndex === a.Index
                ? 'bg-[#E5B869]/18 text-[#F3D396]'
                : 'text-white/85 hover:bg-white/10'
            "
            @click.stop="handleSwitchAudio(a)"
          >
            <span class="truncate">{{ a.DisplayTitle || a.Title || a.Language || '默认音轨' }}</span>
            <span class="flex shrink-0 items-center gap-1.5">
              <span
                v-if="a.IsDefault"
                class="rounded bg-white/12 px-1.5 py-0.5 text-[10px] text-white/75"
              >
                默认
              </span>
              <Check v-if="currentAudioIndex === a.Index" class="h-3.5 w-3.5 text-[#E5B869]" />
            </span>
          </button>
        </div>
      </transition>

      <!-- 画面比例 / 缩放 / 旋转与片头跳过菜单 -->
      <transition
        enter-active-class="transition duration-150 ease-out"
        enter-from-class="opacity-0 translate-y-2"
        enter-to-class="opacity-100 translate-y-0"
        leave-active-class="transition duration-150 ease-in"
        leave-from-class="opacity-100 translate-y-0"
        leave-to-class="opacity-0 translate-y-2"
      >
        <div
          v-if="showAspectMenu"
          class="absolute bottom-24 right-4 z-40 max-h-[68vh] w-72 max-w-[90vw] overflow-y-auto rounded-2xl border border-white/10 bg-[#101319]/94 p-3 shadow-2xl backdrop-blur-xl sm:right-6"
          @click.stop
        >
          <div class="mb-2 flex items-center justify-between px-1">
            <span class="text-xs font-semibold text-white">画面调节与片头跳过</span>
            <button
              v-if="hasCustomGeometry"
              type="button"
              class="text-[11px] font-medium text-[#E5B869] hover:underline"
              @click.stop="resetVideoGeometry"
            >
              恢复默认
            </button>
          </div>

          <!-- 画面比例 -->
          <div class="space-y-1">
            <div class="px-1 text-[11px] font-medium text-white/45">画面比例</div>
            <button
              v-for="opt in aspectOptions"
              :key="opt.value"
              type="button"
              class="flex w-full items-center justify-between gap-2 rounded-xl px-2.5 py-2 text-left transition"
              :class="
                aspectMode === opt.value
                  ? 'bg-[#E5B869]/18 text-[#F3D396]'
                  : 'text-white/85 hover:bg-white/10'
              "
              @click.stop="setAspectMode(opt.value)"
            >
              <div>
                <div class="text-xs font-medium">{{ opt.label }}</div>
                <div class="text-[10px] text-white/45">{{ opt.desc }}</div>
              </div>
              <Check v-if="aspectMode === opt.value" class="h-3.5 w-3.5 shrink-0 text-[#E5B869]" />
            </button>
          </div>

          <!-- 画面缩放 -->
          <div class="mt-3 space-y-1.5 border-t border-white/10 pt-3">
            <div class="px-1 text-[11px] font-medium text-white/45">画面缩放</div>
            <div class="grid grid-cols-4 gap-1.5">
              <button
                v-for="z in zoomOptions"
                :key="z.value"
                type="button"
                class="rounded-lg py-1.5 text-xs font-medium tabular-nums transition"
                :class="
                  videoZoom === z.value
                    ? 'bg-[#E5B869]/22 text-[#F3D396] ring-1 ring-[#E5B869]/50'
                    : 'bg-white/[0.06] text-white/80 hover:bg-white/12'
                "
                @click.stop="setVideoZoom(z.value)"
              >
                {{ z.label }}
              </button>
            </div>
          </div>

          <!-- 画面旋转 -->
          <div class="mt-3 space-y-1.5 border-t border-white/10 pt-3">
            <div class="px-1 text-[11px] font-medium text-white/45">画面旋转</div>
            <div class="grid grid-cols-4 gap-1.5">
              <button
                v-for="deg in rotateOptions"
                :key="deg"
                type="button"
                class="rounded-lg py-1.5 text-xs font-medium tabular-nums transition"
                :class="
                  videoRotate === deg
                    ? 'bg-[#E5B869]/22 text-[#F3D396] ring-1 ring-[#E5B869]/50'
                    : 'bg-white/[0.06] text-white/80 hover:bg-white/12'
                "
                @click.stop="setVideoRotate(deg)"
              >
                {{ deg }}°
              </button>
            </div>
          </div>

          <!-- 跳过片头 / 片尾 -->
          <div class="mt-3 space-y-2 border-t border-white/10 pt-3">
            <div class="flex items-center justify-between px-1">
              <span class="text-xs font-medium text-white/85">跳过片头 / 片尾</span>
              <button
                type="button"
                role="switch"
                :aria-checked="skipEnabled"
                class="relative h-5 w-10 rounded-full transition"
                :class="skipEnabled ? 'bg-[#E5B869]' : 'bg-white/20'"
                @click.stop="toggleSkipEnabled"
              >
                <span
                  class="absolute top-0.5 h-4 w-4 rounded-full bg-white shadow transition-transform"
                  :class="skipEnabled ? 'translate-x-5' : 'translate-x-0.5'"
                />
              </button>
            </div>
            <p
              v-if="chapterDetectedLabel"
              class="rounded-lg bg-[#E5B869]/12 px-2 py-1 text-[10px] text-[#F3D396]"
            >
              {{ chapterDetectedLabel }}
            </p>
            <div class="flex items-center justify-between px-1 text-xs">
              <span class="text-white/60">片头时长</span>
              <div class="flex items-center gap-1.5">
                <button
                  type="button"
                  class="rounded bg-white/10 px-2 py-0.5 text-[11px] text-white/85 hover:bg-white/20"
                  @click.stop="adjustSkipIntroSec(-15)"
                >
                  -15s
                </button>
                <span class="w-10 text-center tabular-nums text-[#F3D396]">{{ skipIntroSec }}s</span>
                <button
                  type="button"
                  class="rounded bg-white/10 px-2 py-0.5 text-[11px] text-white/85 hover:bg-white/20"
                  @click.stop="adjustSkipIntroSec(15)"
                >
                  +15s
                </button>
              </div>
            </div>
            <div class="flex items-center justify-between px-1 text-xs">
              <span class="text-white/60">片尾时长</span>
              <div class="flex items-center gap-1.5">
                <button
                  type="button"
                  class="rounded bg-white/10 px-2 py-0.5 text-[11px] text-white/85 hover:bg-white/20"
                  @click.stop="adjustSkipOutroSec(-15)"
                >
                  -15s
                </button>
                <span class="w-10 text-center tabular-nums text-[#F3D396]">{{ skipOutroSec }}s</span>
                <button
                  type="button"
                  class="rounded bg-white/10 px-2 py-0.5 text-[11px] text-white/85 hover:bg-white/20"
                  @click.stop="adjustSkipOutroSec(15)"
                >
                  +15s
                </button>
              </div>
            </div>
          </div>
        </div>
      </transition>

      <!-- 片尾下一集自动连播倒计时浮卡 -->
      <transition
        enter-active-class="transition duration-200 ease-out"
        enter-from-class="opacity-0 translate-y-3 scale-95"
        enter-to-class="opacity-100 translate-y-0 scale-100"
        leave-active-class="transition duration-200 ease-in"
        leave-from-class="opacity-100 translate-y-0 scale-100"
        leave-to-class="opacity-0 translate-y-3 scale-95"
      >
        <div
          v-if="showNextEpisodePrompt && nextEpisode"
          class="absolute bottom-28 right-4 z-40 w-80 max-w-[calc(100vw-2rem)] overflow-hidden rounded-2xl border border-white/12 bg-[#101319]/92 p-4 shadow-2xl backdrop-blur-xl sm:right-6"
          @click.stop
        >
          <div class="flex items-start gap-3.5">
            <div class="relative h-11 w-11 shrink-0">
              <svg viewBox="0 0 36 36" class="h-11 w-11 -rotate-90">
                <circle
                  cx="18"
                  cy="18"
                  r="15.5"
                  fill="none"
                  stroke="rgba(255,255,255,0.14)"
                  stroke-width="3"
                />
                <circle
                  cx="18"
                  cy="18"
                  r="15.5"
                  fill="none"
                  stroke="#E5B869"
                  stroke-width="3"
                  stroke-linecap="round"
                  :stroke-dasharray="97.4"
                  :stroke-dashoffset="97.4 * (1 - nextCountdownProgress)"
                />
              </svg>
              <span
                class="absolute inset-0 grid place-items-center text-xs font-semibold tabular-nums text-[#F3D396]"
              >
                {{ nextEpisodeCountdown }}
              </span>
            </div>

            <div class="min-w-0 flex-1">
              <p class="text-[11px] font-medium text-[#E5B869]">即将自动播放下一集</p>
              <h3 class="mt-0.5 truncate text-sm font-semibold text-white">
                {{ nextEpisode.Name || '下一集' }}
              </h3>
              <p v-if="nextEpisode.IndexNumber != null" class="mt-0.5 text-xs text-white/55">
                第 {{ nextEpisode.IndexNumber }} 集 · {{ nextEpisodeCountdown }} 秒后开始
              </p>
            </div>
          </div>

          <div class="mt-3.5 flex items-center justify-end gap-2">
            <button
              type="button"
              class="rounded-xl px-3.5 py-1.5 text-xs text-white/75 transition hover:bg-white/10 hover:text-white"
              @click.stop="cancelNextEpisodeCountdown(true)"
            >
              取消连播
            </button>
            <button
              type="button"
              class="gold-btn rounded-xl px-3.5 py-1.5 text-xs"
              @click.stop="playNextEpisode"
            >
              立即播放
            </button>
          </div>
        </div>
      </transition>

      <!-- 友好错误恢复卡片 -->
      <transition
        enter-active-class="transition duration-200 ease-out"
        enter-from-class="opacity-0 scale-95"
        enter-to-class="opacity-100 scale-100"
        leave-active-class="transition duration-200 ease-in"
        leave-from-class="opacity-100 scale-100"
        leave-to-class="opacity-0 scale-95"
      >
        <div
          v-if="errorText"
          class="absolute inset-0 z-30 flex items-center justify-center bg-black/72 px-4 backdrop-blur-sm"
        >
          <div
            class="w-full max-w-md overflow-hidden rounded-3xl border border-white/10 bg-[#101319]/95 p-6 shadow-2xl"
          >
            <div class="flex items-start gap-3.5">
              <span
                class="grid h-11 w-11 shrink-0 place-items-center rounded-2xl bg-[#E5484D]/15 text-[#F28488]"
              >
                <AlertCircle class="h-6 w-6" />
              </span>
              <div class="min-w-0">
                <h3 class="text-base font-semibold text-white">当前影片暂时无法内置播放</h3>
                <p class="mt-1 break-words text-sm leading-relaxed text-white/65">
                  {{ errorText }}
                </p>
              </div>
            </div>

            <div class="mt-6 flex flex-wrap items-center justify-end gap-2">
              <button
                type="button"
                class="rounded-xl px-3.5 py-2 text-xs font-medium text-white/75 transition hover:bg-white/10 hover:text-white"
                @click.stop="handleClose"
              >
                退出播放
              </button>
              <button
                v-if="playMode === 'direct'"
                type="button"
                class="ghost-btn rounded-xl px-3.5 py-2 text-xs font-medium"
                @click.stop="retryWithCompatMode"
              >
                切换兼容流畅模式
              </button>
              <button
                type="button"
                class="ghost-btn rounded-xl px-3.5 py-2 text-xs font-medium"
                @click.stop="retryPlayback"
              >
                重新加载
              </button>
              <button
                type="button"
                class="gold-btn flex items-center gap-1.5 rounded-xl px-3.5 py-2 text-xs"
                @click.stop="handleLaunchExternal"
              >
                <ExternalLink class="h-3.5 w-3.5" />
                <span>本机播放器打开</span>
              </button>
            </div>
          </div>
        </div>
      </transition>

      <!-- 拖拽本地字幕蒙层 -->
      <transition
        enter-active-class="transition duration-150 ease-out"
        enter-from-class="opacity-0"
        enter-to-class="opacity-100"
        leave-active-class="transition duration-150 ease-in"
        leave-from-class="opacity-100"
        leave-to-class="opacity-0"
      >
        <div
          v-if="isDraggingFiles"
          class="pointer-events-none absolute inset-0 z-50 flex items-center justify-center bg-[#E5B869]/10 backdrop-blur-[2px]"
        >
          <div
            class="rounded-3xl border-2 border-dashed border-[#E5B869]/75 bg-[#0D0F14]/85 px-10 py-8 text-center shadow-2xl backdrop-blur-md"
          >
            <Upload class="mx-auto h-10 w-10 text-[#E5B869]" />
            <p class="mt-3 text-base font-medium text-white">松手即可挂载字幕</p>
            <p class="mt-1 text-xs text-white/60">支持 .srt / .vtt / .ass 字幕文件</p>
          </div>
        </div>
      </transition>

      <!-- 快捷键与触控手势帮助弹窗 -->
      <ShortcutsHelpModal :open="showShortcutsModal" @close="showShortcutsModal = false" />
    </div>
  </Teleport>
</template>

<style scoped>
.volume-slider {
  -webkit-appearance: none;
  appearance: none;
  accent-color: #e5b869;
}

.volume-slider::-webkit-slider-thumb {
  -webkit-appearance: none;
  appearance: none;
  height: 12px;
  width: 12px;
  border-radius: 9999px;
  background: #e5b869;
  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.65);
  cursor: pointer;
}

.volume-slider::-moz-range-thumb {
  height: 12px;
  width: 12px;
  border: none;
  border-radius: 9999px;
  background: #e5b869;
  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.65);
  cursor: pointer;
}

aside::-webkit-scrollbar,
div::-webkit-scrollbar {
  width: 6px;
  height: 6px;
}

aside::-webkit-scrollbar-thumb,
div::-webkit-scrollbar-thumb {
  background: rgba(255, 255, 255, 0.18);
  border-radius: 9999px;
}

aside::-webkit-scrollbar-track,
div::-webkit-scrollbar-track {
  background: transparent;
}
</style>
