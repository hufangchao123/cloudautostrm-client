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
  <div class="mx-auto max-w-[1440px] space-y-5 px-5 pb-10 pt-2 sm:px-7">
    <!-- Page Header -->
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h1 class="text-2xl font-semibold text-[#EEF0F5]">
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
          class="gold-btn flex items-center gap-1.5 rounded-[10px] px-3.5 py-2 text-xs"
          :disabled="loading"
          @click="loadItems(true)"
        >
          <Shuffle class="h-3.5 w-3.5" />
          <span>换一批</span>
        </button>

        <button
          type="button"
          class="ghost-btn flex items-center gap-1.5 rounded-[10px] px-3.5 py-2 text-xs"
          :disabled="loading"
          @click="loadItems(true)"
        >
          <RefreshCw class="h-3.5 w-3.5" :class="{ 'animate-spin': loading }" />
          <span>刷新</span>
        </button>
      </div>
    </div>

    <!-- Library Switcher Chips -->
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

    <!-- Compact Multi-Dimensional Filter Bar -->
    <div class="cinema-surface space-y-3 rounded-[14px] p-3.5 sm:px-4 sm:py-3.5">
      <!-- Row 1: Pill Dimensions (Media Type / Watch Status / Video Spec) -->
      <div class="flex flex-wrap items-center gap-x-5 gap-y-2.5">
        <!-- Media Type -->
        <div class="flex flex-wrap items-center gap-1">
          <span class="mr-1.5 text-[11.5px] font-medium text-[#6F7687]">分类</span>
          <button
            v-for="opt in mediaTypeOptions"
            :key="opt.id"
            type="button"
            class="rounded-[8px] px-2.5 py-1 text-xs font-medium transition-colors"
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

        <!-- Watch Status -->
        <div class="flex flex-wrap items-center gap-1">
          <span class="mr-1.5 text-[11.5px] font-medium text-[#6F7687]">状态</span>
          <button
            v-for="opt in watchOptions"
            :key="opt.id"
            type="button"
            class="rounded-[8px] px-2.5 py-1 text-xs font-medium transition-colors"
            :class="
              watchFilter === opt.id
                ? 'bg-[#1D222E] text-[#F3D396]'
                : 'text-[#8C93A4] hover:bg-white/[0.04] hover:text-[#EEF0F5]'
            "
            @click="watchFilter = opt.id"
          >
            {{ opt.label }}
          </button>
        </div>

        <!-- Video Spec -->
        <div class="flex flex-wrap items-center gap-1">
          <span class="mr-1.5 text-[11.5px] font-medium text-[#6F7687]">画质</span>
          <button
            v-for="opt in specOptions"
            :key="opt.id"
            type="button"
            class="rounded-[8px] px-2.5 py-1 text-xs font-medium transition-colors"
            :class="
              specFilter === opt.id
                ? 'bg-[#1D222E] text-[#F3D396]'
                : 'text-[#8C93A4] hover:bg-white/[0.04] hover:text-[#EEF0F5]'
            "
            @click="specFilter = opt.id"
          >
            {{ opt.label }}
          </button>
        </div>
      </div>

      <!-- Row 2: Compact Dropdowns (Genre / Year / Sort) + Quick Reset -->
      <div
        class="flex flex-wrap items-center justify-between gap-2.5 border-t border-white/[0.06] pt-3"
      >
        <div class="flex flex-wrap items-center gap-2.5">
          <!-- Genre Dropdown -->
          <label class="relative flex items-center gap-1.5">
            <span class="text-[11.5px] font-medium text-[#6F7687]">题材</span>
            <span class="relative inline-flex items-center">
              <select
                v-model="genreFilter"
                aria-label="按题材筛选"
                class="cinema-input min-w-[112px] cursor-pointer appearance-none rounded-[9px] py-1.5 pl-3 pr-8 text-xs font-medium"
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
          <label class="relative flex items-center gap-1.5">
            <span class="text-[11.5px] font-medium text-[#6F7687]">年份</span>
            <span class="relative inline-flex items-center">
              <select
                v-model="yearFilter"
                aria-label="按上映年份筛选"
                class="cinema-input min-w-[118px] cursor-pointer appearance-none rounded-[9px] py-1.5 pl-3 pr-8 text-xs font-medium tabular-nums"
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
          <label class="relative flex items-center gap-1.5">
            <span class="text-[11.5px] font-medium text-[#6F7687]">排序</span>
            <span class="relative inline-flex items-center">
              <select
                v-model="sortKey"
                aria-label="排序方式"
                class="cinema-input min-w-[116px] cursor-pointer appearance-none rounded-[9px] py-1.5 pl-3 pr-8 text-xs font-medium"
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
          class="ghost-btn inline-flex items-center gap-1.5 rounded-[9px] px-3 py-1.5 text-xs"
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
      class="rounded-[12px] border border-[#E5484D]/30 bg-[#E5484D]/10 px-4 py-3 text-xs text-[#FAD4D6]"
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
        class="skeleton-block aspect-[2/3] rounded-[12px] bg-[#12151C]"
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
    <div v-else class="cinema-surface rounded-[14px] p-12 text-center">
      <Film class="mx-auto h-9 w-9 text-[#6F7687]" :stroke-width="1.5" />
      <p class="mt-3 text-sm font-medium text-[#EEF0F5]">当前筛选条件下暂无影片</p>
      <p class="mt-1 text-xs text-[#8C93A4]">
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
          class="gold-btn inline-flex items-center gap-1.5 rounded-[10px] px-5 py-2 text-xs"
          @click="resetAllFilters"
        >
          <RotateCcw class="h-3.5 w-3.5" />
          <span>重置全部筛选</span>
        </button>
        <button
          v-else
          type="button"
          class="ghost-btn inline-flex items-center gap-1.5 rounded-[10px] px-4 py-2 text-xs"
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
        class="ghost-btn rounded-[10px] px-7 py-2.5 text-xs tabular-nums"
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
        class="ghost-btn inline-flex items-center gap-1.5 rounded-[10px] px-6 py-2.5 text-xs"
        @click="loadItems(true)"
      >
        <Shuffle class="h-3.5 w-3.5 text-[#E5B869]" />
        <span>再来一批随机盲盒</span>
      </button>
    </div>
  </div>
</template>
