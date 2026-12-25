<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue';
import {
  ChevronRight,
  Film,
  Info,
  Play,
  Radio,
  RefreshCw,
  Star,
} from 'lucide-vue-next';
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
import {
  fetchLatestItems,
  fetchResumeItems,
  fetchTopRatedItems,
  fetchUserViews,
  formatRuntimeTicks,
  getItemBackdropUrl,
} from '@/services/emby';
import type { EmbyItem } from '@/types/media';

const loading = ref(true);
const loadError = ref('');
const views = ref<EmbyItem[]>([]);
const resumeItems = ref<EmbyItem[]>([]);
const latestItems = ref<EmbyItem[]>([]);
const topRatedItems = ref<EmbyItem[]>([]);

let reqSeq = 0;

const heroItem = computed<EmbyItem | null>(() => {
  return topRatedItems.value[0] || latestItems.value[0] || resumeItems.value[0] || null;
});

const heroBackdrop = computed(() => {
  const ctx = authContext.value;
  if (!ctx || !heroItem.value) return '';
  return getItemBackdropUrl(ctx, heroItem.value, 1440);
});

async function loadHomeData(): Promise<void> {
  const ctx = authContext.value;
  if (!ctx) return;

  const seq = ++reqSeq;
  loading.value = true;
  loadError.value = '';

  try {
    const [viewsRes, resumeRes, latestRes, topRes] = await Promise.allSettled([
      fetchUserViews(ctx),
      fetchResumeItems(ctx, 14),
      fetchLatestItems(ctx, 18),
      fetchTopRatedItems(ctx, 18),
    ]);

    if (seq !== reqSeq) return;

    views.value = viewsRes.status === 'fulfilled' ? viewsRes.value : [];
    resumeItems.value = resumeRes.status === 'fulfilled' ? resumeRes.value : [];
    latestItems.value = latestRes.status === 'fulfilled' ? latestRes.value : [];
    topRatedItems.value = topRes.status === 'fulfilled' ? topRes.value : [];

    const allFailed =
      viewsRes.status === 'rejected' &&
      resumeRes.status === 'rejected' &&
      latestRes.status === 'rejected' &&
      topRes.status === 'rejected';

    if (allFailed) {
      const reason = latestRes.reason instanceof Error ? latestRes.reason.message : '当前线路连接失败';
      loadError.value = reason;
    }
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
  if (item.Type === 'Series') {
    openItemDetail(item.Id);
    return;
  }
  openBuiltInPlayer(item);
}

watch([activeProfileId, lineRevision], () => {
  loadHomeData();
});

onMounted(() => {
  loadHomeData();
});
</script>

<template>
  <div class="mx-auto max-w-[1440px] space-y-8 px-5 pb-8 pt-2 sm:px-7">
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

    <!-- Full-Bleed Cinema Hero Banner -->
    <section
      v-if="heroItem"
      class="relative overflow-hidden rounded-[16px] border border-white/[0.07] bg-[#12151C]"
    >
      <div class="relative flex min-h-[300px] items-end sm:min-h-[380px]">
        <img
          v-if="heroBackdrop"
          :src="heroBackdrop"
          :alt="heroItem.Name"
          class="absolute inset-0 h-full w-full object-cover object-center opacity-60"
        />
        <div
          class="absolute inset-0 bg-gradient-to-r from-[#0A0C10] via-[#0A0C10]/82 to-[#0A0C10]/15"
        />
        <div
          class="absolute inset-0 bg-gradient-to-t from-[#0A0C10] via-[#0A0C10]/20 to-transparent"
        />

        <div class="relative z-10 max-w-2xl p-6 sm:p-9">
          <div class="flex flex-wrap items-center gap-2.5 text-xs text-[#C8CDD8]">
            <span
              v-if="heroItem.CommunityRating"
              class="inline-flex items-center gap-1 font-medium text-[#E5B869] tabular-nums"
            >
              <Star class="h-3.5 w-3.5 fill-[#E5B869] text-[#E5B869]" />
              {{ heroItem.CommunityRating.toFixed(1) }}
            </span>
            <span v-if="heroItem.ProductionYear" class="tabular-nums">
              {{ heroItem.ProductionYear }}
            </span>
            <span v-if="heroItem.RunTimeTicks" class="text-[#9AA1B2]">
              {{ formatRuntimeTicks(heroItem.RunTimeTicks) }}
            </span>
            <span
              v-for="genre in (heroItem.Genres || []).slice(0, 3)"
              :key="genre"
              class="text-[#9AA1B2]"
            >
              · {{ genre }}
            </span>
          </div>

          <h1 class="mt-2.5 text-2xl font-bold tracking-tight text-[#EEF0F5] sm:text-4xl">
            {{ heroItem.Name }}
          </h1>
          <p v-if="heroItem.Overview" class="mt-3 line-clamp-2 max-w-xl text-sm leading-relaxed text-[#B6BCCB]">
            {{ heroItem.Overview }}
          </p>

          <div class="mt-6 flex flex-wrap items-center gap-3">
            <button
              type="button"
              class="gold-btn flex h-10 items-center gap-2 rounded-[10px] px-5 text-sm"
              @click="handleQuickPlay(heroItem)"
            >
              <Play class="h-4 w-4 fill-current" />
              <span>{{ heroItem.Type === 'Series' ? '选集播放' : '立即播放' }}</span>
            </button>
            <button
              type="button"
              class="ghost-btn flex h-10 items-center gap-2 rounded-[10px] px-4 text-sm"
              @click="handleCardSelect(heroItem)"
            >
              <Info class="h-4 w-4" />
              <span>影片详情</span>
            </button>
          </div>
        </div>
      </div>
    </section>

    <!-- Quiet Loading Skeleton -->
    <div v-if="loading && !heroItem && !loadError" class="space-y-6">
      <div class="h-80 rounded-[16px] bg-[#12151C]" />
      <div class="grid grid-cols-2 gap-4 sm:grid-cols-4 lg:grid-cols-6">
        <div v-for="n in 6" :key="n" class="aspect-[2/3] rounded-[12px] bg-[#12151C]" />
      </div>
    </div>

    <!-- Media Library Shelf -->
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

    <!-- Continue Watching (Resume) -->
    <section v-if="resumeItems.length > 0" class="space-y-3.5">
      <div class="flex items-baseline justify-between">
        <h2 class="text-[16px] font-semibold text-[#EEF0F5]">继续观看</h2>
        <span class="text-xs text-[#7E8597]">自动衔接上次进度</span>
      </div>

      <div class="no-scrollbar flex gap-4 overflow-x-auto pb-1">
        <div v-for="item in resumeItems" :key="item.Id" class="w-[260px] shrink-0 sm:w-[292px]">
          <PosterCard
            :item="item"
            landscape
            @select="handleCardSelect"
            @quick-play="handleQuickPlay"
          />
        </div>
      </div>
    </section>

    <!-- Latest Added -->
    <section v-if="latestItems.length > 0" class="space-y-3.5">
      <div class="flex items-baseline justify-between">
        <h2 class="text-[16px] font-semibold text-[#EEF0F5]">最新入库</h2>
        <button
          type="button"
          class="flex items-center gap-1 text-xs text-[#8C93A4] transition-colors hover:text-[#EEF0F5]"
          @click="navigateTab('library', { id: '', name: '全部片库' })"
        >
          <span>查看更多</span>
          <ChevronRight class="h-3.5 w-3.5" />
        </button>
      </div>

      <div class="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6">
        <PosterCard
          v-for="item in latestItems"
          :key="item.Id"
          :item="item"
          @select="handleCardSelect"
          @quick-play="handleQuickPlay"
        />
      </div>
    </section>

    <!-- Top Rated Virtual Chart -->
    <section v-if="topRatedItems.length > 0" class="space-y-3.5">
      <div class="flex items-baseline justify-between">
        <h2 class="text-[16px] font-semibold text-[#EEF0F5]">高分精选榜</h2>
        <span class="text-xs text-[#7E8597]">按社区评分排序</span>
      </div>

      <div class="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6">
        <PosterCard
          v-for="item in topRatedItems"
          :key="item.Id"
          :item="item"
          @select="handleCardSelect"
          @quick-play="handleQuickPlay"
        />
      </div>
    </section>

    <!-- Empty State -->
    <div
      v-if="!loading && !loadError && latestItems.length === 0 && resumeItems.length === 0 && topRatedItems.length === 0"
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
