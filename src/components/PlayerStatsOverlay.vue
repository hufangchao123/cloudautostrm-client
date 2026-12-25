<script setup lang="ts">
import { computed } from 'vue';
import { Activity, Cpu, Gauge, Headphones, Monitor, Radio, Subtitles, Timer } from 'lucide-vue-next';

export interface PlayerStatsInfo {
  engineLabel: string;
  lineName: string;
  latencyMs: number | null;
  latencyOk?: boolean;
  videoSpec: string;
  audioSpec: string;
  bitrateText: string;
  progressText: string;
  tracksText: string;
  bufferStatus: string;
  bufferHealthy?: boolean;
  extraNote?: string;
}

const props = withDefaults(
  defineProps<{
    visible?: boolean;
    variant?: 'hud' | 'docked';
    stats: PlayerStatsInfo;
  }>(),
  {
    visible: true,
    variant: 'hud',
  }
);

const lineDisplay = computed<string>(() => {
  const name = props.stats.lineName || '当前线路';
  if (typeof props.stats.latencyMs === 'number' && Number.isFinite(props.stats.latencyMs)) {
    return `${name} · ${Math.round(props.stats.latencyMs)} ms`;
  }
  if (props.stats.latencyOk === false) {
    return `${name} · 连接较慢`;
  }
  return name;
});

const latencyBadgeClass = computed<string>(() => {
  if (props.stats.latencyOk === false) return 'text-[#F28488]';
  if (typeof props.stats.latencyMs === 'number') {
    return props.stats.latencyMs < 150 ? 'text-[#4CC38A]' : 'text-[#F3D396]';
  }
  return 'text-[#D6DAE4]';
});

const bufferToneClass = computed<string>(() => {
  if (props.stats.bufferHealthy === false) return 'text-[#F3D396]';
  return 'text-[#4CC38A]';
});
</script>

<template>
  <!-- Floating corner translucent HUD (Web / Mobile cinema player) -->
  <transition
    v-if="variant === 'hud'"
    enter-active-class="transition duration-150 ease-out"
    enter-from-class="opacity-0 -translate-y-1.5 scale-95"
    enter-to-class="opacity-100 translate-y-0 scale-100"
    leave-active-class="transition duration-150 ease-in"
    leave-from-class="opacity-100 translate-y-0 scale-100"
    leave-to-class="opacity-0 -translate-y-1.5 scale-95"
  >
    <div
      v-if="visible"
      data-cinema-dark="true"
      class="pointer-events-none absolute left-4 top-[74px] z-[25] w-[300px] max-w-[calc(100vw-2rem)] rounded-2xl border border-white/[0.1] bg-[#0D0F14]/82 p-3.5 text-[#EEF0F5] shadow-2xl backdrop-blur-xl sm:left-6 sm:w-[328px]"
    >
      <div class="mb-2.5 flex items-center justify-between border-b border-white/[0.08] pb-2">
        <div class="flex items-center gap-1.5 text-xs font-semibold text-[#F3D396]">
          <Activity class="h-3.5 w-3.5 text-[#E5B869]" />
          <span>实时播放参数</span>
        </div>
        <span class="rounded-md bg-white/[0.08] px-1.5 py-0.5 text-[10px] text-[#9AA1B2]">
          按 I 键隐藏
        </span>
      </div>

      <dl class="space-y-1.5 text-[11px] leading-relaxed">
        <div class="flex items-start justify-between gap-3">
          <dt class="flex shrink-0 items-center gap-1.5 text-[#8C93A4]">
            <Cpu class="h-3 w-3 text-[#E5B869]/80" />
            <span>播放内核</span>
          </dt>
          <dd class="min-w-0 text-right font-medium text-[#EEF0F5]">
            {{ stats.engineLabel }}
          </dd>
        </div>

        <div class="flex items-start justify-between gap-3">
          <dt class="flex shrink-0 items-center gap-1.5 text-[#8C93A4]">
            <Radio class="h-3 w-3 text-[#E5B869]/80" />
            <span>当前线路</span>
          </dt>
          <dd class="min-w-0 text-right font-medium tabular-nums" :class="latencyBadgeClass">
            {{ lineDisplay }}
          </dd>
        </div>

        <div class="flex items-start justify-between gap-3">
          <dt class="flex shrink-0 items-center gap-1.5 text-[#8C93A4]">
            <Monitor class="h-3 w-3 text-[#E5B869]/80" />
            <span>视频规格</span>
          </dt>
          <dd class="min-w-0 text-right font-medium text-[#EEF0F5]">
            {{ stats.videoSpec }}
          </dd>
        </div>

        <div class="flex items-start justify-between gap-3">
          <dt class="flex shrink-0 items-center gap-1.5 text-[#8C93A4]">
            <Headphones class="h-3 w-3 text-[#E5B869]/80" />
            <span>音频规格</span>
          </dt>
          <dd class="min-w-0 text-right font-medium text-[#D6DAE4]">
            {{ stats.audioSpec }}
          </dd>
        </div>

        <div class="flex items-start justify-between gap-3">
          <dt class="flex shrink-0 items-center gap-1.5 text-[#8C93A4]">
            <Gauge class="h-3 w-3 text-[#E5B869]/80" />
            <span>视频码率</span>
          </dt>
          <dd class="min-w-0 text-right font-medium tabular-nums text-[#D6DAE4]">
            {{ stats.bitrateText }}
          </dd>
        </div>

        <div class="flex items-start justify-between gap-3">
          <dt class="flex shrink-0 items-center gap-1.5 text-[#8C93A4]">
            <Timer class="h-3 w-3 text-[#E5B869]/80" />
            <span>当前进度</span>
          </dt>
          <dd class="min-w-0 text-right font-medium tabular-nums text-[#D6DAE4]">
            {{ stats.progressText }}
          </dd>
        </div>

        <div class="flex items-start justify-between gap-3">
          <dt class="flex shrink-0 items-center gap-1.5 text-[#8C93A4]">
            <Subtitles class="h-3 w-3 text-[#E5B869]/80" />
            <span>音轨字幕</span>
          </dt>
          <dd class="min-w-0 text-right font-medium tabular-nums text-[#D6DAE4]">
            {{ stats.tracksText }}
          </dd>
        </div>

        <div class="flex items-start justify-between gap-3">
          <dt class="flex shrink-0 items-center gap-1.5 text-[#8C93A4]">
            <Activity class="h-3 w-3 text-[#E5B869]/80" />
            <span>缓冲状态</span>
          </dt>
          <dd class="min-w-0 text-right font-medium tabular-nums" :class="bufferToneClass">
            {{ stats.bufferStatus }}
          </dd>
        </div>
      </dl>

      <p
        v-if="stats.extraNote"
        class="mt-2.5 border-t border-white/[0.06] pt-2 text-[10px] leading-relaxed text-[#8C93A4]"
      >
        {{ stats.extraNote }}
      </p>
    </div>
  </transition>

  <!-- Docked panel card (Native mpv right side panel, zero Win32 HWND overlap) -->
  <div v-else-if="visible" data-cinema-dark="true" class="space-y-2.5 text-[#EEF0F5]">
    <div class="rounded-[12px] border border-white/[0.07] bg-[#11141C] p-3">
      <div class="mb-2 flex items-center justify-between">
        <span class="text-[11px] font-medium text-[#8C93A4]">播放内核</span>
        <span class="rounded-[6px] bg-[#E5B869]/15 px-2 py-0.5 text-[11px] font-medium text-[#F3D396]">
          {{ stats.engineLabel }}
        </span>
      </div>
      <div class="flex items-center justify-between gap-2 text-xs">
        <span class="text-[#8C93A4]">当前线路与延迟</span>
        <span class="truncate font-medium tabular-nums" :class="latencyBadgeClass">
          {{ lineDisplay }}
        </span>
      </div>
    </div>

    <div class="space-y-2 rounded-[12px] border border-white/[0.07] bg-[#11141C] p-3 text-xs">
      <div class="flex items-start justify-between gap-3">
        <span class="shrink-0 text-[#8C93A4]">视频规格</span>
        <span class="text-right font-medium text-[#EEF0F5]">{{ stats.videoSpec }}</span>
      </div>
      <div class="flex items-start justify-between gap-3">
        <span class="shrink-0 text-[#8C93A4]">音频规格</span>
        <span class="text-right font-medium text-[#D6DAE4]">{{ stats.audioSpec }}</span>
      </div>
      <div class="flex items-start justify-between gap-3">
        <span class="shrink-0 text-[#8C93A4]">码率估算</span>
        <span class="text-right font-medium tabular-nums text-[#D6DAE4]">{{ stats.bitrateText }}</span>
      </div>
    </div>

    <div class="space-y-2 rounded-[12px] border border-white/[0.07] bg-[#11141C] p-3 text-xs">
      <div class="flex items-start justify-between gap-3">
        <span class="shrink-0 text-[#8C93A4]">当前进度</span>
        <span class="text-right font-medium tabular-nums text-[#D6DAE4]">{{ stats.progressText }}</span>
      </div>
      <div class="flex items-start justify-between gap-3">
        <span class="shrink-0 text-[#8C93A4]">轨道数量</span>
        <span class="text-right font-medium tabular-nums text-[#D6DAE4]">{{ stats.tracksText }}</span>
      </div>
      <div class="flex items-start justify-between gap-3">
        <span class="shrink-0 text-[#8C93A4]">缓冲状态</span>
        <span class="text-right font-medium tabular-nums" :class="bufferToneClass">
          {{ stats.bufferStatus }}
        </span>
      </div>
    </div>

    <p
      v-if="stats.extraNote"
      class="rounded-[10px] border border-white/[0.06] bg-white/[0.03] px-3 py-2 text-[11px] leading-relaxed text-[#8C93A4]"
    >
      {{ stats.extraNote }}
    </p>
  </div>
</template>
