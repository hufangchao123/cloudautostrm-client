<script setup lang="ts">
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { Search, X } from 'lucide-vue-next';
import PosterCard from '@/components/PosterCard.vue';
import EpisodeCard from '@/components/EpisodeCard.vue';
import {
  authContext,
  openBuiltInPlayer,
  openItemDetail,
  playWithExternalPlayer,
} from '@/stores/appState';
import { searchLibraryItems } from '@/services/emby';
import type { EmbyItem } from '@/types/media';

const query = ref('');
const searching = ref(false);
const results = ref<EmbyItem[]>([]);
const hasSearched = ref(false);
const errorText = ref('');

let debounceTimer: number | null = null;
let reqSeq = 0;

const quickKeywords = ['科幻', '动作', '悬疑', '纪录片', '动漫', '喜剧'];

const movieAndSeries = computed(() =>
  results.value.filter((item) => item.Type === 'Movie' || item.Type === 'Series')
);

const episodes = computed(() => results.value.filter((item) => item.Type === 'Episode'));

async function executeSearch(term: string): Promise<void> {
  const ctx = authContext.value;
  const clean = term.trim();
  if (!clean) {
    reqSeq += 1;
    results.value = [];
    hasSearched.value = false;
    errorText.value = '';
    searching.value = false;
    return;
  }
  if (!ctx) return;

  const seq = ++reqSeq;
  searching.value = true;
  errorText.value = '';

  try {
    const items = await searchLibraryItems(ctx, clean);
    if (seq !== reqSeq) return;
    results.value = items;
    hasSearched.value = true;
  } catch (err) {
    if (seq !== reqSeq) return;
    errorText.value = err instanceof Error ? err.message : '搜索失败，请稍后重试';
  } finally {
    if (seq === reqSeq) {
      searching.value = false;
    }
  }
}

watch(query, (val) => {
  if (debounceTimer !== null) {
    window.clearTimeout(debounceTimer);
  }
  if (!val.trim()) {
    executeSearch('');
    return;
  }
  debounceTimer = window.setTimeout(() => {
    executeSearch(val);
  }, 320);
});

onBeforeUnmount(() => {
  if (debounceTimer !== null) {
    window.clearTimeout(debounceTimer);
  }
  reqSeq += 1;
});

function handleSelect(item: EmbyItem): void {
  if (item.Type === 'Episode' && item.SeriesId) {
    openItemDetail(item.SeriesId);
    return;
  }
  openItemDetail(item.Id);
}

function handleQuickPlay(item: EmbyItem): void {
  if (item.Type === 'Series') {
    openItemDetail(item.Id);
    return;
  }
  openBuiltInPlayer(item);
}
</script>

<template>
  <div class="mx-auto max-w-[1440px] space-y-6 px-5 pb-8 pt-2 sm:px-7">
    <div>
      <h1 class="text-2xl font-semibold text-[#EEF0F5]">搜索片库</h1>
      <p class="mt-1 text-xs text-[#7E8597]">输入片名、剧名或分集标题，实时检索当前影库</p>
    </div>

    <!-- Search Input -->
    <div class="relative max-w-2xl">
      <Search class="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-[#7E8597]" />
      <input
        v-model="query"
        type="text"
        placeholder="搜索电影、剧集或单集"
        class="cinema-input w-full rounded-[12px] py-3 pl-10 pr-10 text-sm"
      />
      <button
        v-if="query"
        type="button"
        class="absolute right-2.5 top-1/2 -translate-y-1/2 rounded-[8px] p-1 text-[#8C93A4] transition-colors hover:bg-white/[0.08] hover:text-[#EEF0F5]"
        @click="query = ''"
      >
        <X class="h-4 w-4" />
      </button>
    </div>

    <!-- Quick Keywords -->
    <div v-if="!query.trim()" class="space-y-2.5">
      <p class="text-xs text-[#7E8597]">常用检索词</p>
      <div class="flex flex-wrap gap-2">
        <button
          v-for="kw in quickKeywords"
          :key="kw"
          type="button"
          class="ghost-btn rounded-[8px] px-3 py-1.5 text-xs"
          @click="query = kw"
        >
          {{ kw }}
        </button>
      </div>
    </div>

    <div
      v-if="errorText"
      class="rounded-[12px] border border-[#E5484D]/30 bg-[#E5484D]/10 px-4 py-3 text-xs text-[#FAD4D6]"
    >
      {{ errorText }}
    </div>

    <div v-if="searching" class="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-5">
      <div v-for="n in 5" :key="n" class="aspect-[2/3] rounded-[12px] bg-[#12151C]" />
    </div>

    <template v-else-if="hasSearched">
      <section v-if="movieAndSeries.length > 0" class="space-y-3.5">
        <h2 class="text-[15px] font-semibold text-[#EEF0F5] tabular-nums">
          电影与剧集（{{ movieAndSeries.length }}）
        </h2>
        <div class="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6">
          <PosterCard
            v-for="item in movieAndSeries"
            :key="item.Id"
            :item="item"
            @select="handleSelect"
            @quick-play="handleQuickPlay"
          />
        </div>
      </section>

      <section v-if="episodes.length > 0" class="space-y-3.5">
        <h2 class="text-[15px] font-semibold text-[#EEF0F5] tabular-nums">
          单集（{{ episodes.length }}）
        </h2>
        <div class="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4">
          <EpisodeCard
            v-for="ep in episodes"
            :key="ep.Id"
            :episode="ep"
            @play="openBuiltInPlayer"
            @external-play="(e) => playWithExternalPlayer(e)"
          />
        </div>
      </section>

      <div
        v-if="movieAndSeries.length === 0 && episodes.length === 0"
        class="cinema-surface rounded-[14px] p-10 text-center"
      >
        <p class="text-sm font-medium text-[#EEF0F5]">未找到与“{{ query }}”相关的影片</p>
        <p class="mt-1 text-xs text-[#8C93A4]">可尝试缩短片名或输入原名再搜索</p>
      </div>
    </template>
  </div>
</template>
