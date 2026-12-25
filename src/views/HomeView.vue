<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch, type ComponentPublicInstance } from 'vue';
import {
  ChevronLeft,
  ChevronRight,
  Film,
  Radio,
  RefreshCw,
} from 'lucide-vue-next';
import HeroCarousel from '@/components/HeroCarousel.vue';
import PosterCard from '@/components/PosterCard.vue';
import {
  activeProfileId,
  authContext,
  lineRevision,
  navigateTab,
  openBuiltInPlayer,
  openItemDetail,
  showLineModal,
} from '@/stores/appState';
import { fetchResumeItems, fetchUserViews } from '@/services/emby';
import { fetchCollections, fetchFilteredLibraryItems } from '@/services/embyExtras';
import type { EmbyItem } from '@/types/media';

interface LibraryShelf {
  id: string;
  name: string;
  items: EmbyItem[];
}

const loading = ref(true);
const loadError = ref('');
const views = ref<EmbyItem[]>([]);
const resumeItems = ref<EmbyItem[]>([]);
const latestItems = ref<EmbyItem[]>([]);
const topRatedItems = ref<EmbyItem[]>([]);
const collections = ref<EmbyItem[]>([]);
const libraryShelves = ref<LibraryShelf[]>([]);

const shelfElements = new Map<string, HTMLElement>();

let reqSeq = 0;

function hasBackdropArt(item: EmbyItem): boolean {
  return Boolean(
    (item.BackdropImageTags && item.BackdropImageTags.length > 0) ||
      (item.ParentBackdropImageTags && item.ParentBackdropImageTags.length > 0)
  );
}

const heroItems = computed<EmbyItem[]>(() => {
  const combined: EmbyItem[] = [];
  const seen = new Set<string>();
  const maxLen = Math.max(latestItems.value.length, topRatedItems.value.length);

  for (let i = 0; i < maxLen; i += 1) {
    const a = latestItems.value[i];
    if (a && !seen.has(a.Id)) {
      seen.add(a.Id);
      combined.push(a);
    }
    const b = topRatedItems.value[i];
    if (b && !seen.has(b.Id)) {
      seen.add(b.Id);
      combined.push(b);
    }
  }

  for (const r of resumeItems.value) {
    if (r && !seen.has(r.Id)) {
      seen.add(r.Id);
      combined.push(r);
    }
  }

  const withBackdrops = combined.filter((item) => hasBackdropArt(item));
  const withoutBackdrops = combined.filter((item) => !hasBackdropArt(item));
  return [...withBackdrops, ...withoutBackdrops].slice(0, 5);
});

function setShelfRef(key: string, el: Element | ComponentPublicInstance | null): void {
  if (el instanceof HTMLElement) {
    shelfElements.set(key, el);
  } else {
    shelfElements.delete(key);
  }
}

function scrollShelf(key: string, direction: -1 | 1): void {
  const el = shelfElements.get(key);
  if (!el) return;
  const step = Math.max(320, Math.round(el.clientWidth * 0.8));
  el.scrollBy({ left: step * direction, behavior: 'smooth' });
}

function patchFavoriteInList(list: EmbyItem[], itemId: string, isFavorite: boolean): EmbyItem[] {
  let changed = false;
  const next = list.map((entry) => {
    if (entry.Id !== itemId) return entry;
    changed = true;
    return {
      ...entry,
      UserData: {
        ...(entry.UserData || {}),
        IsFavorite: isFavorite,
      },
    };
  });
  return changed ? next : list;
}

function handleFavoriteChange(item: EmbyItem, isFavorite: boolean): void {
  latestItems.value = patchFavoriteInList(latestItems.value, item.Id, isFavorite);
  topRatedItems.value = patchFavoriteInList(topRatedItems.value, item.Id, isFavorite);
  resumeItems.value = patchFavoriteInList(resumeItems.value, item.Id, isFavorite);
  collections.value = patchFavoriteInList(collections.value, item.Id, isFavorite);
  libraryShelves.value = libraryShelves.value.map((shelf) => ({
    ...shelf,
    items: patchFavoriteInList(shelf.items, item.Id, isFavorite),
  }));
}

async function loadHomeData(): Promise<void> {
  const ctx = authContext.value;
  if (!ctx) return;

  const seq = ++reqSeq;
  loading.value = true;
  loadError.value = '';

  try {
    const [viewsRes, resumeRes, latestRes, topRes, collectionsRes] = await Promise.allSettled([
      fetchUserViews(ctx),
      fetchResumeItems(ctx, 14),
      fetchFilteredLibraryItems(ctx, {
        includeTypes: 'Movie,Series',
        sortBy: 'DateCreated,SortName',
        sortOrder: 'Descending',
        limit: 18,
      }),
      fetchFilteredLibraryItems(ctx, {
        includeTypes: 'Movie,Series',
        sortBy: 'CommunityRating,SortName',
        sortOrder: 'Descending',
        limit: 18,
      }),
      fetchCollections(ctx, 16),
    ]);

    if (seq !== reqSeq) return;

    views.value = viewsRes.status === 'fulfilled' ? viewsRes.value : [];
    resumeItems.value = resumeRes.status === 'fulfilled' ? resumeRes.value : [];
    latestItems.value = latestRes.status === 'fulfilled' ? latestRes.value.items : [];
    topRatedItems.value = topRes.status === 'fulfilled' ? topRes.value.items : [];
    collections.value = collectionsRes.status === 'fulfilled' ? collectionsRes.value : [];

    const allFailed =
      viewsRes.status === 'rejected' &&
      resumeRes.status === 'rejected' &&
      latestRes.status === 'rejected' &&
      topRes.status === 'rejected';

    if (allFailed) {
      const reason =
        latestRes.reason instanceof Error ? latestRes.reason.message : '当前线路连接失败';
      loadError.value = reason;
      libraryShelves.value = [];
      return;
    }

    // Load per-library horizontal shelves in background (up to 6 content libraries)
    const shelfCandidates = views.value
      .filter((lib) => {
        const ct = String(lib.CollectionType || '').toLowerCase();
        return ct !== 'boxsets' && ct !== 'playlists' && ct !== 'music';
      })
      .slice(0, 6);

    if (shelfCandidates.length === 0) {
      libraryShelves.value = [];
      return;
    }

    const shelfResults = await Promise.allSettled(
      shelfCandidates.map(async (lib) => {
        const res = await fetchFilteredLibraryItems(ctx, {
          parentId: lib.Id,
          includeTypes: 'Movie,Series',
          sortBy: 'DateCreated,SortName',
          sortOrder: 'Descending',
          limit: 16,
        });
        return {
          id: lib.Id,
          name: lib.Name,
          items: res.items,
        };
      })
    );

    if (seq !== reqSeq) return;

    const readyShelves: LibraryShelf[] = [];
    for (const entry of shelfResults) {
      if (entry.status === 'fulfilled' && entry.value.items.length > 0) {
        readyShelves.push(entry.value);
      }
    }
    libraryShelves.value = readyShelves;
  } finally {
    if (seq === reqSeq) {
      loading.value = false;
    }
  }
}

function handleCardSelect(item: EmbyItem): void {
  if (item.Type === 'Episode' && item.SeriesId) {
    openItemDetail(item.SeriesId);
    return;
  }
  openItemDetail(item.Id);
}

function handleQuickPlay(item: EmbyItem): void {
  if (item.Type === 'Series' || item.Type === 'BoxSet') {
    openItemDetail(item.Id);
    return;
  }
  openBuiltInPlayer(item);
}

watch([activeProfileId, lineRevision], () => {
  void loadHomeData();
});

onMounted(() => {
  void loadHomeData();
});

onBeforeUnmount(() => {
  reqSeq += 1;
  shelfElements.clear();
});
</script>

<template>
  <div class="mx-auto max-w-[1440px] space-y-8 px-5 pb-10 pt-2 sm:px-7">
    <!-- Connection Error Banner -->
    <div
      v-if="loadError"
      class="cinema-surface flex flex-col items-start justify-between gap-4 rounded-[14px] border-[#E5484D]/25 p-5 sm:flex-row sm:items-center"
    >
      <div>
        <h3 class="text-[15px] font-semibold text-[#EEF0F5]">当前观影线路暂时连不上</h3>
        <p class="mt-1 text-xs text-[#9AA1B2]">{{ loadError }}</p>
      </div>
      <div class="flex flex-wrap gap-2.5">
        <button
          type="button"
          class="gold-btn flex items-center gap-1.5 rounded-[10px] px-4 py-2 text-xs"
          @click="showLineModal = true"
        >
          <Radio class="h-3.5 w-3.5" />
          <span>切换线路</span>
        </button>
        <button
          type="button"
          class="ghost-btn flex items-center gap-1.5 rounded-[10px] px-4 py-2 text-xs"
          @click="loadHomeData"
        >
          <RefreshCw class="h-3.5 w-3.5" />
          <span>重试加载</span>
        </button>
      </div>
    </div>

    <!-- 5-Slide Auto-Rotating Cinema Hero Carousel -->
    <HeroCarousel
      v-if="heroItems.length > 0"
      :items="heroItems"
      @play="handleQuickPlay"
      @select="handleCardSelect"
      @favorite-change="handleFavoriteChange"
    />

    <!-- Quiet Loading Skeleton -->
    <div v-if="loading && heroItems.length === 0 && !loadError" class="space-y-6">
      <div class="skeleton-block h-[340px] rounded-[18px] bg-[#12151C] sm:h-[410px]" />
      <div class="grid grid-cols-2 gap-4 sm:grid-cols-4 lg:grid-cols-6">
        <div
          v-for="n in 6"
          :key="n"
          class="skeleton-block aspect-[2/3] rounded-[12px] bg-[#12151C]"
        />
      </div>
    </div>

    <!-- Quick Library Chips -->
    <section v-if="views.length > 0" class="space-y-3">
      <div class="flex items-center justify-between">
        <h2 class="text-[15px] font-semibold text-[#EEF0F5]">媒体片库</h2>
        <button
          type="button"
          class="flex items-center gap-1 text-xs text-[#8C93A4] transition-colors hover:text-[#EEF0F5]"
          @click="navigateTab('library', { id: '', name: '全部片库' })"
        >
          <span>查看全部</span>
          <ChevronRight class="h-3.5 w-3.5" />
        </button>
      </div>

      <div class="flex flex-wrap gap-2">
        <button
          v-for="lib in views"
          :key="lib.Id"
          type="button"
          class="ghost-btn flex items-center gap-2 rounded-[10px] px-3.5 py-2 text-[13px] font-medium"
          @click="navigateTab('library', { id: lib.Id, name: lib.Name })"
        >
          <span class="h-1.5 w-1.5 rounded-full bg-[#E5B869]" />
          <span>{{ lib.Name }}</span>
        </button>
      </div>
    </section>

    <!-- Continue Watching (Resume with remaining minutes & gold progress bar) -->
    <section v-if="resumeItems.length > 0" class="space-y-3.5">
      <div class="flex items-center justify-between gap-3">
        <div class="flex items-baseline gap-2.5">
          <h2 class="text-[16px] font-semibold text-[#EEF0F5]">继续观看</h2>
          <span class="text-xs text-[#7E8597]">自动衔接上次进度</span>
        </div>

        <div class="hidden items-center gap-1.5 sm:flex">
          <button
            type="button"
            class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[8px]"
            aria-label="向左滚动继续观看"
            title="向左滚动"
            @click="scrollShelf('resume', -1)"
          >
            <ChevronLeft class="h-4 w-4" />
          </button>
          <button
            type="button"
            class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[8px]"
            aria-label="向右滚动继续观看"
            title="向右滚动"
            @click="scrollShelf('resume', 1)"
          >
            <ChevronRight class="h-4 w-4" />
          </button>
        </div>
      </div>

      <div
        :ref="(el) => setShelfRef('resume', el)"
        data-tv-row
        class="no-scrollbar flex gap-4 overflow-x-auto pb-1 scroll-smooth"
      >
        <div v-for="item in resumeItems" :key="item.Id" class="w-[260px] shrink-0 sm:w-[292px]">
          <PosterCard
            :item="item"
            landscape
            show-remaining
            @select="handleCardSelect"
            @quick-play="handleQuickPlay"
          />
        </div>
      </div>
    </section>

    <!-- Latest Added Shelf -->
    <section v-if="latestItems.length > 0" class="space-y-3.5">
      <div class="flex items-center justify-between gap-3">
        <div class="flex items-baseline gap-2.5">
          <h2 class="text-[16px] font-semibold text-[#EEF0F5]">最新入库</h2>
          <span class="text-xs text-[#7E8597]">近期新增影片与剧集</span>
        </div>

        <div class="flex items-center gap-2">
          <div class="hidden items-center gap-1.5 sm:flex">
            <button
              type="button"
              class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[8px]"
              aria-label="向左滚动最新入库"
              title="向左滚动"
              @click="scrollShelf('latest', -1)"
            >
              <ChevronLeft class="h-4 w-4" />
            </button>
            <button
              type="button"
              class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[8px]"
              aria-label="向右滚动最新入库"
              title="向右滚动"
              @click="scrollShelf('latest', 1)"
            >
              <ChevronRight class="h-4 w-4" />
            </button>
          </div>

          <button
            type="button"
            class="flex items-center gap-1 text-xs text-[#8C93A4] transition-colors hover:text-[#EEF0F5]"
            @click="navigateTab('library', { id: '', name: '全部片库' })"
          >
            <span>查看更多</span>
            <ChevronRight class="h-3.5 w-3.5" />
          </button>
        </div>
      </div>

      <div
        :ref="(el) => setShelfRef('latest', el)"
        data-tv-row
        class="no-scrollbar flex gap-4 overflow-x-auto pb-1 scroll-smooth"
      >
        <div
          v-for="item in latestItems"
          :key="item.Id"
          class="w-[146px] shrink-0 sm:w-[168px] lg:w-[184px]"
        >
          <PosterCard
            :item="item"
            @select="handleCardSelect"
            @quick-play="handleQuickPlay"
          />
        </div>
      </div>
    </section>

    <!-- Top Rated Shelf -->
    <section v-if="topRatedItems.length > 0" class="space-y-3.5">
      <div class="flex items-center justify-between gap-3">
        <div class="flex items-baseline gap-2.5">
          <h2 class="text-[16px] font-semibold text-[#EEF0F5]">高分精选</h2>
          <span class="text-xs text-[#7E8597]">按观众口碑评分精选</span>
        </div>

        <div class="hidden items-center gap-1.5 sm:flex">
          <button
            type="button"
            class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[8px]"
            aria-label="向左滚动高分精选"
            title="向左滚动"
            @click="scrollShelf('topRated', -1)"
          >
            <ChevronLeft class="h-4 w-4" />
          </button>
          <button
            type="button"
            class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[8px]"
            aria-label="向右滚动高分精选"
            title="向右滚动"
            @click="scrollShelf('topRated', 1)"
          >
            <ChevronRight class="h-4 w-4" />
          </button>
        </div>
      </div>

      <div
        :ref="(el) => setShelfRef('topRated', el)"
        data-tv-row
        class="no-scrollbar flex gap-4 overflow-x-auto pb-1 scroll-smooth"
      >
        <div
          v-for="item in topRatedItems"
          :key="item.Id"
          class="w-[146px] shrink-0 sm:w-[168px] lg:w-[184px]"
        >
          <PosterCard
            :item="item"
            @select="handleCardSelect"
            @quick-play="handleQuickPlay"
          />
        </div>
      </div>
    </section>

    <!-- Collections Shelf (shown when library has collections) -->
    <section v-if="collections.length > 0" class="space-y-3.5">
      <div class="flex items-center justify-between gap-3">
        <div class="flex items-baseline gap-2.5">
          <h2 class="text-[16px] font-semibold text-[#EEF0F5]">精选合集</h2>
          <span class="text-xs text-[#7E8597]">按系列整理的电影专题</span>
        </div>

        <div class="hidden items-center gap-1.5 sm:flex">
          <button
            type="button"
            class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[8px]"
            aria-label="向左滚动精选合集"
            title="向左滚动"
            @click="scrollShelf('collections', -1)"
          >
            <ChevronLeft class="h-4 w-4" />
          </button>
          <button
            type="button"
            class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[8px]"
            aria-label="向右滚动精选合集"
            title="向右滚动"
            @click="scrollShelf('collections', 1)"
          >
            <ChevronRight class="h-4 w-4" />
          </button>
        </div>
      </div>

      <div
        :ref="(el) => setShelfRef('collections', el)"
        data-tv-row
        class="no-scrollbar flex gap-4 overflow-x-auto pb-1 scroll-smooth"
      >
        <div
          v-for="col in collections"
          :key="col.Id"
          class="w-[146px] shrink-0 sm:w-[168px] lg:w-[184px]"
        >
          <PosterCard
            :item="col"
            @select="handleCardSelect"
            @quick-play="handleQuickPlay"
          />
        </div>
      </div>
    </section>

    <!-- Per-Library Horizontal Shelves -->
    <section v-for="shelf in libraryShelves" :key="shelf.id" class="space-y-3.5">
      <div class="flex items-center justify-between gap-3">
        <div class="flex items-baseline gap-2.5">
          <h2 class="text-[16px] font-semibold text-[#EEF0F5]">{{ shelf.name }}</h2>
          <span class="text-xs text-[#7E8597]">最近更新</span>
        </div>

        <div class="flex items-center gap-2">
          <div class="hidden items-center gap-1.5 sm:flex">
            <button
              type="button"
              class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[8px]"
              :aria-label="`向左滚动${shelf.name}`"
              title="向左滚动"
              @click="scrollShelf(`lib_${shelf.id}`, -1)"
            >
              <ChevronLeft class="h-4 w-4" />
            </button>
            <button
              type="button"
              class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[8px]"
              :aria-label="`向右滚动${shelf.name}`"
              title="向右滚动"
              @click="scrollShelf(`lib_${shelf.id}`, 1)"
            >
              <ChevronRight class="h-4 w-4" />
            </button>
          </div>

          <button
            type="button"
            class="flex items-center gap-1 text-xs text-[#8C93A4] transition-colors hover:text-[#EEF0F5]"
            @click="navigateTab('library', { id: shelf.id, name: shelf.name })"
          >
            <span>进入片库</span>
            <ChevronRight class="h-3.5 w-3.5" />
          </button>
        </div>
      </div>

      <div
        :ref="(el) => setShelfRef(`lib_${shelf.id}`, el)"
        data-tv-row
        class="no-scrollbar flex gap-4 overflow-x-auto pb-1 scroll-smooth"
      >
        <div
          v-for="item in shelf.items"
          :key="item.Id"
          class="w-[146px] shrink-0 sm:w-[168px] lg:w-[184px]"
        >
          <PosterCard
            :item="item"
            @select="handleCardSelect"
            @quick-play="handleQuickPlay"
          />
        </div>
      </div>
    </section>

    <!-- Empty State -->
    <div
      v-if="
        !loading &&
        !loadError &&
        latestItems.length === 0 &&
        resumeItems.length === 0 &&
        topRatedItems.length === 0 &&
        collections.length === 0
      "
      class="cinema-surface rounded-[14px] p-10 text-center"
    >
      <Film class="mx-auto h-9 w-9 text-[#6F7687]" :stroke-width="1.5" />
      <h3 class="mt-3 text-[15px] font-medium text-[#EEF0F5]">影库里还没有影片</h3>
      <p class="mt-1 text-xs text-[#8C93A4]">请先在服务端入库影片，然后点击下方刷新</p>
      <button
        type="button"
        class="gold-btn mt-5 inline-flex items-center gap-1.5 rounded-[10px] px-5 py-2 text-xs"
        @click="loadHomeData"
      >
        <RefreshCw class="h-3.5 w-3.5" />
        <span>刷新影库</span>
      </button>
    </div>
  </div>
</template>
