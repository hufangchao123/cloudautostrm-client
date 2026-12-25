<script setup lang="ts">
import { onBeforeUnmount, onMounted, watch } from 'vue';
import { installTvRemoteNav } from '@/composables/useTvRemoteNav';
import { installNetworkAutoRouting, selectFastestHealthyLine } from '@/composables/useSmartRouting';
import AppShell from '@/components/AppShell.vue';
import CinemaPlayerModal from '@/components/CinemaPlayerModal.vue';
import LineSwitcherModal from '@/components/LineSwitcherModal.vue';
import NativeMpvDeckModal from '@/components/NativeMpvDeckModal.vue';
import ToastHost from '@/components/ToastHost.vue';
import AccountView from '@/views/AccountView.vue';
import ByoPortalView from '@/views/ByoPortalView.vue';
import DetailView from '@/views/DetailView.vue';
import HomeView from '@/views/HomeView.vue';
import LibraryView from '@/views/LibraryView.vue';
import LoginView from '@/views/LoginView.vue';
import SearchView from '@/views/SearchView.vue';
import {
  currentTab,
  detailItemId,
  initializeClient,
  isAuthenticated,
  playbackLoading,
} from '@/stores/appState';

let uninstallTvNav: (() => void) | null = null;
let uninstallAutoRoute: (() => void) | null = null;

watch(
  isAuthenticated,
  (authed) => {
    if (authed) {
      void selectFastestHealthyLine({ silent: true });
    }
  },
  { immediate: true }
);

onMounted(() => {
  initializeClient();
  uninstallTvNav = installTvRemoteNav();
  uninstallAutoRoute = installNetworkAutoRouting();
});

onBeforeUnmount(() => {
  uninstallTvNav?.();
  uninstallTvNav = null;
  uninstallAutoRoute?.();
  uninstallAutoRoute = null;
});
</script>

<template>
  <LoginView v-if="!isAuthenticated" />

  <AppShell v-else>
    <DetailView v-if="detailItemId" />
    <HomeView v-else-if="currentTab === 'home'" />
    <LibraryView v-else-if="currentTab === 'library'" />
    <SearchView v-else-if="currentTab === 'search'" />
    <ByoPortalView v-else-if="currentTab === 'byo'" />
    <AccountView v-else />
  </AppShell>

  <LineSwitcherModal />
  <CinemaPlayerModal />
  <NativeMpvDeckModal />
  <ToastHost />

  <!-- Playback resolving overlay -->
  <Teleport to="body">
    <div
      v-if="playbackLoading"
      class="fixed inset-0 z-[95] flex items-center justify-center bg-black/60 backdrop-blur-sm"
    >
      <div class="cinema-surface flex items-center gap-3 rounded-2xl px-5 py-3.5 text-sm text-[#EEF0F5] shadow-cinema">
        <span class="h-4 w-4 animate-spin rounded-full border-2 border-[#E5B869] border-t-transparent" />
        <span>正在为您准备播放地址...</span>
      </div>
    </div>
  </Teleport>
</template>
