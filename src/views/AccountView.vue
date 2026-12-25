<script setup lang="ts">
import { computed, onMounted, ref } from 'vue';
import {
  Check,
  Copy,
  Cpu,
  FolderOpen,
  LogOut,
  Monitor,
  Moon,
  Radio,
  RefreshCw,
  Sun,
  User,
} from 'lucide-vue-next';
import {
  activeLine,
  activeProfile,
  customPlayerPath,
  detectedPlayers,
  deviceIdentity,
  latencies,
  measureAllActiveLines,
  mpvStatus,
  platformKind,
  preferredPlayMode,
  preferredPlayerId,
  pushToast,
  refreshDetectedPlayers,
  refreshMpvStatus,
  resolvedTheme,
  setCustomPlayerPath,
  setPreferredPlayMode,
  setPreferredPlayer,
  setThemeMode,
  showLineModal,
  signOutToLogin,
  switchActiveLine,
  themeMode,
} from '@/stores/appState';
import type { PlayModePreference, ThemeMode } from '@/types/media';
import { copyTextToClipboard, pickCustomPlayerBinary } from '@/services/platform';

const testingLines = ref(false);
const scanningPlayers = ref(false);

const platformLabel = computed(() => {
  if (platformKind.value === 'windows') return 'Windows 桌面端';
  if (platformKind.value === 'android') return 'Android 移动端';
  return '浏览器预览端';
});

async function handleTestAllLines(): Promise<void> {
  testingLines.value = true;
  try {
    await measureAllActiveLines();
    pushToast('success', '全部线路测速已完成');
  } finally {
    testingLines.value = false;
  }
}

const themeOptions: Array<{
  id: ThemeMode;
  label: string;
  shortLabel: string;
  hint: string;
  icon: typeof Moon;
}> = [
  {
    id: 'dark',
    label: '深邃黑曜石（暗色）',
    shortLabel: '深邃暗色',
    hint: '经典影院暗房质感，夜晚观影沉浸护眼',
    icon: Moon,
  },
  {
    id: 'light',
    label: '浅暖石白（浅色）',
    shortLabel: '浅暖石白',
    hint: '温润暖白画布搭配香槟金点缀，白天浏览清爽通透',
    icon: Sun,
  },
  {
    id: 'system',
    label: '跟随系统',
    shortLabel: '跟随系统',
    hint: '自动同步当前设备系统的浅色或暗色外观设置',
    icon: Monitor,
  },
];

const activeThemeOption = computed(
  () => themeOptions.find((opt) => opt.id === themeMode.value) || themeOptions[0]
);

const playModeOptions: Array<{ id: PlayModePreference; label: string; hint: string }> = [
  {
    id: 'auto',
    label: '智能匹配引擎（推荐）',
    hint: '4K HDR / 杜比视界 / MKV / 全景声 / 特效字幕自动启用内置全格式显卡硬解引擎，其余走主窗口直播',
  },
  {
    id: 'mpv',
    label: '内置全格式显卡硬解引擎',
    hint: '所有影片统一使用内置高画质引擎直出 4K 杜比视界、HDR10 与多声道环绕声，无需安装任何第三方播放器',
  },
  {
    id: 'direct',
    label: '主窗口原画直连',
    hint: '优先在主窗口内直接播放浏览器原生支持的影片格式',
  },
  {
    id: 'compat',
    label: '主窗口兼容流畅模式',
    hint: '弱网或特殊编码环境下优先通过服务端兼容转码保障流畅起播',
  },
];

const mpvEngineReadyText = computed(() => {
  if (platformKind.value !== 'windows') {
    return '当前设备使用内置主窗口播放与本机外调播放';
  }
  if (!mpvStatus.value.available) {
    return '未检测到内置全格式硬解引擎，将自动使用主窗口播放';
  }
  return '已内置就绪 · 无需外装软件，直接硬解 4K HDR10 / 杜比视界 / 10bit H.265 / MKV / 杜比全景声 / ASS / PGS';
});

async function handleRescanPlayers(): Promise<void> {
  scanningPlayers.value = true;
  try {
    await Promise.all([refreshDetectedPlayers(), refreshMpvStatus()]);
    pushToast('success', '已完成内置引擎与本机播放器检测');
  } finally {
    scanningPlayers.value = false;
  }
}

async function handlePickCustomExe(): Promise<void> {
  const chosen = await pickCustomPlayerBinary();
  if (chosen) {
    setCustomPlayerPath(chosen);
    pushToast('success', '已设置自定义本机播放器');
  }
}

async function handleCopyDeviceId(): Promise<void> {
  if (!deviceIdentity.value?.deviceId) return;
  const ok = await copyTextToClipboard(deviceIdentity.value.deviceId);
  if (ok) pushToast('success', '设备编号已复制');
}

onMounted(() => {
  if (activeProfile.value?.lines.length) {
    measureAllActiveLines();
  }
});
</script>

<template>
  <div class="safe-pb-page mx-auto max-w-[1080px] space-y-6 px-4 pb-12 pt-2 sm:px-7">
    <div>
      <h1 class="text-2xl font-semibold tracking-tight text-[#EEF0F5]">我的账号与观影设置</h1>
      <p class="mt-1 text-xs text-[#7E8597]">管理当前影库线路、外观主题、本机播放器与设备标识</p>
    </div>

    <!-- Viewer Account Glass Card -->
    <section
      class="glass-panel flex flex-col justify-between gap-4 rounded-[24px] p-5 sm:flex-row sm:items-center sm:rounded-[26px] sm:p-6"
    >
      <div class="flex items-center gap-4">
        <div
          class="flex h-12 w-12 shrink-0 items-center justify-center rounded-[16px] border border-[#E5B869]/30 bg-[#E5B869]/14 text-[#E5B869]"
        >
          <User class="h-5 w-5" :stroke-width="1.75" />
        </div>
        <div class="min-w-0">
          <p class="truncate text-[17px] font-semibold text-[#EEF0F5]">
            {{ activeProfile?.username || '观众' }}
          </p>
          <p class="mt-0.5 truncate text-xs text-[#8C93A4]">
            {{ activeProfile?.name || '我的影库' }} · 当前线路：{{ activeLine?.name || '默认' }}
          </p>
        </div>
      </div>

      <div class="flex flex-wrap gap-2">
        <button
          type="button"
          class="glass-pill flex h-9 items-center gap-1.5 rounded-full px-4 text-xs font-medium"
          @click="showLineModal = true"
        >
          <Radio class="h-3.5 w-3.5 text-[#E5B869]" />
          <span>管理线路</span>
        </button>
        <button
          type="button"
          class="glass-pill-danger flex h-9 items-center gap-1.5 rounded-full px-4 text-xs font-medium"
          @click="signOutToLogin"
        >
          <LogOut class="h-3.5 w-3.5" />
          <span>切换影库 / 退出</span>
        </button>
      </div>
    </section>

    <!-- Appearance Theme Segmented Glass Pill -->
    <section class="glass-panel space-y-4 rounded-[24px] p-5 sm:rounded-[26px] sm:p-6">
      <div class="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h2 class="text-[15px] font-semibold text-[#EEF0F5]">外观主题</h2>
          <p class="mt-0.5 text-xs text-[#8C93A4]">
            切换立即生效，影片全屏播放画面始终保持暗房影院观感
          </p>
        </div>
        <span class="glass-tag rounded-full px-3 py-1 text-[11px] font-medium text-[#A0A7B7]">
          当前显示：{{ resolvedTheme === 'light' ? '浅暖石白' : '深邃黑曜石' }}
        </span>
      </div>

      <!-- Segmented Glass Pill Selector -->
      <div
        role="radiogroup"
        aria-label="外观主题选择"
        class="glass-segmented-track grid grid-cols-3 gap-1.5 rounded-full p-1.5"
      >
        <button
          v-for="opt in themeOptions"
          :key="opt.id"
          type="button"
          role="radio"
          :aria-checked="themeMode === opt.id"
          class="flex items-center justify-center gap-1.5 rounded-full px-3 py-2.5 text-xs font-medium transition-all duration-150 sm:gap-2 sm:px-4"
          :class="themeMode === opt.id ? 'glass-segment-active font-semibold' : 'glass-segment-idle'"
          @click="setThemeMode(opt.id)"
        >
          <component
            :is="opt.icon"
            class="seg-icon h-3.5 w-3.5 shrink-0"
          />
          <span class="truncate sm:hidden">{{ opt.shortLabel }}</span>
          <span class="hidden truncate sm:inline">{{ opt.label }}</span>
        </button>
      </div>

      <!-- Active Theme Detail + Real Palette Swatch Strip -->
      <div class="glass-well flex flex-col justify-between gap-3 rounded-[18px] px-4 py-3.5 sm:flex-row sm:items-center">
        <div class="min-w-0">
          <p class="text-xs font-semibold text-[#EEF0F5]">{{ activeThemeOption.label }}</p>
          <p class="mt-0.5 text-[11.5px] leading-relaxed text-[#8C93A4]">
            {{ activeThemeOption.hint }}
          </p>
        </div>

        <div data-cinema-dark="true" class="flex shrink-0 items-center gap-2">
          <button
            v-for="opt in themeOptions"
            :key="opt.id"
            type="button"
            :title="opt.label"
            class="flex items-center gap-1 rounded-full border px-2 py-1 transition-all duration-150"
            :class="
              themeMode === opt.id
                ? 'border-[#E5B869]/65 bg-black/35'
                : 'border-white/10 bg-black/20 opacity-65 hover:opacity-100'
            "
            @click="setThemeMode(opt.id)"
          >
            <template v-if="opt.id === 'dark'">
              <span class="h-3 w-5 rounded-full border border-white/20 bg-[#0A0C10]" />
              <span class="h-3 w-3 rounded-full bg-[#E5B869]" />
            </template>
            <template v-else-if="opt.id === 'light'">
              <span class="h-3 w-5 rounded-full border border-black/15 bg-[#F7F5F0]" />
              <span class="h-3 w-3 rounded-full bg-[#C8933A]" />
            </template>
            <template v-else>
              <span
                class="h-3 w-5 rounded-full border border-white/20"
                style="background: linear-gradient(135deg, #0A0C10 50%, #F7F5F0 50%)"
              />
              <span class="h-3 w-3 rounded-full bg-[#E5B869]" />
            </template>
          </button>
        </div>
      </div>
    </section>

    <!-- Active Lines & Latency Glass Cards -->
    <section class="glass-panel space-y-4 rounded-[24px] p-5 sm:rounded-[26px] sm:p-6">
      <div class="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 class="text-[15px] font-semibold text-[#EEF0F5]">观影线路与测速</h2>
          <p class="mt-0.5 text-xs text-[#8C93A4]">点击任意线路立即切换，播放中也能随时换线</p>
        </div>
        <div class="flex items-center gap-2">
          <button
            type="button"
            class="glass-pill flex h-9 items-center gap-1.5 rounded-full px-3.5 text-xs font-medium"
            :disabled="testingLines"
            @click="handleTestAllLines"
          >
            <RefreshCw class="h-3.5 w-3.5" :class="{ 'animate-spin text-[#E5B869]': testingLines }" />
            <span>{{ testingLines ? '测速中' : '全部测速' }}</span>
          </button>
          <button
            type="button"
            class="gold-btn h-9 rounded-full px-4 text-xs font-semibold"
            @click="showLineModal = true"
          >
            新增 / 管理
          </button>
        </div>
      </div>

      <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <button
          v-for="line in activeProfile?.lines || []"
          :key="line.id"
          type="button"
          class="flex items-center justify-between gap-3 rounded-[18px] px-4 py-3.5 text-left transition-all duration-150"
          :class="activeLine?.id === line.id ? 'glass-card-active' : 'glass-well glass-well-interactive'"
          @click="switchActiveLine(line.id)"
        >
          <div class="min-w-0">
            <div class="flex items-center gap-2">
              <span class="truncate text-sm font-medium text-[#EEF0F5]">{{ line.name }}</span>
              <span
                v-if="activeLine?.id === line.id"
                class="rounded-full bg-[#E5B869]/16 px-2 py-0.5 text-[11px] font-medium text-[#E5B869]"
              >
                使用中
              </span>
            </div>
            <p class="mt-1 truncate text-xs text-[#7E8597]">{{ line.url }}</p>
          </div>

          <span
            v-if="latencies[line.id]"
            class="shrink-0 rounded-full px-2.5 py-0.5 text-xs font-medium tabular-nums"
            :class="
              latencies[line.id].ok
                ? (latencies[line.id].ms || 0) < 150
                  ? 'bg-[#4CC38A]/12 text-[#4CC38A]'
                  : 'bg-[#E5B869]/15 text-[#F3D396]'
                : 'bg-[#E5484D]/12 text-[#F28488]'
            "
          >
            {{ latencies[line.id].ok ? `${latencies[line.id].ms} ms` : '暂不可达' }}
          </span>
        </button>
      </div>
    </section>

    <!-- Player Preferences & Engine Selector -->
    <section class="glass-panel space-y-5 rounded-[24px] p-5 sm:rounded-[26px] sm:p-6">
      <div class="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 class="text-[15px] font-semibold text-[#EEF0F5]">播放器偏好</h2>
          <p class="mt-0.5 text-xs text-[#8C93A4]">
            默认使用内置影院播放，也可一键拉起本机安装的视频播放器
          </p>
        </div>

        <div class="flex flex-wrap items-center gap-2">
          <button
            type="button"
            class="glass-pill flex h-9 items-center gap-1.5 rounded-full px-3.5 text-xs font-medium"
            :disabled="scanningPlayers"
            @click="handleRescanPlayers"
          >
            <RefreshCw class="h-3.5 w-3.5" :class="{ 'animate-spin': scanningPlayers }" />
            <span>重新检测</span>
          </button>
          <button
            v-if="platformKind === 'windows'"
            type="button"
            class="glass-pill flex h-9 items-center gap-1.5 rounded-full px-3.5 text-xs font-medium"
            @click="handlePickCustomExe"
          >
            <FolderOpen class="h-3.5 w-3.5 text-[#E5B869]" />
            <span>手动指定程序</span>
          </button>
        </div>
      </div>

      <!-- Built-in Native Engine Status Banner -->
      <div
        v-if="platformKind === 'windows'"
        class="flex flex-wrap items-center justify-between gap-3 rounded-[18px] px-4 py-3.5"
        :class="mpvStatus.available ? 'glass-card-active' : 'glass-well'"
      >
        <div class="flex items-start gap-3">
          <div
            class="mt-0.5 flex h-9 w-9 shrink-0 items-center justify-center rounded-[12px]"
            :class="mpvStatus.available ? 'bg-[#E5B869]/16 text-[#E5B869]' : 'bg-white/[0.06] text-[#8C93A4]'"
          >
            <Cpu class="h-4 w-4" />
          </div>
          <div>
            <p class="text-xs font-semibold text-[#EEF0F5]">内置全格式显卡硬解引擎</p>
            <p class="mt-0.5 text-xs leading-relaxed text-[#A0A7B7]">{{ mpvEngineReadyText }}</p>
          </div>
        </div>
        <span
          class="shrink-0 rounded-full px-3 py-1 text-[11px] font-medium"
          :class="
            mpvStatus.available
              ? 'bg-[#4CC38A]/14 text-[#4CC38A]'
              : 'bg-white/[0.06] text-[#8C93A4]'
          "
        >
          {{ mpvStatus.available ? '开箱即用' : '未就绪' }}
        </span>
      </div>

      <!-- Built-in play mode -->
      <div class="space-y-2.5">
        <p class="text-xs font-medium text-[#8C93A4]">默认播放引擎与策略</p>
        <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
          <button
            v-for="mode in playModeOptions"
            :key="mode.id"
            type="button"
            class="flex flex-col justify-between rounded-[18px] p-4 text-left transition-all duration-150"
            :class="preferredPlayMode === mode.id ? 'glass-card-active' : 'glass-well glass-well-interactive'"
            @click="setPreferredPlayMode(mode.id)"
          >
            <div class="flex items-center justify-between gap-2">
              <span
                class="text-xs font-semibold"
                :class="preferredPlayMode === mode.id ? 'text-[#F3D396]' : 'text-[#EEF0F5]'"
              >
                {{ mode.label }}
              </span>
              <span
                v-if="preferredPlayMode === mode.id"
                class="flex h-5 w-5 shrink-0 items-center justify-center rounded-full bg-[#E5B869]/20 text-[#E5B869]"
              >
                <Check class="h-3 w-3" />
              </span>
            </div>
            <p class="mt-1.5 text-[11.5px] leading-relaxed text-[#8C93A4]">{{ mode.hint }}</p>
          </button>
        </div>
      </div>

      <!-- External Players -->
      <div class="space-y-2.5">
        <p class="text-xs font-medium text-[#8C93A4]">一键外调首选播放器</p>

        <div v-if="detectedPlayers.length > 0" class="grid grid-cols-1 gap-3 sm:grid-cols-3">
          <button
            v-for="p in detectedPlayers"
            :key="p.id"
            type="button"
            class="flex flex-col justify-between rounded-[18px] p-4 text-left transition-all duration-150"
            :class="preferredPlayerId === p.id ? 'glass-card-active' : 'glass-well glass-well-interactive'"
            @click="setPreferredPlayer(p.id)"
          >
            <div>
              <div class="flex items-center justify-between gap-2">
                <span class="text-sm font-medium text-[#EEF0F5]">{{ p.name }}</span>
                <span
                  class="rounded-full px-2 py-0.5 text-[11px] font-medium"
                  :class="
                    p.installed
                      ? 'bg-[#4CC38A]/12 text-[#4CC38A]'
                      : 'bg-white/[0.06] text-[#7E8597]'
                  "
                >
                  {{ p.installed ? '已检测到' : '未检测到' }}
                </span>
              </div>
              <p class="mt-1.5 text-xs leading-relaxed text-[#8C93A4]">{{ p.description }}</p>
            </div>

            <div class="mt-3 flex items-center justify-between gap-2 text-[11px]">
              <span class="truncate text-[#6F7687]">
                {{ p.executablePath || p.packageName || '系统自动调起' }}
              </span>
              <span
                v-if="preferredPlayerId === p.id"
                class="flex h-5 w-5 shrink-0 items-center justify-center rounded-full bg-[#E5B869]/20 text-[#E5B869]"
              >
                <Check class="h-3 w-3" />
              </span>
            </div>
          </button>
        </div>

        <div
          v-if="customPlayerPath"
          class="glass-card-active flex items-center justify-between gap-3 rounded-[16px] px-4 py-3 text-xs"
        >
          <div class="min-w-0">
            <p class="font-medium text-[#F3D396]">已指定自定义播放器</p>
            <p class="mt-0.5 truncate text-[#A0A7B7]">{{ customPlayerPath }}</p>
          </div>
          <button
            type="button"
            class="glass-pill rounded-full px-3.5 py-1.5 text-xs font-medium"
            @click="setPreferredPlayer('custom')"
          >
            {{ preferredPlayerId === 'custom' ? '使用中' : '设为默认' }}
          </button>
        </div>
      </div>
    </section>

    <!-- Device Identity -->
    <section class="glass-panel space-y-3.5 rounded-[24px] p-5 sm:rounded-[26px] sm:p-6">
      <div>
        <h2 class="text-[15px] font-semibold text-[#EEF0F5]">本机设备标识</h2>
        <p class="mt-0.5 text-xs text-[#8C93A4]">
          用于服务端识别当前设备并持久同步您的观看记录
        </p>
      </div>

      <div class="grid grid-cols-1 gap-3 sm:grid-cols-3">
        <div class="glass-well rounded-[18px] p-4">
          <p class="text-[11px] text-[#7E8597]">运行端与设备名</p>
          <p class="mt-1 truncate text-sm font-medium text-[#EEF0F5]">
            {{ platformLabel }} · {{ deviceIdentity?.deviceName || '本机' }}
          </p>
        </div>

        <div class="glass-well rounded-[18px] p-4">
          <p class="text-[11px] text-[#7E8597]">设备安全指纹</p>
          <p class="mt-1 font-mono text-sm text-[#E5B869] tabular-nums">
            {{ deviceIdentity?.fingerprint || '生成中' }}
          </p>
        </div>

        <div class="glass-well flex items-center justify-between gap-2 rounded-[18px] p-4">
          <div class="min-w-0">
            <p class="text-[11px] text-[#7E8597]">持久化设备编号</p>
            <p class="mt-1 truncate font-mono text-xs text-[#C8CDD8]">
              {{ deviceIdentity?.deviceId || '生成中' }}
            </p>
          </div>
          <button
            type="button"
            class="glass-pill flex h-9 w-9 shrink-0 items-center justify-center rounded-full"
            title="复制设备编号"
            aria-label="复制设备编号"
            @click="handleCopyDeviceId"
          >
            <Copy class="h-3.5 w-3.5" />
          </button>
        </div>
      </div>
    </section>
  </div>
</template>

<style scoped>
.glass-panel {
  background: rgba(18, 22, 32, 0.54);
  backdrop-filter: blur(20px) saturate(145%);
  -webkit-backdrop-filter: blur(20px) saturate(145%);
  border: 1px solid rgba(255, 255, 255, 0.1);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.14),
    0 18px 44px -24px rgba(0, 0, 0, 0.68);
}

:global(html.light) .glass-panel {
  background: rgba(255, 254, 251, 0.64);
  backdrop-filter: blur(20px) saturate(165%);
  -webkit-backdrop-filter: blur(20px) saturate(165%);
  border-color: rgba(255, 255, 255, 0.8);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.94),
    0 16px 38px -20px rgba(28, 25, 23, 0.15),
    0 1px 3px rgba(28, 25, 23, 0.05);
}

.glass-well {
  background: rgba(255, 255, 255, 0.045);
  border: 1px solid rgba(255, 255, 255, 0.09);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.08);
}

.glass-well-interactive:hover {
  background: rgba(255, 255, 255, 0.085);
  border-color: rgba(255, 255, 255, 0.18);
}

:global(html.light) .glass-well {
  background: rgba(255, 255, 255, 0.56);
  border-color: rgba(28, 25, 23, 0.08);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.9),
    0 4px 14px -8px rgba(28, 25, 23, 0.08);
}

:global(html.light) .glass-well-interactive:hover {
  background: rgba(255, 255, 255, 0.84);
  border-color: rgba(28, 25, 23, 0.16);
}

.glass-card-active {
  background: rgba(229, 184, 105, 0.11);
  border: 1px solid rgba(229, 184, 105, 0.48);
  box-shadow:
    inset 0 1px 0 rgba(255, 240, 200, 0.24),
    0 10px 26px -16px rgba(229, 184, 105, 0.35);
}

:global(html.light) .glass-card-active {
  background: rgba(255, 250, 238, 0.88);
  border-color: rgba(184, 132, 50, 0.52);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.96),
    0 8px 22px -12px rgba(184, 132, 50, 0.24);
}

.glass-segmented-track {
  background: rgba(255, 255, 255, 0.055);
  border: 1px solid rgba(255, 255, 255, 0.1);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.08);
}

:global(html.light) .glass-segmented-track {
  background: rgba(28, 25, 23, 0.055);
  border-color: rgba(28, 25, 23, 0.08);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.72);
}

.glass-segment-idle {
  color: #9aa1b2;
}

.glass-segment-idle:hover {
  background: rgba(255, 255, 255, 0.07);
  color: #eef0f5;
}

:global(html.light) .glass-segment-idle {
  color: #57534e;
}

:global(html.light) .glass-segment-idle:hover {
  background: rgba(255, 255, 255, 0.65);
  color: #1c1917;
}

.glass-segment-active {
  background: #e5b869;
  color: #0a0c10;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.44),
    0 8px 20px -10px rgba(229, 184, 105, 0.55);
}

:global(html.light) .glass-segment-active {
  background: #1c1917;
  color: #faf8f4;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.16),
    0 8px 18px -10px rgba(28, 25, 23, 0.45);
}

:global(html.light) .glass-segment-active .seg-icon {
  color: #e5b869;
}

.glass-tag {
  background: rgba(255, 255, 255, 0.07);
  border: 1px solid rgba(255, 255, 255, 0.1);
}

:global(html.light) .glass-tag {
  background: rgba(255, 255, 255, 0.68);
  border-color: rgba(28, 25, 23, 0.09);
}

.glass-pill {
  background: rgba(255, 255, 255, 0.07);
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
  border: 1px solid rgba(255, 255, 255, 0.12);
  color: #d6dae4;
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.13);
  transition:
    background-color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    border-color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    transform 120ms cubic-bezier(0.22, 1, 0.36, 1);
}

.glass-pill:hover:not(:disabled) {
  background: rgba(255, 255, 255, 0.13);
  border-color: rgba(255, 255, 255, 0.22);
  color: #eef0f5;
}

.glass-pill:active:not(:disabled) {
  transform: scale(0.97);
}

.glass-pill:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

:global(html.light) .glass-pill {
  background: rgba(255, 255, 255, 0.72);
  border-color: rgba(28, 25, 23, 0.1);
  color: #292524;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.94),
    0 3px 10px -4px rgba(28, 25, 23, 0.08);
}

:global(html.light) .glass-pill:hover:not(:disabled) {
  background: rgba(255, 255, 255, 0.94);
  border-color: rgba(28, 25, 23, 0.18);
  color: #1c1917;
}

.glass-pill-danger {
  background: rgba(229, 72, 77, 0.12);
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
  border: 1px solid rgba(242, 132, 136, 0.32);
  color: #f4979a;
  box-shadow: inset 0 1px 0 rgba(255, 220, 220, 0.12);
  transition:
    background-color 150ms ease,
    border-color 150ms ease,
    transform 120ms ease;
}

.glass-pill-danger:hover {
  background: rgba(229, 72, 77, 0.2);
  border-color: rgba(242, 132, 136, 0.5);
}

:global(html.light) .glass-pill-danger {
  background: rgba(254, 242, 242, 0.8);
  border-color: rgba(220, 38, 38, 0.28);
  color: #b91c1c;
}

:global(html.light) .glass-pill-danger:hover {
  background: rgba(254, 226, 226, 0.95);
  border-color: rgba(220, 38, 38, 0.42);
}
</style>
