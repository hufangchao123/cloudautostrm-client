<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import {
  AlertCircle,
  ArrowLeft,
  Check,
  ExternalLink,
  Gauge,
  Headphones,
  ListVideo,
  Loader2,
  Maximize,
  Minimize,
  MonitorPlay,
  Pause,
  Play,
  Radio,
  RefreshCw,
  RotateCcw,
  RotateCw,
  SkipBack,
  SkipForward,
  SlidersHorizontal,
  Subtitles,
  Upload,
  Volume1,
  Volume2,
  VolumeX,
  X,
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
import { formatRuntimeTicks, remapStreamUrlToLine } from '@/services/emby';
import {
  getDesktopFullscreen,
  setMpvBounds,
  subscribeDesktopFullscreen,
  toggleDesktopFullscreen,
} from '@/services/platform';
import type { EmbyItem, MpvTrackInfo } from '@/types/media';

type DockPanel = null | 'episodes' | 'subtitles' | 'audio' | 'speed' | 'lines';

const stageRef = ref<HTMLDivElement | null>(null);
const scrubberRef = ref<HTMLDivElement | null>(null);

const activePanel = ref<DockPanel>(null);
const isFullscreen = ref<boolean>(false);
const testingLines = ref<boolean>(false);
const lastNonZeroVolume = ref<number>(100);

const hoveringScrub = ref<boolean>(false);
const draggingScrub = ref<boolean>(false);
const hoverScrubPercent = ref<number>(0);
const hoverScrubSec = ref<number>(0);
const dragScrubSec = ref<number>(0);

const bufferingElapsedSec = ref<number>(0);

let resizeObserver: ResizeObserver | null = null;
let unsubscribeFullscreen: (() => void) | null = null;
let bufferingTicker: number | null = null;
let rafBoundsId: number | null = null;

const speedOptions = [0.5, 0.75, 1, 1.25, 1.5, 2, 3];

const session = computed(() => activeMpvSession.value);

const audioTracks = computed<MpvTrackInfo[]>(() =>
  (session.value?.tracks || []).filter((t) => t.type === 'audio')
);

const subTracks = computed<MpvTrackInfo[]>(() =>
  (session.value?.tracks || []).filter((t) => t.type === 'sub')
);

const isEpisode = computed(() => session.value?.playback.item.Type === 'Episode');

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

const showSlowBufferHint = computed(() => {
  const s = session.value;
  if (!s) return false;
  return Boolean(s.buffering && !s.lastError && bufferingElapsedSec.value >= 8);
});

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

function syncStageBoundsNow(): void {
  const s = session.value;
  const el = stageRef.value;
  if (!s || !el) {
    void setMpvBounds({ x: 0, y: 0, width: 0, height: 0, visible: false });
    return;
  }
  const blocked = Boolean(s.lastError) || showLineModal.value || playbackLoading.value;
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
  activePanel.value = activePanel.value === panel ? null : panel;
  if (activePanel.value === 'lines') {
    void handleSpeedTestLines();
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
  if (isFullscreen.value) {
    void toggleDesktopFullscreen();
  }
  void stopNativeMpvSession(false);
}

function isEditableElement(target: EventTarget | null): boolean {
  if (!(target instanceof HTMLElement)) return false;
  const tag = target.tagName;
  return tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || target.isContentEditable;
}

function handleKeyDown(e: KeyboardEvent): void {
  if (!session.value) return;
  if (showLineModal.value) {
    if (e.key === 'Escape') {
      showLineModal.value = false;
      e.preventDefault();
    }
    return;
  }
  if (isEditableElement(e.target)) return;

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

watch(
  session,
  (nextSession, prevSession) => {
    if (nextSession && !prevSession) {
      activePanel.value = null;
      bufferingElapsedSec.value = 0;
      void getDesktopFullscreen().then((full) => {
        isFullscreen.value = full;
      });
      nextTick(() => {
        attachResizeObserver();
        scheduleBoundsSync();
      });
    } else if (!nextSession) {
      activePanel.value = null;
      stopBufferingTicker();
      bufferingElapsedSec.value = 0;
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
  if (buffering) {
    bufferingTicker = window.setInterval(() => {
      bufferingElapsedSec.value += 1;
    }, 1000);
  }
});

watch(
  [activePanel, activeErrorText, showSlowBufferHint, showLineModal, playbackLoading, isFullscreen],
  () => {
    nextTick(scheduleBoundsSync);
  }
);

onMounted(() => {
  window.addEventListener('resize', scheduleBoundsSync);
  window.addEventListener('keydown', handleKeyDown);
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
  detachResizeObserver();
  window.removeEventListener('resize', scheduleBoundsSync);
  window.removeEventListener('keydown', handleKeyDown);
  unsubscribeFullscreen?.();
  unsubscribeFullscreen = null;
  void setMpvBounds({ x: 0, y: 0, width: 0, height: 0, visible: false });
});
</script>

<template>
  <Teleport to="body">
    <div
      v-if="session"
      class="fixed inset-0 z-[90] flex flex-col bg-[#050608] text-[#EEF0F5] select-none"
    >
      <!-- Top Cinema Bar (52px, draggable empty space, preserves 152px right clearance for Windows buttons) -->
      <header
        class="app-drag flex h-[52px] shrink-0 items-center justify-between gap-3 border-b border-white/[0.06] bg-[#0B0D12] pl-3.5"
        :class="isFullscreen ? 'pr-4' : 'pr-[152px]'"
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

      <!-- Non-overlapping Slow Buffering Helper Strip (sits above stageRef so ResizeObserver adjusts video cleanly) -->
      <div
        v-if="showSlowBufferHint"
        class="flex shrink-0 flex-wrap items-center justify-between gap-2 border-b border-[#E5B869]/20 bg-[#17130C] px-4 py-2 text-xs text-[#F3D396]"
      >
        <div class="flex items-center gap-2">
          <Loader2 class="h-3.5 w-3.5 shrink-0 animate-spin text-[#E5B869]" />
          <span class="tabular-nums">
            已缓冲 {{ bufferingElapsedSec }} 秒，大体积原盘直接定位断点或云盘响应可能较慢
          </span>
        </div>
        <div class="flex items-center gap-2">
          <button
            type="button"
            class="gold-btn rounded-[8px] px-2.5 py-1 text-[11px]"
            @click="restartNativeMpvFromBeginning()"
          >
            从头播放（忽略断点）
          </button>
          <button
            type="button"
            class="ghost-btn rounded-[8px] px-2.5 py-1 text-[11px]"
            @click="togglePanel('lines')"
          >
            切换线路重试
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

            <div class="mt-5 flex flex-wrap gap-2">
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
        >
          <!-- Panel Header -->
          <div class="flex items-center justify-between border-b border-white/[0.06] px-4 py-3">
            <div class="flex items-center gap-2 text-[13px] font-semibold text-[#EEF0F5]">
              <Radio v-if="activePanel === 'lines'" class="h-4 w-4 text-[#E5B869]" />
              <ListVideo v-else-if="activePanel === 'episodes'" class="h-4 w-4 text-[#E5B869]" />
              <Subtitles v-else-if="activePanel === 'subtitles'" class="h-4 w-4 text-[#E5B869]" />
              <Headphones v-else-if="activePanel === 'audio'" class="h-4 w-4 text-[#E5B869]" />
              <Gauge v-else class="h-4 w-4 text-[#E5B869]" />
              <span>
                {{
                  activePanel === 'lines'
                    ? '切换观影线路'
                    : activePanel === 'episodes'
                      ? `选集列表（${session.episodes.length}）`
                      : activePanel === 'subtitles'
                        ? `字幕设置（${subTracks.length}）`
                        : activePanel === 'audio'
                          ? `音轨切换（${audioTracks.length}）`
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

          <!-- Panel Body: Subtitles -->
          <div v-else-if="activePanel === 'subtitles'" class="flex-1 space-y-4 overflow-y-auto p-3.5">
            <!-- Local Subtitle Mount -->
            <button
              type="button"
              class="gold-btn flex w-full items-center justify-center gap-1.5 rounded-[10px] px-3 py-2 text-xs"
              @click="mountNativeMpvLocalSubtitle()"
            >
              <Upload class="h-3.5 w-3.5" />
              <span>挂载本地字幕文件（SRT / ASS / VTT）</span>
            </button>

            <!-- Subtitle Timing Offset -->
            <div class="rounded-[12px] border border-white/[0.06] bg-[#11141C] p-3 space-y-2.5">
              <div class="flex items-center justify-between text-xs">
                <span class="font-medium text-[#D6DAE4]">字幕时间微调</span>
                <span class="text-[11px] font-medium text-[#F3D396] tabular-nums">{{ subDelayLabel }}</span>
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
                影片起播后将自动读取文件内嵌字幕与外挂字幕，您也可以直接挂载本地字幕。
              </p>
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

      <!-- Bottom Cinema Control Dock (100% outside stageRef, zero HWND overlap) -->
      <footer class="shrink-0 border-t border-white/[0.06] bg-[#0B0D12] px-5 pt-1.5 pb-3.5">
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
            class="pointer-events-none absolute top-0 -translate-x-1/2 rounded-[6px] border border-[#E5B869]/35 bg-[#161A24] px-2 py-0.5 text-[10px] font-medium leading-tight text-[#F3D396] shadow-lg tabular-nums"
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
              title="播放上一集"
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
              title="播放下一集"
              @click="playNativeMpvEpisode(nextEpisode)"
            >
              <SkipForward class="h-3.5 w-3.5" />
            </button>

            <span class="ml-2 text-xs font-medium text-[#A0A7B7] tabular-nums">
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
                class="rounded-[5px] bg-white/[0.08] px-1 text-[10px] text-[#A0A7B7] tabular-nums"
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
                class="rounded-[5px] bg-white/[0.08] px-1 text-[10px] text-[#A0A7B7] tabular-nums"
              >
                {{ audioTracks.length }}
              </span>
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
              <span class="w-8 text-right text-[11px] text-[#8C93A4] tabular-nums">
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
    </div>
  </Teleport>
</template>
