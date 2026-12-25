<script setup lang="ts">
import { computed } from 'vue';
import {
  ArrowLeftRight,
  Cloud,
  Film,
  Home,
  Moon,
  Play,
  Search,
  Sun,
  User,
} from 'lucide-vue-next';
import {
  activeLine,
  activeProfile,
  currentTab,
  detailItemId,
  latencies,
  navigateTab,
  platformKind,
  resolvedTheme,
  showLineModal,
  toggleTheme,
} from '@/stores/appState';
import type { AppTab } from '@/types/media';

const isDesktopWindow = computed(() => platformKind.value === 'windows');

const isHomeFullBleed = computed(() => currentTab.value === 'home' && !detailItemId.value);

const activeLatency = computed(() => {
  const id = activeLine.value?.id;
  return id ? latencies[id] : undefined;
});

const statusDotClass = computed(() => {
  if (!activeLatency.value) return 'bg-[#E5B869] shadow-[0_0_8px_rgba(229,184,105,0.65)]';
  return activeLatency.value.ok
    ? 'bg-[#4CC38A] shadow-[0_0_8px_rgba(76,195,138,0.65)]'
    : 'bg-[#E5484D] shadow-[0_0_8px_rgba(229,72,77,0.65)]';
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
  <div class="app-canvas flex h-dvh w-full overflow-hidden text-[#EEF0F5]">
    <!-- Desktop Left Frosted Glass Rail -->
    <aside class="glass-sidebar hidden w-[238px] shrink-0 flex-col md:flex">
      <!-- Integrated 38px frameless drag strip on Windows desktop -->
      <div v-if="isDesktopWindow" class="app-drag h-[38px] shrink-0" />

      <div class="flex flex-1 flex-col px-3.5 pb-4" :class="isDesktopWindow ? 'pt-1' : 'pt-5'">
        <!-- Brand Header -->
        <div class="flex items-center gap-2.5 px-2">
          <div
            class="glass-pill flex h-8 w-8 shrink-0 items-center justify-center rounded-[10px]"
          >
            <Play class="ml-0.5 h-3.5 w-3.5 fill-[#E5B869] text-[#E5B869]" />
          </div>
          <div class="min-w-0">
            <p class="truncate text-[14px] font-semibold leading-tight tracking-tight text-[#EEF0F5]">
              CloudAutoStrm
            </p>
            <p class="mt-0.5 truncate text-[11px] leading-tight text-[#788092]">
              {{ activeProfile?.name || '私享影院' }}
            </p>
          </div>
        </div>

        <!-- Frosted Line Switcher Card -->
        <div class="mt-5">
          <button
            type="button"
            class="glass-pill group flex w-full items-center justify-between gap-2 rounded-[14px] px-3 py-2.5 text-left transition-all duration-200 hover:border-[#E5B869]/35 active:scale-[0.985]"
            @click="showLineModal = true"
          >
            <div class="min-w-0">
              <div class="flex items-center gap-2">
                <span class="h-2 w-2 shrink-0 rounded-full" :class="statusDotClass" />
                <span class="truncate text-[12.5px] font-medium text-[#EEF0F5]">
                  {{ activeLine?.name || '默认线路' }}
                </span>
              </div>
              <p class="mt-0.5 pl-4 text-[11px] text-[#788092] tabular-nums">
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

        <!-- Primary Navigation (Floating Active Pill) -->
        <nav class="mt-5 flex-1 space-y-1.5">
          <button
            v-for="item in navItems"
            :key="item.id"
            type="button"
            class="relative flex h-10 w-full items-center gap-2.5 rounded-[12px] px-3.5 text-[13.5px] font-medium transition-all duration-200 active:scale-[0.985]"
            :class="currentTab === item.id ? 'sidebar-nav-active' : 'sidebar-nav-idle'"
            @click="navigateTab(item.id)"
          >
            <component
              :is="item.icon"
              class="nav-icon h-[17px] w-[17px] shrink-0 transition-colors"
              :stroke-width="currentTab === item.id ? 2 : 1.75"
            />
            <span class="truncate">{{ item.label }}</span>
          </button>
        </nav>

        <!-- Minimal Frosted Footer with 1-Click Theme Toggle -->
        <div
          class="mt-4 flex items-center justify-between gap-2 border-t border-white/[0.08] px-1.5 pt-3.5"
        >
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
            class="glass-pill flex h-8 shrink-0 items-center gap-1.5 rounded-full px-3 text-[11.5px] font-medium text-[#D6DAE4] transition-transform duration-150 hover:border-[#E5B869]/35 active:scale-95"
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
    <div class="relative flex min-w-0 flex-1 flex-col overflow-hidden bg-transparent">
      <!-- Seamless 38px Windows Frameless Title Drag Strip -->
      <div
        v-if="isDesktopWindow"
        class="app-drag flex h-[38px] shrink-0 items-center justify-between bg-transparent pl-6 pr-[148px]"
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
          class="app-no-drag glass-pill flex items-center gap-1.5 rounded-full px-2.5 py-1 text-[11px] text-[#A0A7B7] transition-all hover:border-[#E5B869]/35 hover:text-[#EEF0F5]"
          @click="showLineModal = true"
        >
          <span class="h-1.5 w-1.5 rounded-full" :class="statusDotClass" />
          <span class="max-w-[120px] truncate">{{ activeLine?.name || '切换线路' }}</span>
          <span v-if="activeLatency?.ok" class="text-[#788092] tabular-nums">
            {{ activeLatency.ms }} ms
          </span>
        </button>
      </div>

      <!-- Mobile Borderless Floating Glass Top Controls -->
      <header
        class="safe-pt-header safe-px pointer-events-none fixed inset-x-0 top-0 z-30 pb-2 md:hidden"
      >
        <div class="flex items-center justify-between gap-2">
          <!-- Left: Floating Glass Brand Pill -->
          <button
            type="button"
            class="glass-nav pointer-events-auto inline-flex h-9 max-w-[54vw] items-center gap-2 rounded-full px-3 transition-transform duration-150 active:scale-95"
            @click="navigateTab('home')"
          >
            <span
              class="flex h-5 w-5 shrink-0 items-center justify-center rounded-full bg-[#E5B869]/15"
            >
              <Play class="ml-0.5 h-2.5 w-2.5 fill-[#E5B869] text-[#E5B869]" />
            </span>
            <span class="max-w-[140px] truncate text-[13px] font-semibold tracking-tight text-[#EEF0F5]">
              {{ activeProfile?.name || 'CloudAutoStrm' }}
            </span>
          </button>

          <!-- Right: Circular Theme Toggle + Floating Line Indicator Pill -->
          <div class="pointer-events-auto flex shrink-0 items-center gap-2">
            <button
              type="button"
              class="glass-nav flex h-9 w-9 items-center justify-center rounded-full text-[#EEF0F5] transition-transform duration-150 active:scale-95"
              :title="resolvedTheme === 'dark' ? '切换为浅暖石白（浅色）' : '切换为深邃黑曜石（暗色）'"
              :aria-label="resolvedTheme === 'dark' ? '切换浅色外观' : '切换暗色外观'"
              @click="toggleTheme()"
            >
              <Sun v-if="resolvedTheme === 'dark'" class="h-4 w-4 text-[#E5B869]" />
              <Moon v-else class="h-4 w-4 text-[#E5B869]" />
            </button>

            <button
              type="button"
              class="glass-nav inline-flex h-9 items-center gap-1.5 rounded-full px-3 text-xs font-medium text-[#EEF0F5] transition-transform duration-150 active:scale-95"
              @click="showLineModal = true"
            >
              <span class="h-2 w-2 shrink-0 rounded-full" :class="statusDotClass" />
              <span class="max-w-[92px] truncate">{{ activeLine?.name || '切换线路' }}</span>
            </button>
          </div>
        </div>
      </header>

      <!-- Single Scroll Container (Home bleeds full height under floating header; other tabs clear it) -->
      <main
        class="safe-pb-main relative flex-1 overflow-y-auto overflow-x-hidden md:pb-10"
        :class="isHomeFullBleed ? '' : 'safe-pt-floating-main md:pt-0'"
      >
        <slot />
      </main>

      <!-- Mobile Elastic Expanding Floating Glass Capsule TabBar -->
      <nav
        aria-label="主导航"
        class="safe-floating-bottom fixed inset-x-4 z-40 mx-auto max-w-[420px] md:hidden"
      >
        <div class="glass-nav flex items-center justify-between gap-1 rounded-full p-1.5">
          <button
            v-for="item in navItems"
            :key="item.id"
            type="button"
            :aria-label="item.label"
            :aria-current="currentTab === item.id ? 'page' : undefined"
            class="flex min-w-0 items-center justify-center overflow-hidden rounded-full transition-all duration-300 ease-[cubic-bezier(0.22,1,0.36,1)] active:scale-95"
            :class="
              currentTab === item.id
                ? item.id === 'byo'
                  ? 'tab-pill-active flex-[1.95] gap-1.5 px-3 py-2.5'
                  : 'tab-pill-active flex-[1.65] gap-1.5 px-3.5 py-2.5'
                : 'tab-pill-idle flex-1 py-2.5'
            "
            @click="navigateTab(item.id)"
          >
            <component
              :is="item.icon"
              class="shrink-0 transition-transform duration-300 ease-[cubic-bezier(0.22,1,0.36,1)]"
              :class="currentTab === item.id ? 'h-[18px] w-[18px]' : 'h-[19px] w-[19px]'"
              :stroke-width="currentTab === item.id ? 2.1 : 1.75"
            />
            <span
              v-if="currentTab === item.id"
              class="whitespace-nowrap text-[12px] font-semibold leading-none tracking-tight"
            >
              {{ item.label }}
            </span>
          </button>
        </div>
      </nav>
    </div>
  </div>
</template>
