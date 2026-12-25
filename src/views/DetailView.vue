<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue';
import {
  ArrowLeft,
  Clock,
  Copy,
  ExternalLink,
  Film,
  Layers,
  Play,
  Star,
  Subtitles,
  Volume2,
} from 'lucide-vue-next';
import EpisodeCard from '@/components/EpisodeCard.vue';
import {
  authContext,
  closeItemDetail,
  copyPlaybackDirectLink,
  detailItemId,
  lineRevision,
  openBuiltInPlayer,
  playWithExternalPlayer,
} from '@/stores/appState';
import {
  fetchItemDetail,
  fetchSeasonEpisodes,
  fetchSeriesSeasons,
  formatBytes,
  formatProgressPercent,
  formatRuntimeTicks,
  getItemBackdropUrl,
  getItemPosterUrl,
} from '@/services/emby';
import type { EmbyItem, EmbyMediaSource, EmbyMediaStream } from '@/types/media';

const loading = ref(true);
const errorText = ref('');
const item = ref<EmbyItem | null>(null);
const seasons = ref<EmbyItem[]>([]);
const selectedSeasonId = ref<string>('');
const episodes = ref<EmbyItem[]>([]);
const episodesLoading = ref(false);
const selectedSourceId = ref<string>('');

let detailSeq = 0;
let episodeSeq = 0;

const backdropUrl = computed(() => {
  const ctx = authContext.value;
  if (!ctx || !item.value) return '';
  return getItemBackdropUrl(ctx, item.value, 1440);
});

const posterUrl = computed(() => {
  const ctx = authContext.value;
  if (!ctx || !item.value) return '';
  return getItemPosterUrl(ctx, item.value, 480);
});

const mediaSources = computed<EmbyMediaSource[]>(() => item.value?.MediaSources || []);

const activeSource = computed<EmbyMediaSource | null>(() => {
  if (!mediaSources.value.length) return null;
  return mediaSources.value.find((s) => s.Id === selectedSourceId.value) || mediaSources.value[0];
});

const videoStreams = computed<EmbyMediaStream[]>(() =>
  (activeSource.value?.MediaStreams || []).filter((s) => s.Type === 'Video')
);
const audioStreams = computed<EmbyMediaStream[]>(() =>
  (activeSource.value?.MediaStreams || []).filter((s) => s.Type === 'Audio')
);
const subtitleStreams = computed<EmbyMediaStream[]>(() =>
  (activeSource.value?.MediaStreams || []).filter((s) => s.Type === 'Subtitle')
);

const nextEpisodeToPlay = computed<EmbyItem | null>(() => {
  if (!episodes.value.length) return null;
  const inProgress = episodes.value.find((e) => {
    const p = formatProgressPercent(e);
    return p > 1 && p < 95;
  });
  if (inProgress) return inProgress;
  const unwatched = episodes.value.find((e) => !e.UserData?.Played);
  return unwatched || episodes.value[0];
});

const actors = computed(() =>
  (item.value?.People || []).filter((p) => p.Type === 'Actor').slice(0, 8)
);

async function loadDetail(): Promise<void> {
  const ctx = authContext.value;
  const id = detailItemId.value;
  if (!ctx || !id) return;

  const seq = ++detailSeq;
  loading.value = true;
  errorText.value = '';
  seasons.value = [];
  episodes.value = [];

  try {
    const detail = await fetchItemDetail(ctx, id);
    if (seq !== detailSeq) return;
    item.value = detail;
    selectedSourceId.value = detail.MediaSources?.[0]?.Id || '';

    if (detail.Type === 'Series') {
      const seasonList = await fetchSeriesSeasons(ctx, detail.Id);
      if (seq !== detailSeq) return;
      seasons.value = seasonList;
      if (seasonList.length > 0) {
        selectedSeasonId.value = seasonList[0].Id;
        await loadEpisodes(detail.Id, seasonList[0].Id);
      } else {
        await loadEpisodes(detail.Id);
      }
    }
  } catch (err) {
    if (seq !== detailSeq) return;
    errorText.value = err instanceof Error ? err.message : '加载影片详情失败';
  } finally {
    if (seq === detailSeq) {
      loading.value = false;
    }
  }
}

async function loadEpisodes(seriesId: string, seasonId?: string): Promise<void> {
  const ctx = authContext.value;
  if (!ctx) return;
  const seq = ++episodeSeq;
  episodesLoading.value = true;
  try {
    const list = await fetchSeasonEpisodes(ctx, seriesId, seasonId);
    if (seq !== episodeSeq) return;
    episodes.value = list;
  } finally {
    if (seq === episodeSeq) {
      episodesLoading.value = false;
    }
  }
}

function handleSwitchSeason(seasonId: string): void {
  if (!item.value || selectedSeasonId.value === seasonId) return;
  selectedSeasonId.value = seasonId;
  loadEpisodes(item.value.Id, seasonId);
}

function handlePrimaryPlay(): void {
  if (!item.value) return;
  if (item.value.Type === 'Series') {
    if (nextEpisodeToPlay.value) {
      openBuiltInPlayer(nextEpisodeToPlay.value);
    }
    return;
  }
  openBuiltInPlayer(item.value, selectedSourceId.value || undefined);
}

function handlePrimaryExternalPlay(): void {
  if (!item.value) return;
  if (item.value.Type === 'Series') {
    if (nextEpisodeToPlay.value) {
      playWithExternalPlayer(nextEpisodeToPlay.value);
    }
    return;
  }
  playWithExternalPlayer(item.value, { mediaSourceId: selectedSourceId.value || undefined });
}

function handleCopyLink(): void {
  if (!item.value) return;
  const target = item.value.Type === 'Series' ? nextEpisodeToPlay.value : item.value;
  if (!target) return;
  copyPlaybackDirectLink(target, {
    mediaSourceId: item.value.Type === 'Series' ? undefined : selectedSourceId.value || undefined,
  });
}

function describeResolution(stream?: EmbyMediaStream): string {
  if (!stream?.Height) return stream?.Codec?.toUpperCase() || '';
  const tag =
    stream.Height >= 2000
      ? '4K 超清'
      : stream.Height >= 1000
        ? '1080P 高清'
        : stream.Height >= 700
          ? '720P'
          : `${stream.Height}P`;
  return stream.Codec ? `${tag} · ${stream.Codec.toUpperCase()}` : tag;
}

watch([detailItemId, lineRevision], () => {
  loadDetail();
});

onMounted(() => {
  loadDetail();
});
</script>

<template>
  <div class="relative min-h-full pb-12">
    <!-- Backdrop Header -->
    <div class="relative overflow-hidden">
      <div v-if="backdropUrl" class="absolute inset-0">
        <img :src="backdropUrl" :alt="item?.Name" class="h-full w-full object-cover opacity-35" />
        <div class="absolute inset-0 bg-gradient-to-b from-[#0A0C10]/55 via-[#0A0C10]/85 to-[#0A0C10]" />
      </div>

      <div class="relative z-10 mx-auto max-w-[1360px] px-5 pt-2 sm:px-7">
        <button
          type="button"
          class="ghost-btn inline-flex items-center gap-1.5 rounded-[9px] px-3 py-1.5 text-xs font-medium"
          @click="closeItemDetail"
        >
          <ArrowLeft class="h-3.5 w-3.5" />
          <span>返回</span>
        </button>

        <div v-if="loading" class="mt-6 flex flex-col gap-6 sm:flex-row">
          <div class="h-72 w-48 shrink-0 rounded-[12px] bg-[#12151C]" />
          <div class="flex-1 space-y-4">
            <div class="h-9 w-2/3 rounded-[10px] bg-[#12151C]" />
            <div class="h-24 w-full rounded-[10px] bg-[#12151C]" />
          </div>
        </div>

        <div v-else-if="errorText" class="cinema-surface mt-6 rounded-[14px] p-8 text-center">
          <p class="text-sm text-[#FAD4D6]">{{ errorText }}</p>
        </div>

        <div v-else-if="item" class="mt-6 flex flex-col gap-7 md:flex-row">
          <!-- Poster -->
          <div
            class="mx-auto w-44 shrink-0 overflow-hidden rounded-[12px] border border-white/[0.08] bg-[#12151C] shadow-cinema sm:w-52 md:mx-0"
          >
            <img
              v-if="posterUrl"
              :src="posterUrl"
              :alt="item.Name"
              class="aspect-[2/3] w-full object-cover"
            />
            <div v-else class="flex aspect-[2/3] items-center justify-center text-[#6F7687]">
              <Film class="h-9 w-9 text-[#E5B869]/40" :stroke-width="1.5" />
            </div>
          </div>

          <!-- Metadata & Actions -->
          <div class="min-w-0 flex-1 space-y-4">
            <div>
              <h1 class="text-2xl font-bold tracking-tight text-[#EEF0F5] sm:text-4xl">
                {{ item.Name }}
              </h1>
              <p v-if="item.OriginalTitle && item.OriginalTitle !== item.Name" class="mt-1 text-sm text-[#8C93A4]">
                {{ item.OriginalTitle }}
              </p>
            </div>

            <div class="flex flex-wrap items-center gap-2 text-xs text-[#C8CDD8]">
              <span
                v-if="item.CommunityRating"
                class="inline-flex items-center gap-1 rounded-[6px] bg-[#E5B869]/15 px-2.5 py-1 font-medium text-[#E5B869] tabular-nums"
              >
                <Star class="h-3.5 w-3.5 fill-[#E5B869] text-[#E5B869]" />
                {{ item.CommunityRating.toFixed(1) }}
              </span>
              <span v-if="item.ProductionYear" class="rounded-[6px] bg-white/[0.06] px-2.5 py-1 tabular-nums">
                {{ item.ProductionYear }}
              </span>
              <span
                v-if="item.RunTimeTicks"
                class="inline-flex items-center gap-1 rounded-[6px] bg-white/[0.06] px-2.5 py-1 tabular-nums"
              >
                <Clock class="h-3 w-3 text-[#8C93A4]" />
                {{ formatRuntimeTicks(item.RunTimeTicks) }}
              </span>
              <span
                v-for="genre in (item.Genres || []).slice(0, 5)"
                :key="genre"
                class="rounded-[6px] border border-white/[0.07] px-2.5 py-1 text-[#A0A7B7]"
              >
                {{ genre }}
              </span>
            </div>

            <p v-if="item.Overview" class="max-w-3xl text-sm leading-relaxed text-[#B6BCCB]">
              {{ item.Overview }}
            </p>

            <div v-if="actors.length > 0" class="text-xs text-[#8C93A4]">
              <span class="text-[#6F7687]">主演：</span>
              <span>{{ actors.map((a) => a.Name).join(' / ') }}</span>
            </div>

            <!-- Action Buttons -->
            <div class="flex flex-wrap items-center gap-3 pt-1">
              <button
                type="button"
                class="gold-btn flex h-10 items-center gap-2 rounded-[10px] px-5 text-sm"
                :disabled="item.Type === 'Series' && !nextEpisodeToPlay"
                @click="handlePrimaryPlay"
              >
                <Play class="h-4 w-4 fill-current" />
                <span v-if="item.Type === 'Series'">
                  {{
                    nextEpisodeToPlay
                      ? `播放第 ${nextEpisodeToPlay.IndexNumber ?? 1} 集`
                      : '暂无可播剧集'
                  }}
                </span>
                <span v-else>
                  {{
                    formatProgressPercent(item) > 2 && formatProgressPercent(item) < 95
                      ? `继续播放 (${formatProgressPercent(item)}%)`
                      : '内置影院播放'
                  }}
                </span>
              </button>

              <button
                type="button"
                class="ghost-btn flex h-10 items-center gap-2 rounded-[10px] px-4 text-sm font-medium"
                :disabled="item.Type === 'Series' && !nextEpisodeToPlay"
                @click="handlePrimaryExternalPlay"
              >
                <ExternalLink class="h-4 w-4 text-[#E5B869]" />
                <span>本机播放器打开</span>
              </button>

              <button
                type="button"
                class="ghost-btn flex h-10 items-center gap-2 rounded-[10px] px-4 text-sm"
                :disabled="item.Type === 'Series' && !nextEpisodeToPlay"
                @click="handleCopyLink"
              >
                <Copy class="h-4 w-4" />
                <span>复制直链</span>
              </button>
            </div>
          </div>
        </div>
      </div>
    </div>

    <!-- Media Versions & Tracks Card -->
    <div v-if="item && mediaSources.length > 0" class="mx-auto mt-8 max-w-[1360px] px-5 sm:px-7">
      <div class="cinema-surface space-y-4 rounded-[14px] p-5">
        <div class="flex flex-wrap items-center justify-between gap-2">
          <h2 class="flex items-center gap-2 text-sm font-semibold text-[#EEF0F5]">
            <Layers class="h-4 w-4 text-[#8C93A4]" />
            <span>片源版本与音轨字幕</span>
          </h2>
          <span v-if="activeSource?.Size" class="text-xs text-[#7E8597] tabular-nums">
            文件体积 {{ formatBytes(activeSource.Size) }}
          </span>
        </div>

        <div v-if="mediaSources.length > 1" class="flex flex-wrap gap-2">
          <button
            v-for="(src, idx) in mediaSources"
            :key="src.Id"
            type="button"
            class="rounded-[10px] border px-3.5 py-2 text-left text-xs transition-colors"
            :class="
              activeSource?.Id === src.Id
                ? 'border-[#E5B869]/45 bg-[#181C26] text-[#F3D396]'
                : 'border-white/[0.06] bg-[#0F1218] text-[#A0A7B7] hover:border-white/[0.14]'
            "
            @click="selectedSourceId = src.Id"
          >
            <p class="font-medium">{{ src.Name || `版本 ${idx + 1}` }}</p>
            <p class="mt-0.5 text-[11px] text-[#7E8597] tabular-nums">
              {{ describeResolution((src.MediaStreams || []).find((s) => s.Type === 'Video')) }}
              <span v-if="src.Size"> · {{ formatBytes(src.Size) }}</span>
            </p>
          </button>
        </div>

        <div class="grid grid-cols-1 gap-3 md:grid-cols-3">
          <div class="rounded-[10px] border border-white/[0.05] bg-[#0F1218] p-3.5">
            <p class="flex items-center gap-1.5 text-xs text-[#7E8597]">
              <Film class="h-3.5 w-3.5" /> 画面规格
            </p>
            <p class="mt-1.5 text-xs font-medium text-[#EEF0F5]">
              {{
                videoStreams.length > 0
                  ? describeResolution(videoStreams[0])
                  : activeSource?.Container?.toUpperCase() || '标准高清片源'
              }}
            </p>
          </div>

          <div class="rounded-[10px] border border-white/[0.05] bg-[#0F1218] p-3.5">
            <p class="flex items-center gap-1.5 text-xs text-[#7E8597] tabular-nums">
              <Volume2 class="h-3.5 w-3.5" /> 音轨（{{ audioStreams.length }}）
            </p>
            <div class="mt-1.5 flex flex-wrap gap-1.5">
              <span
                v-for="a in audioStreams.slice(0, 5)"
                :key="a.Index"
                class="rounded-[6px] bg-white/[0.06] px-2 py-0.5 text-[11px] text-[#D6DAE4]"
              >
                {{ a.DisplayTitle || a.Language || a.Codec || '默认音轨' }}
              </span>
              <span v-if="audioStreams.length === 0" class="text-xs text-[#6F7687]">跟随片源默认音轨</span>
            </div>
          </div>

          <div class="rounded-[10px] border border-white/[0.05] bg-[#0F1218] p-3.5">
            <p class="flex items-center gap-1.5 text-xs text-[#7E8597] tabular-nums">
              <Subtitles class="h-3.5 w-3.5" /> 字幕（{{ subtitleStreams.length }}）
            </p>
            <div class="mt-1.5 flex flex-wrap gap-1.5">
              <span
                v-for="sub in subtitleStreams.slice(0, 6)"
                :key="sub.Index"
                class="rounded-[6px] bg-white/[0.06] px-2 py-0.5 text-[11px] text-[#D6DAE4]"
              >
                {{ sub.DisplayTitle || sub.Title || sub.Language || '内嵌字幕' }}
              </span>
              <span v-if="subtitleStreams.length === 0" class="text-xs text-[#6F7687]">未检测到额外字幕轨</span>
            </div>
          </div>
        </div>
      </div>
    </div>

    <!-- Series Seasons & Episodes -->
    <div v-if="item && item.Type === 'Series'" class="mx-auto mt-8 max-w-[1360px] space-y-5 px-5 sm:px-7">
      <div v-if="seasons.length > 0" class="flex flex-wrap items-center gap-2">
        <button
          v-for="season in seasons"
          :key="season.Id"
          type="button"
          class="rounded-[9px] px-3.5 py-1.5 text-xs font-medium transition-colors"
          :class="
            selectedSeasonId === season.Id
              ? 'bg-[#E5B869] text-[#0A0C10]'
              : 'border border-white/[0.06] bg-[#12151C] text-[#A0A7B7] hover:border-white/[0.14] hover:text-[#EEF0F5]'
          "
          @click="handleSwitchSeason(season.Id)"
        >
          {{ season.Name }}
        </button>
      </div>

      <div v-if="episodesLoading" class="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4">
        <div v-for="n in 4" :key="n" class="aspect-video rounded-[14px] bg-[#12151C]" />
      </div>

      <div
        v-else-if="episodes.length > 0"
        class="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4"
      >
        <EpisodeCard
          v-for="ep in episodes"
          :key="ep.Id"
          :episode="ep"
          @play="(e) => openBuiltInPlayer(e)"
          @external-play="(e) => playWithExternalPlayer(e)"
        />
      </div>

      <div v-else class="cinema-surface rounded-[14px] p-8 text-center text-sm text-[#8C93A4]">
        当前分季暂无可播剧集
      </div>
    </div>
  </div>
</template>
