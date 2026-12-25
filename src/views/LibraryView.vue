<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { ChevronDown, Film, RefreshCw, RotateCcw, Shuffle } from 'lucide-vue-next';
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
import { fetchUserViews } from '@/services/emby';
import {
  fetchFilteredLibraryItems,
  fetchLibraryGenres,
  type VideoSpecFilter,
  type WatchStatusFilter,
} from '@/services/embyExtras';
import type { EmbyItem } from '@/types/media';

type MediaTypeFilter = 'Movie,Series' | 'Movie' | 'Series' | 'BoxSet';
type SortOptionKey = 'latest' | 'rating' | 'year' | 'name' | 'random';

const PAGE_SIZE = 36;

const libraries = ref<EmbyItem[]>([]);
const genres = ref<string[]>([]);
const items = ref<EmbyItem[]>([]);
const totalCount = ref(0);
const loading = ref(false);
const loadingMore = ref(false);
const errorText = ref('');

const typeFilter = ref<MediaTypeFilter>('Movie,Series');
const genreFilter = ref<string>('');
const yearFilter = ref<string>('');
const specFilter = ref<VideoSpecFilter>('all');
const watchFilter = ref<WatchStatusFilter>('all');
const sortKey = ref<SortOptionKey>('latest');

let reqSeq = 0;
let genreSeq = 0;

const mediaTypeOptions: ReadonlyArray<{ id: MediaTypeFilter; label: string }> = [
  { id: 'Movie,Series', label: '全部' },
  { id: 'Movie', label: '电影' },
  { id: 'Series', label: '剧集' },
  { id: 'BoxSet', label: '合集' },
];

const specOptions: ReadonlyArray<{ id: VideoSpecFilter; label: string }> = [
  { id: 'all', label: '全部画质' },
  { id: '4k', label: '4K' },
  { id: 'hdr', label: 'HDR' },
  { id: 'dv', label: '杜比视界' },
];

const watchOptions: ReadonlyArray<{ id: WatchStatusFilter; label: string }> = [
  { id: 'all', label: '全部' },
  { id: 'unplayed', label: '未看' },
  { id: 'played', label: '已看' },
  { id: 'favorite', label: '我的收藏' },
];

const sortOptions: ReadonlyArray<{ id: SortOptionKey; label: string }> = [
  { id: 'latest', label: '最新入库' },
  { id: 'rating', label: '最高评分' },
  { id: 'year', label: '上映年份' },
  { id: 'name', label: '名称排序' },
  { id: 'random', label: '随机盲盒' },
];

const yearOptions = computed<Array<{ value: string; label: string }>>(() => {
  const currentYear = new Date().getFullYear();
  const list: Array<{ value: string; label: string }> = [{ value: '', label: '全部年份' }];
  for (let y = currentYear; y >= currentYear - 6; y -= 1) {
    list.push({ value: String(y), label: `${y} 年` });
  }
  list.push(
    { value: '2010s', label: '2010 年代' },
    { value: '2000s', label: '2000 年代' },
    { value: '1990s', label: '1990 年代' },
    { value: '1950-1989', label: '1980 年代及更早' }
  );
  return list;
});

const hasActiveFilters = computed<boolean>(
  () =>
    typeFilter.value !== 'Movie,Series' ||
    genreFilter.value !== '' ||
    yearFilter.value !== '' ||
    specFilter.value !== 'all' ||
    watchFilter.value !== 'all' ||
    sortKey.value !== 'latest'
);

const canLoadMore = computed<boolean>(
  () =>
    !loading.value &&
    items.value.length > 0 &&
    items.value.length < totalCount.value &&
    sortKey.value !== 'random'
);

function getSortParams(): { sortBy: string; sortOrder: 'Ascending' | 'Descending' } {
  switch (sortKey.value) {
    case 'rating':
      return { sortBy: 'CommunityRating,SortName', sortOrder: 'Descending' };
    case 'year':
      return { sortBy: 'ProductionYear,SortName', sortOrder: 'Descending' };
    case 'name':
      return { sortBy: 'SortName', sortOrder: 'Ascending' };
    case 'random':
      return { sortBy: 'Random', sortOrder: 'Descending' };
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

async function loadGenres(): Promise<void> {
  const ctx = authContext.value;
  if (!ctx) return;
  const seq = ++genreSeq;
  try {
    const list = await fetchLibraryGenres(ctx, selectedLibraryId.value || undefined);
    if (seq !== genreSeq) return;
    genres.value = list;
    if (genreFilter.value && !list.includes(genreFilter.value)) {
      genreFilter.value = '';
    }
  } catch {
    if (seq === genreSeq) {
      genres.value = [];
    }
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
    const res = await fetchFilteredLibraryItems(ctx, {
      parentId: typeFilter.value === 'BoxSet' ? undefined : selectedLibraryId.value || undefined,
      includeTypes: typeFilter.value,
      genre: genreFilter.value || undefined,
      year: yearFilter.value || undefined,
      videoSpec: specFilter.value,
      watchFilter: watchFilter.value,
      sortBy,
      sortOrder,
      startIndex,
      limit: PAGE_SIZE,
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
  if (selectedLibraryId.value === id) return;
  selectedLibraryId.value = id;
  selectedLibraryName.value = name;
}

function resetAllFilters(): void {
  if (!hasActiveFilters.value) {
    void loadItems(true);
    return;
  }
  typeFilter.value = 'Movie,Series';
  genreFilter.value = '';
  yearFilter.value = '';
  specFilter.value = 'all';
  watchFilter.value = 'all';
  sortKey.value = 'latest';
}

function handleSelect(item: EmbyItem): void {
  openItemDetail(item.Id);
}

function handleQuickPlay(item: EmbyItem): void {
  if (item.Type === 'Series' || item.Type === 'BoxSet') {
    openItemDetail(item.Id);
    return;
  }
  openBuiltInPlayer(item);
}

watch([typeFilter, genreFilter, yearFilter, specFilter, watchFilter, sortKey], () => {
  void loadItems(true);
});

watch(selectedLibraryId, () => {
  void loadGenres();
  void loadItems(true);
});

watch([activeProfileId, lineRevision], () => {
  void loadLibraries();
  void loadGenres();
  void loadItems(true);
});

onMounted(() => {
  void loadLibraries();
  void loadGenres();
  void loadItems(true);
});

onBeforeUnmount(() => {
  reqSeq += 1;
  genreSeq += 1;
});
</script>

<template>
  <div class="safe-pb-page mx-auto max-w-[1440px] space-y-5 px-4 pb-12 pt-2 sm:px-7">
    <!-- Page Header -->
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h1 class="text-2xl font-semibold tracking-tight text-[#EEF0F5]">
          {{ selectedLibraryName || '全部片库' }}
        </h1>
        <p class="mt-1 text-xs text-[#7E8597] tabular-nums">
          <template v-if="specFilter === 'hdr' || specFilter === 'dv'">
            已筛选出 {{ totalCount }} 部符合画质规格的作品
          </template>
          <template v-else>共 {{ totalCount }} 部作品</template>
        </p>
      </div>

      <div class="flex flex-wrap items-center gap-2">
        <button
          v-if="sortKey === 'random'"
          type="button"
          class="gold-btn flex h-9 items-center gap-1.5 rounded-full px-4 text-xs font-semibold"
          :disabled="loading"
          @click="loadItems(true)"
        >
          <Shuffle class="h-3.5 w-3.5" />
          <span>换一批</span>
        </button>

        <button
          type="button"
          class="glass-pill flex h-9 items-center gap-1.5 rounded-full px-4 text-xs font-medium"
          :disabled="loading"
          @click="loadItems(true)"
        >
          <RefreshCw class="h-3.5 w-3.5" :class="{ 'animate-spin text-[#E5B869]': loading }" />
          <span>刷新</span>
        </button>
      </div>
    </div>

    <!-- Library Switcher Glass Capsules (single-row horizontal scroll on narrow mobile) -->
    <div
      class="no-scrollbar -mx-4 flex flex-nowrap items-center gap-2 overflow-x-auto px-4 pb-0.5 sm:mx-0 sm:flex-wrap sm:overflow-visible sm:px-0"
    >
      <button
        type="button"
        class="shrink-0 whitespace-nowrap rounded-full px-4 py-1.5 text-xs font-medium transition-all duration-150"
        :class="!selectedLibraryId ? 'glass-pill-active font-semibold' : 'glass-pill'"
        @click="pickLibrary('', '全部片库')"
      >
        全部片库
      </button>
      <button
        v-for="lib in libraries"
        :key="lib.Id"
        type="button"
        class="shrink-0 whitespace-nowrap rounded-full px-4 py-1.5 text-xs font-medium transition-all duration-150"
        :class="selectedLibraryId === lib.Id ? 'glass-pill-active font-semibold' : 'glass-pill'"
        @click="pickLibrary(lib.Id, lib.Name)"
      >
        {{ lib.Name }}
      </button>
    </div>

    <!-- Compact Multi-Dimensional Frosted Glass Filter Bar -->
    <div class="glass-panel space-y-3 rounded-[22px] p-3.5 sm:rounded-[26px] sm:px-5 sm:py-4">
      <!-- Row 1: Pill Dimensions (single-row horizontal scroll on narrow mobile) -->
      <div
        class="no-scrollbar -mx-1 flex flex-nowrap items-center gap-2.5 overflow-x-auto px-1 pb-0.5 sm:mx-0 sm:flex-wrap sm:gap-x-4 sm:gap-y-2.5 sm:overflow-visible sm:px-0"
      >
        <!-- Media Type -->
        <div class="glass-subtrack flex shrink-0 items-center gap-1 rounded-full p-1">
          <span class="pl-2.5 pr-1 text-[11px] font-medium text-[#7E8597] whitespace-nowrap">分类</span>
          <button
            v-for="opt in mediaTypeOptions"
            :key="opt.id"
            type="button"
            class="whitespace-nowrap rounded-full px-3 py-1 text-xs font-medium transition-all duration-150"
            :class="typeFilter === opt.id ? 'glass-subpill-active' : 'glass-subpill'"
            @click="typeFilter = opt.id"
          >
            {{ opt.label }}
          </button>
        </div>

        <!-- Watch Status -->
        <div class="glass-subtrack flex shrink-0 items-center gap-1 rounded-full p-1">
          <span class="pl-2.5 pr-1 text-[11px] font-medium text-[#7E8597] whitespace-nowrap">状态</span>
          <button
            v-for="opt in watchOptions"
            :key="opt.id"
            type="button"
            class="whitespace-nowrap rounded-full px-3 py-1 text-xs font-medium transition-all duration-150"
            :class="watchFilter === opt.id ? 'glass-subpill-active' : 'glass-subpill'"
            @click="watchFilter = opt.id"
          >
            {{ opt.label }}
          </button>
        </div>

        <!-- Video Spec -->
        <div class="glass-subtrack flex shrink-0 items-center gap-1 rounded-full p-1">
          <span class="pl-2.5 pr-1 text-[11px] font-medium text-[#7E8597] whitespace-nowrap">画质</span>
          <button
            v-for="opt in specOptions"
            :key="opt.id"
            type="button"
            class="whitespace-nowrap rounded-full px-3 py-1 text-xs font-medium transition-all duration-150"
            :class="specFilter === opt.id ? 'glass-subpill-active' : 'glass-subpill'"
            @click="specFilter = opt.id"
          >
            {{ opt.label }}
          </button>
        </div>
      </div>

      <!-- Row 2: Compact Frosted Glass Dropdown Capsules + Quick Reset (horizontal scroll on narrow mobile) -->
      <div
        class="no-scrollbar -mx-1 flex flex-nowrap items-center justify-between gap-2.5 overflow-x-auto border-t border-white/[0.08] px-1 pt-3 sm:mx-0 sm:flex-wrap sm:overflow-visible sm:px-0"
      >
        <div class="flex shrink-0 flex-nowrap items-center gap-2 sm:flex-wrap sm:gap-2.5">
          <!-- Genre Dropdown -->
          <label class="relative flex shrink-0 items-center gap-1.5">
            <span class="text-[11.5px] font-medium text-[#7E8597]">题材</span>
            <span class="relative inline-flex items-center">
              <select
                v-model="genreFilter"
                aria-label="按题材筛选"
                class="glass-select min-w-[112px] cursor-pointer appearance-none rounded-full py-1.5 pl-3.5 pr-8 text-xs font-medium"
              >
                <option value="">全部题材</option>
                <option v-for="g in genres" :key="g" :value="g">{{ g }}</option>
              </select>
              <ChevronDown
                class="pointer-events-none absolute right-2.5 h-3.5 w-3.5 text-[#7E8597]"
              />
            </span>
          </label>

          <!-- Year Dropdown -->
          <label class="relative flex shrink-0 items-center gap-1.5">
            <span class="text-[11.5px] font-medium text-[#7E8597]">年份</span>
            <span class="relative inline-flex items-center">
              <select
                v-model="yearFilter"
                aria-label="按上映年份筛选"
                class="glass-select min-w-[118px] cursor-pointer appearance-none rounded-full py-1.5 pl-3.5 pr-8 text-xs font-medium tabular-nums"
              >
                <option v-for="y in yearOptions" :key="y.value" :value="y.value">
                  {{ y.label }}
                </option>
              </select>
              <ChevronDown
                class="pointer-events-none absolute right-2.5 h-3.5 w-3.5 text-[#7E8597]"
              />
            </span>
          </label>

          <!-- Sort Dropdown -->
          <label class="relative flex shrink-0 items-center gap-1.5">
            <span class="text-[11.5px] font-medium text-[#7E8597]">排序</span>
            <span class="relative inline-flex items-center">
              <select
                v-model="sortKey"
                aria-label="排序方式"
                class="glass-select min-w-[116px] cursor-pointer appearance-none rounded-full py-1.5 pl-3.5 pr-8 text-xs font-medium"
              >
                <option v-for="s in sortOptions" :key="s.id" :value="s.id">
                  {{ s.label }}
                </option>
              </select>
              <ChevronDown
                class="pointer-events-none absolute right-2.5 h-3.5 w-3.5 text-[#7E8597]"
              />
            </span>
          </label>
        </div>

        <button
          v-if="hasActiveFilters"
          type="button"
          class="glass-pill inline-flex shrink-0 items-center gap-1.5 whitespace-nowrap rounded-full px-3.5 py-1.5 text-xs font-medium"
          @click="resetAllFilters"
        >
          <RotateCcw class="h-3.5 w-3.5 text-[#E5B869]" />
          <span>重置筛选</span>
        </button>
      </div>
    </div>

    <!-- Error Notice -->
    <div
      v-if="errorText"
      class="rounded-[18px] border border-[#E5484D]/30 bg-[#E5484D]/10 px-4 py-3 text-xs text-[#FAD4D6] backdrop-blur-[16px]"
    >
      {{ errorText }}
    </div>

    <!-- Skeleton -->
    <div
      v-if="loading"
      class="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6"
    >
      <div
        v-for="n in 12"
        :key="n"
        class="skeleton-block aspect-[2/3] rounded-[16px] border border-white/[0.06] bg-white/[0.05]"
      />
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

    <!-- Empty State with Reset Action -->
    <div v-else class="glass-panel rounded-[24px] p-12 text-center">
      <div
        class="glass-subtrack mx-auto flex h-14 w-14 items-center justify-center rounded-full"
      >
        <Film class="h-6 w-6 text-[#8C93A4]" :stroke-width="1.6" />
      </div>
      <p class="mt-4 text-sm font-semibold text-[#EEF0F5]">当前筛选条件下暂无影片</p>
      <p class="mt-1.5 text-xs text-[#8C93A4]">
        {{
          hasActiveFilters
            ? '试试放宽画质、年份或观看状态筛选，看看更多影库收藏'
            : '请确认服务端已完成片库扫描，或切换其他片库查看'
        }}
      </p>
      <div class="mt-5 flex justify-center gap-2.5">
        <button
          v-if="hasActiveFilters"
          type="button"
          class="gold-btn inline-flex items-center gap-1.5 rounded-full px-5 py-2 text-xs font-semibold"
          @click="resetAllFilters"
        >
          <RotateCcw class="h-3.5 w-3.5" />
          <span>重置全部筛选</span>
        </button>
        <button
          v-else
          type="button"
          class="glass-pill inline-flex items-center gap-1.5 rounded-full px-5 py-2 text-xs font-medium"
          @click="loadItems(true)"
        >
          <RefreshCw class="h-3.5 w-3.5" />
          <span>重新加载</span>
        </button>
      </div>
    </div>

    <!-- Smooth Pagination / Random Shuffle -->
    <div v-if="canLoadMore" class="flex justify-center pt-2">
      <button
        type="button"
        class="glass-pill rounded-full px-7 py-2.5 text-xs font-medium tabular-nums"
        :disabled="loadingMore"
        @click="loadItems(false)"
      >
        {{ loadingMore ? '正在加载更多…' : `加载更多（${items.length} / ${totalCount}）` }}
      </button>
    </div>

    <div
      v-else-if="!loading && items.length > 0 && sortKey === 'random'"
      class="flex justify-center pt-2"
    >
      <button
        type="button"
        class="glass-pill inline-flex items-center gap-1.5 rounded-full px-6 py-2.5 text-xs font-medium"
        @click="loadItems(true)"
      >
        <Shuffle class="h-3.5 w-3.5 text-[#E5B869]" />
        <span>再来一批随机盲盒</span>
      </button>
    </div>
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

.glass-subtrack {
  background: rgba(255, 255, 255, 0.045);
  border: 1px solid rgba(255, 255, 255, 0.08);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.07);
}

:global(html.light) .glass-subtrack {
  background: rgba(28, 25, 23, 0.045);
  border-color: rgba(28, 25, 23, 0.07);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.72);
}

.glass-pill {
  background: rgba(255, 255, 255, 0.065);
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
  border: 1px solid rgba(255, 255, 255, 0.11);
  color: #d6dae4;
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.13);
  transition:
    background-color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    border-color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    transform 120ms cubic-bezier(0.22, 1, 0.36, 1);
}

.glass-pill:hover:not(:disabled) {
  background: rgba(255, 255, 255, 0.115);
  border-color: rgba(255, 255, 255, 0.2);
  color: #eef0f5;
}

.glass-pill:active:not(:disabled) {
  transform: scale(0.98);
}

.glass-pill:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

:global(html.light) .glass-pill {
  background: rgba(255, 255, 255, 0.68);
  border-color: rgba(28, 25, 23, 0.1);
  color: #292524;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.94),
    0 3px 10px -4px rgba(28, 25, 23, 0.08);
}

:global(html.light) .glass-pill:hover:not(:disabled) {
  background: rgba(255, 255, 255, 0.92);
  border-color: rgba(28, 25, 23, 0.18);
  color: #1c1917;
}

.glass-pill-active {
  background: #e5b869;
  border: 1px solid rgba(255, 240, 200, 0.38);
  color: #0a0c10;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.44),
    0 8px 20px -10px rgba(229, 184, 105, 0.52);
}

:global(html.light) .glass-pill-active {
  background: #1c1917;
  border-color: rgba(28, 25, 23, 0.92);
  color: #faf8f4;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.16),
    0 8px 18px -10px rgba(28, 25, 23, 0.42);
}

.glass-subpill {
  color: #9aa1b2;
}

.glass-subpill:hover {
  background: rgba(255, 255, 255, 0.07);
  color: #eef0f5;
}

:global(html.light) .glass-subpill {
  color: #57534e;
}

:global(html.light) .glass-subpill:hover {
  background: rgba(255, 255, 255, 0.65);
  color: #1c1917;
}

.glass-subpill-active {
  background: rgba(229, 184, 105, 0.18);
  color: #f3d396;
  box-shadow: inset 0 1px 0 rgba(255, 240, 200, 0.22);
}

:global(html.light) .glass-subpill-active {
  background: #1c1917;
  color: #faf8f4;
  box-shadow: 0 3px 10px -4px rgba(28, 25, 23, 0.35);
}

.glass-select {
  background: rgba(255, 255, 255, 0.065);
  border: 1px solid rgba(255, 255, 255, 0.11);
  color: #eef0f5;
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.1);
  transition:
    border-color 150ms ease,
    box-shadow 150ms ease,
    background-color 150ms ease;
}

.glass-select:hover {
  background: rgba(255, 255, 255, 0.1);
  border-color: rgba(255, 255, 255, 0.18);
}

.glass-select:focus {
  outline: none;
  border-color: rgba(229, 184, 105, 0.62);
  box-shadow: 0 0 0 3px rgba(229, 184, 105, 0.16);
}

.glass-select option {
  background-color: #141821;
  color: #eef0f5;
}

:global(html.light) .glass-select {
  background: rgba(255, 255, 255, 0.74);
  border-color: rgba(28, 25, 23, 0.11);
  color: #1c1917;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.94),
    0 2px 8px -4px rgba(28, 25, 23, 0.08);
}

:global(html.light) .glass-select:hover {
  background: rgba(255, 255, 255, 0.94);
  border-color: rgba(28, 25, 23, 0.2);
}

:global(html.light) .glass-select:focus {
  border-color: rgba(200, 147, 58, 0.72);
  box-shadow: 0 0 0 3px rgba(200, 147, 58, 0.18);
}

:global(html.light) .glass-select option {
  background-color: #ffffff;
  color: #1c1917;
}
</style>
