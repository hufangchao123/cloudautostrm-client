<script setup lang="ts">
import {
  computed,
  onBeforeUnmount,
  onMounted,
  reactive,
  ref,
  watch,
  type Component,
  type ComponentPublicInstance,
} from 'vue';
import {
  ChevronLeft,
  ChevronRight,
  Clapperboard,
  Compass,
  Film,
  Layers,
  Music,
  Radio,
  RefreshCw,
  Sparkles,
  Tv,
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
import { fetchResumeItems, fetchUserViews, getItemBackdropUrl } from '@/services/emby';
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
const activeHeroItem = ref<EmbyItem | null>(null);
const brokenAmbientIds = reactive<Record<string, boolean>>({});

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

const effectiveAmbientId = computed<string>(
  () => activeHeroItem.value?.Id || heroItems.value[0]?.Id || ''
);

const hasTopHeroStage = computed<boolean>(
  () => heroItems.value.length > 0 || (loading.value && !loadError.value)
);

function ambientUrlFor(item: EmbyItem): string {
  const ctx = authContext.value;
  if (!ctx) return '';
  return getItemBackdropUrl(ctx, item, 640);
}

function handleActiveHeroChange(item: EmbyItem | null): void {
  activeHeroItem.value = item;
}

function iconForLibrary(lib: EmbyItem): Component {
  const ct = String(lib.CollectionType || '').toLowerCase();
  const name = String(lib.Name || '');

  if (/动漫|动画|番剧|二次元|anime/i.test(name)) return Sparkles;
  if (/纪录|记录|自然|地理|科普|doc/i.test(name)) return Compass;
  if (ct === 'boxsets' || /合集|专题|系列|collection|boxset/i.test(name)) return Layers;
  if (ct === 'music' || /音乐|演唱会|mv|music/i.test(name)) return Music;
  if (ct === 'tvshows' || /剧|综艺|连续剧|series|show|drama/i.test(name)) return Tv;
  if (ct === 'movies' || /电影|影片|影院|4k|蓝光|movie|film/i.test(name)) return Film;
  return Clapperboard;
}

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
  const step = Math.max(300, Math.round(el.clientWidth * 0.8));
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

watch(heroItems, (list) => {
  if (list.length === 0) {
    activeHeroItem.value = null;
  } else if (!activeHeroItem.value || !list.some((item) => item.Id === activeHeroItem.value?.Id)) {
    activeHeroItem.value = list[0];
  }
});

watch([activeProfileId, lineRevision], () => {
  for (const key of Object.keys(brokenAmbientIds)) {
    delete brokenAmbientIds[key];
  }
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
  <div class="relative isolate min-h-full pb-10">
    <!-- Ambient Poster Color Bleed (soft crossfading echo behind top glass UI) -->
    <div
      v-if="heroItems.length > 0"
      aria-hidden="true"
      class="ambient-bleed-wrap pointer-events-none absolute inset-x-0 -top-14 z-0 h-[560px] overflow-hidden sm:h-[620px] md:h-[640px]"
    >
      <template v-for="slide in heroItems" :key="`amb-${slide.Id}`">
        <img
          v-if="ambientUrlFor(slide) && !brokenAmbientIds[slide.Id]"
          :src="ambientUrlFor(slide)"
          alt=""
          decoding="async"
          class="ambient-bleed-img absolute inset-0 h-full w-full scale-125 object-cover object-center blur-[72px] saturate-150 transition-opacity duration-1000 ease-out"
          :class="slide.Id === effectiveAmbientId ? 'ambient-bleed-active' : 'opacity-0'"
          @error="brokenAmbientIds[slide.Id] = true"
        />
      </template>
    </div>

    <!-- Full-Bleed Mobile / Framed Desktop Hero Stage -->
    <div
      v-if="hasTopHeroStage"
      class="relative z-10 md:mx-auto md:max-w-[1440px] md:px-7 md:pt-3"
    >
      <HeroCarousel
        v-if="heroItems.length > 0"
        :items="heroItems"
        @play="handleQuickPlay"
        @select="handleCardSelect"
        @favorite-change="handleFavoriteChange"
        @active-item-change="handleActiveHeroChange"
      />

      <!-- Quiet Loading Skeleton matching Full-Bleed Hero Geometry -->
      <div
        v-else-if="loading && !loadError"
        class="skeleton-block h-[470px] w-full rounded-b-[28px] bg-[#12151C] sm:h-[500px] md:h-[440px] md:rounded-[28px]"
      />
    </div>

    <!-- Primary Content Container -->
    <div
      class="relative z-10 mx-auto max-w-[1440px] space-y-7 px-4 sm:px-6 md:space-y-8 md:px-7"
      :class="
        hasTopHeroStage
          ? 'pt-6 md:pt-7'
          : 'pt-[calc(4.75rem+env(safe-area-inset-top))] md:pt-4'
      "
    >
      <!-- Connection Error Banner -->
      <div
        v-if="loadError"
        class="cinema-surface flex flex-col items-start justify-between gap-4 rounded-[18px] border-[#E5484D]/25 p-5 sm:flex-row sm:items-center"
      >
        <div>
          <h3 class="text-[15px] font-semibold text-[#EEF0F5]">当前观影线路暂时连不上</h3>
          <p class="mt-1 text-xs text-[#9AA1B2]">{{ loadError }}</p>
        </div>
        <div class="flex flex-wrap gap-2.5">
          <button
            type="button"
            class="gold-btn flex items-center gap-1.5 rounded-[12px] px-4 py-2 text-xs"
            @click="showLineModal = true"
          >
            <Radio class="h-3.5 w-3.5" />
            <span>切换线路</span>
          </button>
          <button
            type="button"
            class="ghost-btn flex items-center gap-1.5 rounded-[12px] px-4 py-2 text-xs"
            @click="loadHomeData"
          >
            <RefreshCw class="h-3.5 w-3.5" />
            <span>重试加载</span>
          </button>
        </div>
      </div>

      <!-- Quiet Loading Poster Row Skeleton -->
      <div
        v-if="loading && heroItems.length === 0 && !loadError"
        class="grid grid-cols-2 gap-4 sm:grid-cols-4 lg:grid-cols-6"
      >
        <div
          v-for="n in 6"
          :key="n"
          class="skeleton-block aspect-[2/3] rounded-[16px] bg-[#12151C]"
        />
      </div>

      <!-- Single-Row Horizontal Scrollable Glass Category Strip (媒体片库) -->
      <section v-if="views.length > 0" class="space-y-3">
        <div class="flex items-center justify-between gap-3">
          <div class="flex items-baseline gap-2.5">
            <h2 class="text-[16px] font-semibold text-[#EEF0F5]">媒体片库</h2>
            <span class="text-xs text-[#7E8597] tabular-nums">{{ views.length }} 个分类</span>
          </div>

          <div class="flex items-center gap-2">
            <div v-if="views.length > 4" class="hidden items-center gap-1.5 sm:flex">
              <button
                type="button"
                class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[9px]"
                aria-label="向左滚动媒体片库"
                title="向左滚动"
                @click="scrollShelf('libraries', -1)"
              >
                <ChevronLeft class="h-4 w-4" />
              </button>
              <button
                type="button"
                class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[9px]"
                aria-label="向右滚动媒体片库"
                title="向右滚动"
                @click="scrollShelf('libraries', 1)"
              >
                <ChevronRight class="h-4 w-4" />
              </button>
            </div>

            <button
              type="button"
              class="flex items-center gap-0.5 text-xs font-medium text-[#8C93A4] transition-colors hover:text-[#EEF0F5]"
              @click="navigateTab('library', { id: '', name: '全部片库' })"
            >
              <span>查看全部</span>
              <ChevronRight class="h-3.5 w-3.5" />
            </button>
          </div>
        </div>

        <div
          :ref="(el) => setShelfRef('libraries', el)"
          data-tv-row
          class="no-scrollbar -mx-4 flex flex-nowrap gap-2.5 overflow-x-auto px-4 pb-1 scroll-smooth sm:-mx-6 sm:px-6 md:mx-0 md:px-0"
        >
          <button
            v-for="lib in views"
            :key="lib.Id"
            type="button"
            class="library-glass-pill group flex shrink-0 items-center gap-2.5 whitespace-nowrap rounded-[16px] px-3.5 py-2.5 text-[13px] font-medium transition-all duration-200 hover:-translate-y-[1px] active:scale-[0.97]"
            @click="navigateTab('library', { id: lib.Id, name: lib.Name })"
          >
            <span
              class="library-pill-icon flex h-7 w-7 shrink-0 items-center justify-center rounded-[10px] transition-colors duration-200"
            >
              <component :is="iconForLibrary(lib)" class="h-3.5 w-3.5" :stroke-width="1.9" />
            </span>
            <span class="library-pill-label whitespace-nowrap">{{ lib.Name }}</span>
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
              class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[9px]"
              aria-label="向左滚动继续观看"
              title="向左滚动"
              @click="scrollShelf('resume', -1)"
            >
              <ChevronLeft class="h-4 w-4" />
            </button>
            <button
              type="button"
              class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[9px]"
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
          class="no-scrollbar -mx-4 flex gap-3.5 overflow-x-auto px-4 pb-1 scroll-smooth sm:-mx-6 sm:gap-4 sm:px-6 md:mx-0 md:px-0"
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
                class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[9px]"
                aria-label="向左滚动最新入库"
                title="向左滚动"
                @click="scrollShelf('latest', -1)"
              >
                <ChevronLeft class="h-4 w-4" />
              </button>
              <button
                type="button"
                class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[9px]"
                aria-label="向右滚动最新入库"
                title="向右滚动"
                @click="scrollShelf('latest', 1)"
              >
                <ChevronRight class="h-4 w-4" />
              </button>
            </div>

            <button
              type="button"
              class="flex items-center gap-0.5 text-xs font-medium text-[#8C93A4] transition-colors hover:text-[#EEF0F5]"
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
          class="no-scrollbar -mx-4 flex gap-3.5 overflow-x-auto px-4 pb-1 scroll-smooth sm:-mx-6 sm:gap-4 sm:px-6 md:mx-0 md:px-0"
        >
          <div
            v-for="item in latestItems"
            :key="item.Id"
            class="w-[144px] shrink-0 sm:w-[168px] lg:w-[184px]"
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
              class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[9px]"
              aria-label="向左滚动高分精选"
              title="向左滚动"
              @click="scrollShelf('topRated', -1)"
            >
              <ChevronLeft class="h-4 w-4" />
            </button>
            <button
              type="button"
              class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[9px]"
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
          class="no-scrollbar -mx-4 flex gap-3.5 overflow-x-auto px-4 pb-1 scroll-smooth sm:-mx-6 sm:gap-4 sm:px-6 md:mx-0 md:px-0"
        >
          <div
            v-for="item in topRatedItems"
            :key="item.Id"
            class="w-[144px] shrink-0 sm:w-[168px] lg:w-[184px]"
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
              class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[9px]"
              aria-label="向左滚动精选合集"
              title="向左滚动"
              @click="scrollShelf('collections', -1)"
            >
              <ChevronLeft class="h-4 w-4" />
            </button>
            <button
              type="button"
              class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[9px]"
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
          class="no-scrollbar -mx-4 flex gap-3.5 overflow-x-auto px-4 pb-1 scroll-smooth sm:-mx-6 sm:gap-4 sm:px-6 md:mx-0 md:px-0"
        >
          <div
            v-for="col in collections"
            :key="col.Id"
            class="w-[144px] shrink-0 sm:w-[168px] lg:w-[184px]"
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
                class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[9px]"
                :aria-label="`向左滚动${shelf.name}`"
                title="向左滚动"
                @click="scrollShelf(`lib_${shelf.id}`, -1)"
              >
                <ChevronLeft class="h-4 w-4" />
              </button>
              <button
                type="button"
                class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[9px]"
                :aria-label="`向右滚动${shelf.name}`"
                title="向右滚动"
                @click="scrollShelf(`lib_${shelf.id}`, 1)"
              >
                <ChevronRight class="h-4 w-4" />
              </button>
            </div>

            <button
              type="button"
              class="flex items-center gap-0.5 text-xs font-medium text-[#8C93A4] transition-colors hover:text-[#EEF0F5]"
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
          class="no-scrollbar -mx-4 flex gap-3.5 overflow-x-auto px-4 pb-1 scroll-smooth sm:-mx-6 sm:gap-4 sm:px-6 md:mx-0 md:px-0"
        >
          <div
            v-for="item in shelf.items"
            :key="item.Id"
            class="w-[144px] shrink-0 sm:w-[168px] lg:w-[184px]"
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
        class="cinema-surface rounded-[20px] p-10 text-center"
      >
        <Film class="mx-auto h-9 w-9 text-[#6F7687]" :stroke-width="1.5" />
        <h3 class="mt-3 text-[15px] font-medium text-[#EEF0F5]">影库里还没有影片</h3>
        <p class="mt-1 text-xs text-[#8C93A4]">请先在服务端入库影片，然后点击下方刷新</p>
        <button
          type="button"
          class="gold-btn mt-5 inline-flex items-center gap-1.5 rounded-[12px] px-5 py-2 text-xs"
          @click="loadHomeData"
        >
          <RefreshCw class="h-3.5 w-3.5" />
          <span>刷新影库</span>
        </button>
      </div>
    </div>
  </div>
</template>

<style scoped>
/* Ambient Poster Color Bleed */
.ambient-bleed-wrap {
  -webkit-mask-image: linear-gradient(
    to bottom,
    rgba(0, 0, 0, 1) 0%,
    rgba(0, 0, 0, 0.85) 48%,
    rgba(0, 0, 0, 0.25) 78%,
    rgba(0, 0, 0, 0) 100%
  );
  mask-image: linear-gradient(
    to bottom,
    rgba(0, 0, 0, 1) 0%,
    rgba(0, 0, 0, 0.85) 48%,
    rgba(0, 0, 0, 0.25) 78%,
    rgba(0, 0, 0, 0) 100%
  );
}

.ambient-bleed-active {
  opacity: 0.3;
}

:global(html.light) .ambient-bleed-active {
  opacity: 0.25;
}

/* Frosted Glass Category Pills */
.library-glass-pill {
  background: linear-gradient(
    180deg,
    rgba(255, 255, 255, 0.085) 0%,
    rgba(255, 255, 255, 0.04) 100%
  );
  backdrop-filter: blur(18px) saturate(150%);
  -webkit-backdrop-filter: blur(18px) saturate(150%);
  border: 1px solid rgba(255, 255, 255, 0.12);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.18),
    0 8px 20px -12px rgba(0, 0, 0, 0.52);
}

.library-glass-pill:hover {
  background: linear-gradient(
    180deg,
    rgba(255, 255, 255, 0.13) 0%,
    rgba(255, 255, 255, 0.065) 100%
  );
  border-color: rgba(229, 184, 105, 0.42);
}

.library-glass-pill:focus-visible {
  outline: 2px solid #e5b869;
  outline-offset: 2px;
}

.library-pill-icon {
  background: rgba(229, 184, 105, 0.14);
  border: 1px solid rgba(229, 184, 105, 0.22);
  color: #e5b869;
}

.library-glass-pill:hover .library-pill-icon {
  background: rgba(229, 184, 105, 0.22);
  border-color: rgba(229, 184, 105, 0.38);
}

.library-pill-label {
  color: #eef0f5;
}

:global(html.light) .library-glass-pill {
  background: linear-gradient(
    180deg,
    rgba(255, 255, 255, 0.72) 0%,
    rgba(255, 255, 255, 0.52) 100%
  );
  backdrop-filter: blur(18px) saturate(170%);
  -webkit-backdrop-filter: blur(18px) saturate(170%);
  border: 1px solid rgba(255, 255, 255, 0.8);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.95),
    0 6px 18px -8px rgba(28, 25, 23, 0.14),
    0 0 0 1px rgba(28, 25, 23, 0.06);
}

:global(html.light) .library-glass-pill:hover {
  background: linear-gradient(
    180deg,
    rgba(255, 255, 255, 0.88) 0%,
    rgba(255, 255, 255, 0.7) 100%
  );
  border-color: rgba(200, 147, 58, 0.52);
}

:global(html.light) .library-pill-icon {
  background: rgba(200, 147, 58, 0.14);
  border: 1px solid rgba(200, 147, 58, 0.24);
  color: #a6721c;
}

:global(html.light) .library-glass-pill:hover .library-pill-icon {
  background: rgba(200, 147, 58, 0.22);
  border-color: rgba(200, 147, 58, 0.42);
}

:global(html.light) .library-pill-label {
  color: #1c1917;
}
</style>
