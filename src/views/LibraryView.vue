<script setup lang="ts">
import { onMounted, ref, watch } from 'vue';
import { Film, RefreshCw } from 'lucide-vue-next';
import PosterCard from '@/components/PosterCard.vue';
import {
  activeProfileId,
  authContext,
  lineRevision,
  openBuiltInPlayer,
  openItemDetail,
  selectedLibraryId,
  selectedLibraryName,
} from '@/stores/appState';
import { fetchLibraryItems, fetchUserViews } from '@/services/emby';
import type { EmbyItem } from '@/types/media';

const libraries = ref<EmbyItem[]>([]);
const items = ref<EmbyItem[]>([]);
const totalCount = ref(0);
const loading = ref(false);
const loadingMore = ref(false);
const errorText = ref('');

const typeFilter = ref<'Movie,Series' | 'Movie' | 'Series'>('Movie,Series');
const sortKey = ref<'latest' | 'rating' | 'year' | 'name'>('latest');

let reqSeq = 0;

function getSortParams(): { sortBy: string; sortOrder: 'Ascending' | 'Descending' } {
  switch (sortKey.value) {
    case 'rating':
      return { sortBy: 'CommunityRating,SortName', sortOrder: 'Descending' };
    case 'year':
      return { sortBy: 'ProductionYear,SortName', sortOrder: 'Descending' };
    case 'name':
      return { sortBy: 'SortName', sortOrder: 'Ascending' };
    default:
      return { sortBy: 'DateCreated,SortName', sortOrder: 'Descending' };
  }
}

async function loadLibraries(): Promise<void> {
  const ctx = authContext.value;
  if (!ctx) return;
  try {
    libraries.value = await fetchUserViews(ctx);
  } catch {
    libraries.value = [];
  }
}

async function loadItems(reset = true): Promise<void> {
  const ctx = authContext.value;
  if (!ctx) return;

  const seq = ++reqSeq;
  if (reset) {
    loading.value = true;
    errorText.value = '';
  } else {
    loadingMore.value = true;
  }

  try {
    const startIndex = reset ? 0 : items.value.length;
    const { sortBy, sortOrder } = getSortParams();
    const res = await fetchLibraryItems(ctx, {
      parentId: selectedLibraryId.value || undefined,
      includeTypes: typeFilter.value,
      sortBy,
      sortOrder,
      startIndex,
      limit: 36,
    });
    if (seq !== reqSeq) return;
    items.value = reset ? res.items : [...items.value, ...res.items];
    totalCount.value = res.totalCount;
  } catch (err) {
    if (seq !== reqSeq) return;
    errorText.value = err instanceof Error ? err.message : '读取片库失败';
  } finally {
    if (seq === reqSeq) {
      loading.value = false;
      loadingMore.value = false;
    }
  }
}

function pickLibrary(id: string, name: string): void {
  selectedLibraryId.value = id;
  selectedLibraryName.value = name;
  loadItems(true);
}

function handleSelect(item: EmbyItem): void {
  openItemDetail(item.Id);
}

function handleQuickPlay(item: EmbyItem): void {
  if (item.Type === 'Series') {
    openItemDetail(item.Id);
    return;
  }
  openBuiltInPlayer(item);
}

watch([typeFilter, sortKey], () => {
  loadItems(true);
});

watch([activeProfileId, lineRevision], () => {
  loadLibraries();
  loadItems(true);
});

onMounted(() => {
  loadLibraries();
  loadItems(true);
});
</script>

<template>
  <div class="mx-auto max-w-[1440px] space-y-6 px-5 pb-8 pt-2 sm:px-7">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h1 class="text-2xl font-semibold text-[#EEF0F5]">
          {{ selectedLibraryName || '全部片库' }}
        </h1>
        <p class="mt-1 text-xs text-[#7E8597] tabular-nums">共 {{ totalCount }} 部作品</p>
      </div>

      <button
        type="button"
        class="ghost-btn flex items-center gap-1.5 rounded-[10px] px-3.5 py-2 text-xs"
        @click="loadItems(true)"
      >
        <RefreshCw class="h-3.5 w-3.5" :class="{ 'animate-spin': loading }" />
        <span>刷新</span>
      </button>
    </div>

    <!-- Library Tabs -->
    <div class="flex flex-wrap items-center gap-2">
      <button
        type="button"
        class="rounded-[9px] px-3.5 py-1.5 text-xs font-medium transition-colors"
        :class="
          !selectedLibraryId
            ? 'bg-[#E5B869] text-[#0A0C10]'
            : 'border border-white/[0.06] bg-[#12151C] text-[#A0A7B7] hover:border-white/[0.14] hover:text-[#EEF0F5]'
        "
        @click="pickLibrary('', '全部片库')"
      >
        全部片库
      </button>
      <button
        v-for="lib in libraries"
        :key="lib.Id"
        type="button"
        class="rounded-[9px] px-3.5 py-1.5 text-xs font-medium transition-colors"
        :class="
          selectedLibraryId === lib.Id
            ? 'bg-[#E5B869] text-[#0A0C10]'
            : 'border border-white/[0.06] bg-[#12151C] text-[#A0A7B7] hover:border-white/[0.14] hover:text-[#EEF0F5]'
        "
        @click="pickLibrary(lib.Id, lib.Name)"
      >
        {{ lib.Name }}
      </button>
    </div>

    <!-- Filter & Sort Controls -->
    <div class="cinema-surface flex flex-wrap items-center justify-between gap-3 rounded-[12px] px-4 py-2.5">
      <div class="flex flex-wrap items-center gap-1.5">
        <span class="mr-1 text-xs text-[#6F7687]">类型</span>
        <button
          v-for="opt in [
            { id: 'Movie,Series', label: '全部' },
            { id: 'Movie', label: '电影' },
            { id: 'Series', label: '剧集' },
          ] as const"
          :key="opt.id"
          type="button"
          class="rounded-[8px] px-3 py-1 text-xs font-medium transition-colors"
          :class="
            typeFilter === opt.id
              ? 'bg-[#1D222E] text-[#F3D396]'
              : 'text-[#8C93A4] hover:bg-white/[0.04] hover:text-[#EEF0F5]'
          "
          @click="typeFilter = opt.id"
        >
          {{ opt.label }}
        </button>
      </div>

      <div class="flex flex-wrap items-center gap-1.5">
        <span class="mr-1 text-xs text-[#6F7687]">排序</span>
        <button
          v-for="opt in [
            { id: 'latest', label: '最新入库' },
            { id: 'rating', label: '评分最高' },
            { id: 'year', label: '上映年份' },
            { id: 'name', label: '按片名' },
          ] as const"
          :key="opt.id"
          type="button"
          class="rounded-[8px] px-3 py-1 text-xs font-medium transition-colors"
          :class="
            sortKey === opt.id
              ? 'bg-[#1D222E] text-[#F3D396]'
              : 'text-[#8C93A4] hover:bg-white/[0.04] hover:text-[#EEF0F5]'
          "
          @click="sortKey = opt.id"
        >
          {{ opt.label }}
        </button>
      </div>
    </div>

    <div
      v-if="errorText"
      class="rounded-[12px] border border-[#E5484D]/30 bg-[#E5484D]/10 px-4 py-3 text-xs text-[#FAD4D6]"
    >
      {{ errorText }}
    </div>

    <!-- Skeleton -->
    <div v-if="loading" class="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6">
      <div v-for="n in 12" :key="n" class="aspect-[2/3] rounded-[12px] bg-[#12151C]" />
    </div>

    <!-- Poster Grid -->
    <div
      v-else-if="items.length > 0"
      class="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6"
    >
      <PosterCard
        v-for="item in items"
        :key="item.Id"
        :item="item"
        @select="handleSelect"
        @quick-play="handleQuickPlay"
      />
    </div>

    <div v-else class="cinema-surface rounded-[14px] p-12 text-center">
      <Film class="mx-auto h-9 w-9 text-[#6F7687]" :stroke-width="1.5" />
      <p class="mt-3 text-sm text-[#8C93A4]">当前筛选条件下暂无影片</p>
    </div>

    <!-- Load More -->
    <div v-if="items.length < totalCount" class="flex justify-center pt-2">
      <button
        type="button"
        class="ghost-btn rounded-[10px] px-7 py-2.5 text-xs tabular-nums"
        :disabled="loadingMore"
        @click="loadItems(false)"
      >
        {{ loadingMore ? '正在加载更多' : `加载更多（${items.length} / ${totalCount}）` }}
      </button>
    </div>
  </div>
</template>
