<script setup lang="ts">
import { computed } from 'vue';
import {
  ArrowLeftRight,
  Cloud,
  Film,
  Home,
  Moon,
  Play,
  Radio,
  Search,
  Sun,
  User,
} from 'lucide-vue-next';
import {
  activeLine,
  activeProfile,
  currentTab,
  latencies,
  navigateTab,
  platformKind,
  resolvedTheme,
  showLineModal,
  toggleTheme,
} from '@/stores/appState';
import type { AppTab } from '@/types/media';

const isDesktopWindow = computed(() => platformKind.value === 'windows');

const activeLatency = computed(() => {
  const id = activeLine.value?.id;
  return id ? latencies[id] : undefined;
});

const navItems: Array<{ id: AppTab; label: string; icon: typeof Home }> = [
  { id: 'home', label: '首页', icon: Home },
  { id: 'library', label: '片库', icon: Film },
  { id: 'search', label: '搜索', icon: Search },
  { id: 'byo', label: '自备网盘', icon: Cloud },
  { id: 'account', label: '我的', icon: User },
];
</script>

<template>
  <div class="flex h-dvh w-full overflow-hidden bg-[#0A0C10] text-[#EEF0F5]">
    <!-- Desktop Left Navigation Rail -->
    <aside
      class="hidden w-[236px] shrink-0 flex-col border-r border-white/[0.06] bg-[#0D0F14] md:flex"
    >
      <!-- Integrated 38px frameless drag strip on Windows desktop -->
      <div v-if="isDesktopWindow" class="app-drag h-[38px] shrink-0" />

      <div class="flex flex-1 flex-col px-3 pb-4" :class="isDesktopWindow ? 'pt-1' : 'pt-5'">
        <!-- Brand Header -->
        <div class="flex items-center gap-2.5 px-2.5">
          <div
            class="flex h-7 w-7 shrink-0 items-center justify-center rounded-[8px] border border-white/[0.08] bg-[#161A23]"
          >
            <Play class="ml-0.5 h-3.5 w-3.5 fill-[#E5B869] text-[#E5B869]" />
          </div>
          <div class="min-w-0">
            <p class="truncate text-[14px] font-semibold leading-tight text-[#EEF0F5]">
              CloudAutoStrm
            </p>
            <p class="mt-0.5 truncate text-[11px] leading-tight text-[#788092]">
              {{ activeProfile?.name || '私享影院' }}
            </p>
          </div>
        </div>

        <!-- Quiet Line Status Switcher -->
        <div class="mt-5 px-1">
          <button
            type="button"
            class="group flex w-full items-center justify-between gap-2 rounded-[10px] border border-white/[0.06] bg-[#12151C] px-3 py-2 text-left transition-colors duration-150 hover:border-white/[0.12] hover:bg-[#161A23]"
            @click="showLineModal = true"
          >
            <div class="min-w-0">
              <div class="flex items-center gap-1.5">
                <span
                  class="h-1.5 w-1.5 shrink-0 rounded-full"
                  :class="
                    activeLatency
                      ? activeLatency.ok
                        ? 'bg-[#4CC38A]'
                        : 'bg-[#E5484D]'
                      : 'bg-[#E5B869]'
                  "
                />
                <span class="truncate text-[12px] font-medium text-[#EEF0F5]">
                  {{ activeLine?.name || '默认线路' }}
                </span>
              </div>
              <p class="mt-0.5 pl-3 text-[11px] text-[#788092] tabular-nums">
                <template v-if="activeLatency?.ok">{{ activeLatency.ms }} ms</template>
                <template v-else-if="activeLatency && !activeLatency.ok">暂不可达</template>
                <template v-else>点击测速与换线</template>
              </p>
            </div>
            <ArrowLeftRight
              class="h-3.5 w-3.5 shrink-0 text-[#6F7687] transition-colors group-hover:text-[#E5B869]"
            />
          </button>
        </div>

        <!-- Primary Navigation -->
        <nav class="mt-5 flex-1 space-y-1 px-1">
          <button
            v-for="item in navItems"
            :key="item.id"
            type="button"
            class="relative flex h-9 w-full items-center gap-2.5 rounded-[9px] px-3 text-[13.5px] font-medium transition-colors duration-150"
            :class="
              currentTab === item.id
                ? 'bg-[#171B24] text-[#EEF0F5] shadow-[inset_0_1px_0_rgba(255,255,255,0.05)]'
                : 'text-[#8C93A4] hover:bg-white/[0.04] hover:text-[#D5DAE5]'
            "
            @click="navigateTab(item.id)"
          >
            <!-- Signature 3px champagne-gold active bar -->
            <span
              v-if="currentTab === item.id"
              class="absolute left-0 top-2 bottom-2 w-[3px] rounded-r-full bg-[#E5B869]"
            />
            <component
              :is="item.icon"
              class="h-4 w-4 shrink-0"
              :stroke-width="1.75"
              :class="currentTab === item.id ? 'text-[#E5B869]' : 'text-[#6F7687]'"
            />
            <span>{{ item.label }}</span>
          </button>
        </nav>

        <!-- Minimal Uncluttered Footer with 1-Click Theme Toggle -->
        <div class="mt-4 flex items-center justify-between gap-2 border-t border-white/[0.06] px-2.5 pt-3">
          <div class="min-w-0">
            <p class="truncate text-[12px] font-medium text-[#C8CDD8]">
              {{ activeProfile?.username || '观众' }}
            </p>
            <p class="mt-0.5 truncate text-[11px] text-[#6B7284] tabular-nums">
              已配置 {{ activeProfile?.lines.length || 1 }} 条观影线路
            </p>
          </div>
          <button
            type="button"
            class="ghost-btn flex h-8 shrink-0 items-center gap-1.5 rounded-[9px] px-2.5 text-[11.5px] font-medium"
            :title="resolvedTheme === 'dark' ? '切换为浅暖石白（浅色）' : '切换为深邃黑曜石（暗色）'"
            :aria-label="resolvedTheme === 'dark' ? '切换浅色外观' : '切换暗色外观'"
            @click="toggleTheme()"
          >
            <Sun v-if="resolvedTheme === 'dark'" class="h-3.5 w-3.5 text-[#E5B869]" />
            <Moon v-else class="h-3.5 w-3.5 text-[#E5B869]" />
            <span>{{ resolvedTheme === 'dark' ? '浅色' : '暗色' }}</span>
          </button>
        </div>
      </div>
    </aside>

    <!-- Main Content Column -->
    <div class="flex min-w-0 flex-1 flex-col overflow-hidden bg-[#0A0C10]">
      <!-- Seamless 38px Windows Frameless Title Drag Strip (no hard divider) -->
      <div
        v-if="isDesktopWindow"
        class="app-drag flex h-[38px] shrink-0 items-center justify-between bg-[#0A0C10] pl-6 pr-[148px]"
      >
        <div class="flex items-center gap-2 text-[11px] text-[#6B7284]">
          <span>{{ activeProfile?.name || 'CloudAutoStrm' }}</span>
          <span class="text-white/15">/</span>
          <span class="text-[#949CAE]">
            {{
              currentTab === 'home'
                ? '首页'
                : currentTab === 'library'
                  ? '片库'
                  : currentTab === 'search'
                    ? '搜索'
                    : currentTab === 'byo'
                      ? '自备网盘'
                      : '我的'
            }}
          </span>
        </div>

        <button
          type="button"
          class="app-no-drag flex items-center gap-1.5 rounded-[7px] px-2.5 py-1 text-[11px] text-[#A0A7B7] transition-colors hover:bg-white/[0.06] hover:text-[#EEF0F5]"
          @click="showLineModal = true"
        >
          <span
            class="h-1.5 w-1.5 rounded-full"
            :class="activeLatency?.ok ? 'bg-[#4CC38A]' : 'bg-[#E5B869]'"
          />
          <span class="max-w-[120px] truncate">{{ activeLine?.name || '切换线路' }}</span>
          <span v-if="activeLatency?.ok" class="text-[#788092] tabular-nums">
            {{ activeLatency.ms }} ms
          </span>
        </button>
      </div>

      <!-- Mobile Compact Top Bar (hidden on Desktop, adapts to iPhone Dynamic Island / Notch) -->
      <header
        class="safe-pt-header safe-px flex items-center justify-between gap-2 border-b border-white/[0.06] bg-[#0D0F14]/95 pb-3 backdrop-blur-lg md:hidden"
      >
        <div class="flex min-w-0 items-center gap-2">
          <div
            class="flex h-7 w-7 shrink-0 items-center justify-center rounded-[8px] border border-white/[0.08] bg-[#161A23]"
          >
            <Play class="ml-0.5 h-3.5 w-3.5 fill-[#E5B869] text-[#E5B869]" />
          </div>
          <span class="truncate text-sm font-semibold text-[#EEF0F5]">
            {{ activeProfile?.name || 'CloudAutoStrm' }}
          </span>
        </div>

        <div class="flex shrink-0 items-center gap-1.5">
          <button
            type="button"
            class="flex h-8 w-8 items-center justify-center rounded-[8px] border border-white/[0.08] bg-[#141821] text-[#D6DAE4] transition-colors"
            :title="resolvedTheme === 'dark' ? '切换为浅暖石白（浅色）' : '切换为深邃黑曜石（暗色）'"
            :aria-label="resolvedTheme === 'dark' ? '切换浅色外观' : '切换暗色外观'"
            @click="toggleTheme()"
          >
            <Sun v-if="resolvedTheme === 'dark'" class="h-3.5 w-3.5 text-[#E5B869]" />
            <Moon v-else class="h-3.5 w-3.5 text-[#E5B869]" />
          </button>

          <button
            type="button"
            class="flex h-8 items-center gap-1.5 rounded-[8px] border border-white/[0.08] bg-[#141821] px-2.5 text-xs text-[#D6DAE4]"
            @click="showLineModal = true"
          >
            <Radio class="h-3.5 w-3.5 text-[#E5B869]" />
            <span class="max-w-[100px] truncate">{{ activeLine?.name || '切换线路' }}</span>
          </button>
        </div>
      </header>

      <!-- Single Scroll Container -->
      <main class="safe-pb-main relative flex-1 overflow-y-auto overflow-x-hidden md:pb-10">
        <slot />
      </main>

      <!-- Mobile Bottom Tab Bar -->
      <nav
        class="safe-pb fixed inset-x-0 bottom-0 z-40 flex items-center justify-around border-t border-white/[0.06] bg-[#0D0F14]/95 px-2 pt-2 backdrop-blur-xl md:hidden"
      >
        <button
          v-for="item in navItems"
          :key="item.id"
          type="button"
          class="flex min-w-[56px] flex-col items-center gap-1 rounded-[10px] px-2 py-1 text-[11px] font-medium transition-colors"
          :class="currentTab === item.id ? 'text-[#E5B869]' : 'text-[#8C93A4]'"
          @click="navigateTab(item.id)"
        >
          <component :is="item.icon" class="h-[18px] w-[18px]" :stroke-width="1.75" />
          <span>{{ item.label }}</span>
        </button>
      </nav>
    </div>
  </div>
</template>
