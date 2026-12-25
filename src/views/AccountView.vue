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
  hint: string;
  icon: typeof Moon;
}> = [
  {
    id: 'dark',
    label: '深邃黑曜石（暗色）',
    hint: '经典影院暗房质感，夜晚观影沉浸护眼',
    icon: Moon,
  },
  {
    id: 'light',
    label: '浅暖石白（浅色）',
    hint: '温润暖白画布搭配香槟金点缀，白天浏览清爽通透',
    icon: Sun,
  },
  {
    id: 'system',
    label: '跟随系统',
    hint: '自动同步当前设备系统的浅色或暗色外观设置',
    icon: Monitor,
  },
];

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
  <div class="mx-auto max-w-[1080px] space-y-6 px-5 pb-10 pt-2 sm:px-7">
    <div>
      <h1 class="text-2xl font-semibold text-[#EEF0F5]">我的账号与观影设置</h1>
      <p class="mt-1 text-xs text-[#7E8597]">管理当前影库线路、外观主题、本机播放器与设备标识</p>
    </div>

    <!-- Viewer Account Card -->
    <section
      class="cinema-surface flex flex-col justify-between gap-4 rounded-[14px] p-5 sm:flex-row sm:items-center sm:p-6"
    >
      <div class="flex items-center gap-4">
        <div
          class="flex h-12 w-12 shrink-0 items-center justify-center rounded-[12px] border border-white/[0.08] bg-[#171B24] text-[#E5B869]"
        >
          <User class="h-5 w-5" :stroke-width="1.75" />
        </div>
        <div>
          <p class="text-[16px] font-semibold text-[#EEF0F5]">
            {{ activeProfile?.username || '观众' }}
          </p>
          <p class="mt-0.5 text-xs text-[#8C93A4]">
            {{ activeProfile?.name || '我的影库' }} · 当前线路：{{ activeLine?.name || '默认' }}
          </p>
        </div>
      </div>

      <div class="flex flex-wrap gap-2">
        <button
          type="button"
          class="ghost-btn flex items-center gap-1.5 rounded-[9px] px-3.5 py-2 text-xs"
          @click="showLineModal = true"
        >
          <Radio class="h-3.5 w-3.5 text-[#E5B869]" />
          <span>管理线路</span>
        </button>
        <button
          type="button"
          class="ghost-btn flex items-center gap-1.5 rounded-[9px] px-3.5 py-2 text-xs text-[#F28488]"
          @click="signOutToLogin"
        >
          <LogOut class="h-3.5 w-3.5" />
          <span>切换影库 / 退出</span>
        </button>
      </div>
    </section>

    <!-- Appearance Theme Selector -->
    <section class="cinema-surface space-y-4 rounded-[14px] p-5 sm:p-6">
      <div class="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h2 class="text-[15px] font-semibold text-[#EEF0F5]">外观主题</h2>
          <p class="mt-0.5 text-xs text-[#8C93A4]">
            切换立即生效，影片全屏播放画面始终保持暗房影院观感
          </p>
        </div>
        <span class="rounded-[6px] bg-white/[0.06] px-2.5 py-1 text-[11px] font-medium text-[#A0A7B7]">
          当前显示：{{ resolvedTheme === 'light' ? '浅暖石白' : '深邃黑曜石' }}
        </span>
      </div>

      <div class="grid grid-cols-1 gap-3 sm:grid-cols-3">
        <button
          v-for="opt in themeOptions"
          :key="opt.id"
          type="button"
          class="flex flex-col justify-between rounded-[12px] border p-4 text-left transition-colors"
          :class="
            themeMode === opt.id
              ? 'border-[#E5B869]/45 bg-[#171B24]'
              : 'border-white/[0.06] bg-[#0F1218] hover:border-white/[0.14]'
          "
          @click="setThemeMode(opt.id)"
        >
          <div>
            <div class="flex items-center justify-between gap-2">
              <div class="flex items-center gap-2">
                <component
                  :is="opt.icon"
                  class="h-4 w-4 shrink-0"
                  :class="themeMode === opt.id ? 'text-[#E5B869]' : 'text-[#8C93A4]'"
                />
                <span
                  class="text-[13px] font-semibold"
                  :class="themeMode === opt.id ? 'text-[#F3D396]' : 'text-[#EEF0F5]'"
                >
                  {{ opt.label }}
                </span>
              </div>
              <Check v-if="themeMode === opt.id" class="h-4 w-4 shrink-0 text-[#E5B869]" />
            </div>
            <p class="mt-2 text-[11.5px] leading-relaxed text-[#8C93A4]">{{ opt.hint }}</p>
          </div>

          <!-- Visual palette swatch preview (always renders real palette colors) -->
          <div data-cinema-dark="true" class="mt-3.5 flex items-center gap-1.5">
            <template v-if="opt.id === 'dark'">
              <span class="h-3.5 w-8 rounded-[4px] border border-white/15 bg-[#0A0C10]" />
              <span class="h-3.5 w-6 rounded-[4px] border border-white/15 bg-[#12151C]" />
              <span class="h-3.5 w-3.5 rounded-full bg-[#E5B869]" />
            </template>
            <template v-else-if="opt.id === 'light'">
              <span class="h-3.5 w-8 rounded-[4px] border border-black/15 bg-[#F7F5F0]" />
              <span class="h-3.5 w-6 rounded-[4px] border border-black/15 bg-[#FFFFFF]" />
              <span class="h-3.5 w-3.5 rounded-full bg-[#C8933A]" />
            </template>
            <template v-else>
              <span
                class="h-3.5 w-8 rounded-[4px] border border-black/15"
                style="background: linear-gradient(135deg, #0A0C10 50%, #F7F5F0 50%)"
              />
              <span class="h-3.5 w-6 rounded-[4px] border border-black/15 bg-[#EAE5DC]" />
              <span class="h-3.5 w-3.5 rounded-full bg-[#E5B869]" />
            </template>
          </div>
        </button>
      </div>
    </section>

    <!-- Active Lines & Latency -->
    <section class="cinema-surface space-y-4 rounded-[14px] p-5 sm:p-6">
      <div class="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 class="text-[15px] font-semibold text-[#EEF0F5]">观影线路与测速</h2>
          <p class="mt-0.5 text-xs text-[#8C93A4]">点击任意线路立即切换，播放中也能随时换线</p>
        </div>
        <div class="flex items-center gap-2">
          <button
            type="button"
            class="ghost-btn flex items-center gap-1.5 rounded-[9px] px-3 py-1.5 text-xs"
            :disabled="testingLines"
            @click="handleTestAllLines"
          >
            <RefreshCw class="h-3.5 w-3.5" :class="{ 'animate-spin text-[#E5B869]': testingLines }" />
            <span>{{ testingLines ? '测速中' : '全部测速' }}</span>
          </button>
          <button
            type="button"
            class="gold-btn rounded-[9px] px-3.5 py-1.5 text-xs"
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
          class="flex items-center justify-between gap-3 rounded-[12px] border px-4 py-3.5 text-left transition-colors"
          :class="
            activeLine?.id === line.id
              ? 'border-[#E5B869]/45 bg-[#171B24]'
              : 'border-white/[0.06] bg-[#0F1218] hover:border-white/[0.14]'
          "
          @click="switchActiveLine(line.id)"
        >
          <div class="min-w-0">
            <div class="flex items-center gap-2">
              <span class="truncate text-sm font-medium text-[#EEF0F5]">{{ line.name }}</span>
              <span
                v-if="activeLine?.id === line.id"
                class="rounded-[6px] bg-[#E5B869]/15 px-1.5 py-0.5 text-[11px] font-medium text-[#E5B869]"
              >
                使用中
              </span>
            </div>
            <p class="mt-1 truncate text-xs text-[#7E8597]">{{ line.url }}</p>
          </div>

          <span
            v-if="latencies[line.id]"
            class="shrink-0 rounded-[6px] px-2 py-0.5 text-xs font-medium tabular-nums"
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

    <!-- Player Preferences -->
    <section class="cinema-surface space-y-5 rounded-[14px] p-5 sm:p-6">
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
            class="ghost-btn flex items-center gap-1.5 rounded-[9px] px-3 py-1.5 text-xs"
            :disabled="scanningPlayers"
            @click="handleRescanPlayers"
          >
            <RefreshCw class="h-3.5 w-3.5" :class="{ 'animate-spin': scanningPlayers }" />
            <span>重新检测</span>
          </button>
          <button
            v-if="platformKind === 'windows'"
            type="button"
            class="ghost-btn flex items-center gap-1.5 rounded-[9px] px-3 py-1.5 text-xs"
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
        class="flex flex-wrap items-center justify-between gap-3 rounded-[12px] border px-4 py-3"
        :class="
          mpvStatus.available
            ? 'border-[#E5B869]/30 bg-[#171B24]'
            : 'border-white/[0.06] bg-[#0F1218]'
        "
      >
        <div class="flex items-start gap-3">
          <div
            class="mt-0.5 flex h-8 w-8 shrink-0 items-center justify-center rounded-[9px]"
            :class="mpvStatus.available ? 'bg-[#E5B869]/15 text-[#E5B869]' : 'bg-white/[0.06] text-[#8C93A4]'"
          >
            <Cpu class="h-4 w-4" />
          </div>
          <div>
            <p class="text-xs font-semibold text-[#EEF0F5]">内置全格式显卡硬解引擎</p>
            <p class="mt-0.5 text-xs leading-relaxed text-[#A0A7B7]">{{ mpvEngineReadyText }}</p>
          </div>
        </div>
        <span
          class="shrink-0 rounded-[6px] px-2 py-0.5 text-[11px] font-medium"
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
        <p class="text-xs text-[#8C93A4]">默认播放引擎与策略</p>
        <div class="grid grid-cols-1 gap-2.5 sm:grid-cols-2">
          <button
            v-for="mode in playModeOptions"
            :key="mode.id"
            type="button"
            class="flex flex-col justify-between rounded-[12px] border p-3.5 text-left transition-colors"
            :class="
              preferredPlayMode === mode.id
                ? 'border-[#E5B869]/45 bg-[#171B24]'
                : 'border-white/[0.06] bg-[#0F1218] hover:border-white/[0.14]'
            "
            @click="setPreferredPlayMode(mode.id)"
          >
            <div class="flex items-center justify-between gap-2">
              <span
                class="text-xs font-semibold"
                :class="preferredPlayMode === mode.id ? 'text-[#F3D396]' : 'text-[#EEF0F5]'"
              >
                {{ mode.label }}
              </span>
              <Check v-if="preferredPlayMode === mode.id" class="h-3.5 w-3.5 shrink-0 text-[#E5B869]" />
            </div>
            <p class="mt-1.5 text-[11px] leading-relaxed text-[#8C93A4]">{{ mode.hint }}</p>
          </button>
        </div>
      </div>

      <!-- External Players -->
      <div class="space-y-2.5">
        <p class="text-xs text-[#8C93A4]">一键外调首选播放器</p>

        <div v-if="detectedPlayers.length > 0" class="grid grid-cols-1 gap-3 sm:grid-cols-3">
          <button
            v-for="p in detectedPlayers"
            :key="p.id"
            type="button"
            class="flex flex-col justify-between rounded-[12px] border p-4 text-left transition-colors"
            :class="
              preferredPlayerId === p.id
                ? 'border-[#E5B869]/45 bg-[#171B24]'
                : 'border-white/[0.06] bg-[#0F1218] hover:border-white/[0.14]'
            "
            @click="setPreferredPlayer(p.id)"
          >
            <div>
              <div class="flex items-center justify-between gap-2">
                <span class="text-sm font-medium text-[#EEF0F5]">{{ p.name }}</span>
                <span
                  class="rounded-[6px] px-1.5 py-0.5 text-[11px]"
                  :class="
                    p.installed
                      ? 'bg-[#4CC38A]/12 text-[#4CC38A]'
                      : 'bg-white/[0.05] text-[#7E8597]'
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
              <Check v-if="preferredPlayerId === p.id" class="h-4 w-4 shrink-0 text-[#E5B869]" />
            </div>
          </button>
        </div>

        <div
          v-if="customPlayerPath"
          class="flex items-center justify-between gap-3 rounded-[10px] border border-[#E5B869]/35 bg-[#171B24] px-4 py-3 text-xs"
        >
          <div class="min-w-0">
            <p class="font-medium text-[#F3D396]">已指定自定义播放器</p>
            <p class="mt-0.5 truncate text-[#A0A7B7]">{{ customPlayerPath }}</p>
          </div>
          <button
            type="button"
            class="ghost-btn rounded-[8px] px-2.5 py-1 text-xs"
            @click="setPreferredPlayer('custom')"
          >
            {{ preferredPlayerId === 'custom' ? '使用中' : '设为默认' }}
          </button>
        </div>
      </div>
    </section>

    <!-- Device Identity -->
    <section class="cinema-surface space-y-3 rounded-[14px] p-5 sm:p-6">
      <div>
        <h2 class="text-[15px] font-semibold text-[#EEF0F5]">本机设备标识</h2>
        <p class="mt-0.5 text-xs text-[#8C93A4]">
          用于服务端识别当前设备并持久同步您的观看记录
        </p>
      </div>

      <div class="grid grid-cols-1 gap-3 sm:grid-cols-3">
        <div class="rounded-[10px] border border-white/[0.05] bg-[#0F1218] p-3.5">
          <p class="text-[11px] text-[#7E8597]">运行端与设备名</p>
          <p class="mt-1 truncate text-sm font-medium text-[#EEF0F5]">
            {{ platformLabel }} · {{ deviceIdentity?.deviceName || '本机' }}
          </p>
        </div>

        <div class="rounded-[10px] border border-white/[0.05] bg-[#0F1218] p-3.5">
          <p class="text-[11px] text-[#7E8597]">设备安全指纹</p>
          <p class="mt-1 font-mono text-sm text-[#E5B869] tabular-nums">
            {{ deviceIdentity?.fingerprint || '生成中' }}
          </p>
        </div>

        <div
          class="flex items-center justify-between gap-2 rounded-[10px] border border-white/[0.05] bg-[#0F1218] p-3.5"
        >
          <div class="min-w-0">
            <p class="text-[11px] text-[#7E8597]">持久化设备编号</p>
            <p class="mt-1 truncate font-mono text-xs text-[#C8CDD8]">
              {{ deviceIdentity?.deviceId || '生成中' }}
            </p>
          </div>
          <button
            type="button"
            class="ghost-btn shrink-0 rounded-[8px] p-2"
            title="复制设备编号"
            @click="handleCopyDeviceId"
          >
            <Copy class="h-3.5 w-3.5" />
          </button>
        </div>
      </div>
    </section>
  </div>
</template>
