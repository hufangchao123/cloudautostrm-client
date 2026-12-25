<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import {
  AlertCircle,
  ArrowLeft,
  Check,
  CheckCircle2,
  ChevronLeft,
  ChevronRight,
  Clock,
  Copy,
  ExternalLink,
  Film,
  Heart,
  Layers,
  Play,
  RefreshCw,
  Star,
  Subtitles,
  Users,
  Volume2,
  X,
} from 'lucide-vue-next';
import EpisodeCard from '@/components/EpisodeCard.vue';
import OnlineSubtitleModal from '@/components/OnlineSubtitleModal.vue';
import PosterCard from '@/components/PosterCard.vue';
import {
  authContext,
  closeItemDetail,
  copyPlaybackDirectLink,
  detailItemId,
  lineRevision,
  openBuiltInPlayer,
  openItemDetail,
  playWithExternalPlayer,
  pushToast,
} from '@/stores/appState';
import {
  buildEmbyHeaders,
  fetchItemDetail,
  fetchSeasonEpisodes,
  fetchSeriesSeasons,
  formatBytes,
  formatItemDisplayTitle,
  formatProgressPercent,
  formatRuntimeTicks,
  getItemBackdropUrl,
  getItemPosterUrl,
  normalizeBaseUrl,
} from '@/services/emby';
import { platformRequest } from '@/services/platform';
import type { EmbyItem, EmbyMediaSource, EmbyMediaStream, EmbyPerson } from '@/types/media';

interface EmbyPersonCard extends EmbyPerson {
  Id?: string;
  PrimaryImageTag?: string;
}

interface SpecBadge {
  label: string;
  tone: 'gold' | 'accent' | 'emerald' | 'neutral';
}

const detailRootRef = ref<HTMLDivElement | null>(null);
const similarShelfRef = ref<HTMLDivElement | null>(null);

const loading = ref(true);
const errorText = ref('');
const item = ref<EmbyItem | null>(null);
const seasons = ref<EmbyItem[]>([]);
const selectedSeasonId = ref<string>('');
const episodes = ref<EmbyItem[]>([]);
const episodesLoading = ref(false);
const selectedSourceId = ref<string>('');

const favoriteBusy = ref(false);
const playedBusy = ref(false);

const subtitleModalOpen = ref(false);
const subtitleTargetId = ref('');
const subtitleTargetTitle = ref('');
const selectedSeasonSubEpisodeId = ref('');

const brokenPersonIds = ref<Record<string, boolean>>({});
const selectedPerson = ref<EmbyPersonCard | null>(null);
const filmographyLoading = ref(false);
const filmographyError = ref('');
const filmographyItems = ref<EmbyItem[]>([]);
const personBio = ref('');

const similarLoading = ref(false);
const similarItems = ref<EmbyItem[]>([]);

let detailSeq = 0;
let episodeSeq = 0;
let similarSeq = 0;
let filmographySeq = 0;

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

const isFavorite = computed(() => Boolean(item.value?.UserData?.IsFavorite));
const isPlayed = computed(() => Boolean(item.value?.UserData?.Played));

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

const activeSubtitleEpisode = computed<EmbyItem | null>(() => {
  if (!episodes.value.length) return null;
  if (selectedSeasonSubEpisodeId.value) {
    const matched = episodes.value.find((e) => e.Id === selectedSeasonSubEpisodeId.value);
    if (matched) return matched;
  }
  return nextEpisodeToPlay.value;
});

const castAndCrew = computed<EmbyPersonCard[]>(() => {
  const rawList = (item.value?.People || []) as EmbyPersonCard[];
  if (!rawList.length) return [];

  const priority: Record<string, number> = {
    Director: 0,
    Actor: 1,
    Writer: 2,
    Producer: 3,
  };
  const seen = new Set<string>();
  const filtered: EmbyPersonCard[] = [];

  for (const person of rawList) {
    if (!person?.Name) continue;
    const key = person.Id || `${person.Name}::${person.Type || ''}`;
    if (seen.has(key)) continue;
    seen.add(key);
    filtered.push(person);
  }

  return filtered
    .sort((a, b) => {
      const pa = priority[a.Type || ''] ?? 9;
      const pb = priority[b.Type || ''] ?? 9;
      return pa - pb;
    })
    .slice(0, 16);
});

const activeSourceBadges = computed<SpecBadge[]>(() =>
  activeSource.value ? extractSourceSpecBadges(activeSource.value) : []
);

function formatBitrate(bps?: number): string {
  if (!bps || bps <= 0) return '';
  if (bps >= 1_000_000) {
    return `${(bps / 1_000_000).toFixed(1)} Mbps`;
  }
  return `${Math.round(bps / 1000)} Kbps`;
}

function extractSourceSpecBadges(src: EmbyMediaSource): SpecBadge[] {
  const badges: SpecBadge[] = [];
  const seen = new Set<string>();
  const pushBadge = (label: string, tone: SpecBadge['tone']) => {
    if (!label || seen.has(label)) return;
    seen.add(label);
    badges.push({ label, tone });
  };

  const streams = src.MediaStreams || [];
  const videos = streams.filter((s) => s.Type === 'Video');
  const audios = streams.filter((s) => s.Type === 'Audio');
  const primaryVideo = videos[0];

  const sourceText = `${src.Name || ''} ${src.Path || ''}`;
  const videoMeta = videos
    .map((v) =>
      [v.Codec, v.Profile, v.DisplayTitle, v.Title, v.VideoRange, v.VideoRangeType, v.ColorTransfer]
        .filter(Boolean)
        .join(' ')
    )
    .join(' ');
  const audioMeta = audios
    .map((a) => [a.Codec, a.Profile, a.DisplayTitle, a.Title].filter(Boolean).join(' '))
    .join(' ');
  const allVideoText = `${videoMeta} ${sourceText}`;
  const allAudioText = `${audioMeta} ${sourceText}`;

  // Resolution badge
  const maxHeight = Math.max(...videos.map((v) => v.Height || 0), 0);
  const maxWidth = Math.max(...videos.map((v) => v.Width || 0), 0);
  if (maxHeight >= 3800 || maxWidth >= 7000 || /\b8k\b/i.test(sourceText)) {
    pushBadge('8K', 'gold');
  } else if (maxHeight >= 2000 || maxWidth >= 3600 || /\b(4k|2160p|uhd)\b/i.test(sourceText)) {
    pushBadge('4K', 'gold');
  } else if (maxHeight >= 1000 || maxWidth >= 1800 || /\b1080p\b/i.test(sourceText)) {
    pushBadge('1080P', 'neutral');
  } else if (maxHeight >= 700 || /\b720p\b/i.test(sourceText)) {
    pushBadge('720P', 'neutral');
  }

  // Dynamic Range (DV / HDR)
  const hasDv =
    /(?:^|[\s._\-[\]()/])(dv|dovi|dolby\s*vision|dvhe|dvh1)(?:$|[\s._\-[\]()/])/i.test(allVideoText);
  if (hasDv) {
    pushBadge('DV', 'accent');
  }

  const hasHdr10Plus = /hdr10\+|hdr10plus/i.test(allVideoText);
  const hasHdr =
    hasHdr10Plus ||
    /(?:^|[\s._\-[\]()/])(hdr10|hdr|hlg|smpte2084|arib-std-b67)(?:$|[\s._\-[\]()/])/i.test(
      allVideoText
    ) ||
    videos.some((v) => String(v.VideoRange || '').toUpperCase() === 'HDR');
  if (hasHdr10Plus) {
    pushBadge('HDR10+', 'gold');
  } else if (hasHdr) {
    pushBadge('HDR', 'gold');
  }

  // Spatial / Lossless Audio specs
  if (/\batmos\b/i.test(allAudioText)) {
    pushBadge('Atmos', 'emerald');
  }
  if (/\b(truehd|mlp)\b/i.test(allAudioText)) {
    pushBadge('TrueHD', 'emerald');
  }
  if (/dts[:\s-]*x/i.test(allAudioText)) {
    pushBadge('DTS:X', 'emerald');
  } else if (/dts-?hd/i.test(allAudioText)) {
    pushBadge('DTS-HD', 'emerald');
  } else if (/(?:^|[\s._\-[\]()/])(dts|dca)(?:$|[\s._\-[\]()/])/i.test(allAudioText)) {
    pushBadge('DTS', 'emerald');
  }

  // Size & Bitrate
  const sizeText = formatBytes(src.Size);
  if (sizeText) {
    pushBadge(sizeText, 'neutral');
  }
  const bitrateText = formatBitrate(src.Bitrate || primaryVideo?.BitRate);
  if (bitrateText) {
    pushBadge(bitrateText, 'neutral');
  }

  return badges;
}

function getSpecBadgeClass(tone: SpecBadge['tone']): string {
  if (tone === 'gold') {
    return 'bg-[#E5B869]/15 text-[#E5B869] border border-[#E5B869]/30 font-semibold';
  }
  if (tone === 'accent') {
    return 'bg-[#E5B869]/15 text-[#F3D396] border border-[#E5B869]/45 font-semibold';
  }
  if (tone === 'emerald') {
    return 'bg-[#4CC38A]/12 text-[#4CC38A] border border-[#4CC38A]/30 font-medium';
  }
  return 'bg-white/[0.06] text-[#C8CDD8] border border-white/[0.07]';
}

function getPersonKey(person: EmbyPersonCard): string {
  return person.Id || `${person.Name}::${person.Type || ''}`;
}

function getPersonAvatarUrl(person: EmbyPersonCard): string {
  const ctx = authContext.value;
  if (!ctx || !person.Id) return '';
  const cleanBase = normalizeBaseUrl(ctx.baseUrl);
  if (!cleanBase) return '';
  const params = new URLSearchParams({
    maxWidth: '240',
    quality: '86',
    api_key: ctx.accessToken,
  });
  if (person.PrimaryImageTag) {
    params.set('tag', person.PrimaryImageTag);
  }
  return `${cleanBase}/Items/${encodeURIComponent(person.Id)}/Images/Primary?${params.toString()}`;
}

function getPersonMonogram(name?: string): string {
  const clean = String(name || '').trim();
  if (!clean) return '影';
  return clean.charAt(0).toUpperCase();
}

function formatPersonRole(person: EmbyPersonCard): string {
  const typeLabelMap: Record<string, string> = {
    Director: '导演',
    Writer: '编剧',
    Producer: '制片',
    Actor: '演员',
  };
  if (person.Type === 'Director') return '导演';
  if (person.Type === 'Writer') return '编剧';
  if (person.Role) {
    return person.Type === 'Actor' ? `饰 ${person.Role}` : person.Role;
  }
  return typeLabelMap[person.Type || ''] || '演职员';
}

function markPersonAvatarBroken(person: EmbyPersonCard): void {
  const key = getPersonKey(person);
  brokenPersonIds.value = {
    ...brokenPersonIds.value,
    [key]: true,
  };
}

function scrollToTopSmooth(): void {
  const mainScroller = detailRootRef.value?.closest('main');
  if (mainScroller && typeof mainScroller.scrollTo === 'function') {
    mainScroller.scrollTo({ top: 0, behavior: 'smooth' });
  }
  if (typeof window !== 'undefined' && typeof window.scrollTo === 'function') {
    window.scrollTo({ top: 0, behavior: 'smooth' });
  }
}

async function loadDetail(): Promise<void> {
  const ctx = authContext.value;
  const id = detailItemId.value;
  if (!ctx || !id) return;

  const seq = ++detailSeq;
  loading.value = true;
  errorText.value = '';
  seasons.value = [];
  episodes.value = [];
  selectedSeasonSubEpisodeId.value = '';
  brokenPersonIds.value = {};
  selectedPerson.value = null;
  similarItems.value = [];

  void loadSimilarItems(id);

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

async function refreshDetailSilently(): Promise<void> {
  const ctx = authContext.value;
  const current = item.value;
  if (!ctx || !current) return;

  try {
    const refreshed = await fetchItemDetail(ctx, current.Id);
    if (item.value?.Id !== current.Id) return;
    item.value = refreshed;
    if (refreshed.Type === 'Series') {
      await loadEpisodes(refreshed.Id, selectedSeasonId.value || undefined);
    }
  } catch {
    // Non-critical silent refresh after mounting subtitle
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
    selectedSeasonSubEpisodeId.value = '';
  } finally {
    if (seq === episodeSeq) {
      episodesLoading.value = false;
    }
  }
}

async function loadSimilarItems(targetId: string): Promise<void> {
  const ctx = authContext.value;
  if (!ctx || !targetId) return;
  const seq = ++similarSeq;
  similarLoading.value = true;

  try {
    const cleanBase = normalizeBaseUrl(ctx.baseUrl);
    const headers = await buildEmbyHeaders(ctx.accessToken);
    const qs = new URLSearchParams({
      UserId: ctx.userId,
      Limit: '12',
      Fields:
        'PrimaryImageAspectRatio,Overview,CommunityRating,ProductionYear,RunTimeTicks,Genres,UserData',
      ImageTypeLimit: '1',
      EnableImageTypes: 'Primary,Backdrop',
    });
    const res = await platformRequest<{ Items?: EmbyItem[] }>({
      url: `${cleanBase}/Items/${encodeURIComponent(targetId)}/Similar?${qs.toString()}`,
      method: 'GET',
      headers,
      timeoutMs: 12000,
      responseType: 'json',
    });
    if (seq !== similarSeq) return;
    if (res.ok && Array.isArray(res.data?.Items)) {
      similarItems.value = res.data.Items.filter((entry) => entry.Id !== targetId);
    } else {
      similarItems.value = [];
    }
  } catch {
    if (seq === similarSeq) {
      similarItems.value = [];
    }
  } finally {
    if (seq === similarSeq) {
      similarLoading.value = false;
    }
  }
}

async function handleToggleFavorite(): Promise<void> {
  const ctx = authContext.value;
  const current = item.value;
  if (!ctx || !current || favoriteBusy.value) return;

  const targetId = current.Id;
  const prevVal = Boolean(current.UserData?.IsFavorite);
  const nextVal = !prevVal;

  // Instant optimistic UI update
  current.UserData = {
    ...(current.UserData || {}),
    IsFavorite: nextVal,
  };
  favoriteBusy.value = true;

  try {
    const cleanBase = normalizeBaseUrl(ctx.baseUrl);
    const headers = await buildEmbyHeaders(ctx.accessToken);
    const res = await platformRequest<string>({
      url: `${cleanBase}/Users/${encodeURIComponent(ctx.userId)}/FavoriteItems/${encodeURIComponent(targetId)}`,
      method: nextVal ? 'POST' : 'DELETE',
      headers,
      timeoutMs: 12000,
      responseType: 'text',
    });

    if (!res.ok) {
      if (item.value?.Id === targetId && item.value.UserData) {
        item.value.UserData.IsFavorite = prevVal;
      }
      pushToast('error', res.error || '更新收藏状态失败，请稍后再试');
      return;
    }

    pushToast('success', nextVal ? '已加入收藏清单' : '已从收藏清单移除');
  } catch (err) {
    if (item.value?.Id === targetId && item.value.UserData) {
      item.value.UserData.IsFavorite = prevVal;
    }
    pushToast('error', err instanceof Error ? err.message : '更新收藏状态失败');
  } finally {
    favoriteBusy.value = false;
  }
}

async function handleTogglePlayed(): Promise<void> {
  const ctx = authContext.value;
  const current = item.value;
  if (!ctx || !current || playedBusy.value) return;

  const targetId = current.Id;
  const prevPlayed = Boolean(current.UserData?.Played);
  const prevPct = current.UserData?.PlayedPercentage;
  const prevPosTicks = current.UserData?.PlaybackPositionTicks;
  const nextPlayed = !prevPlayed;

  // Instant optimistic UI update
  current.UserData = {
    ...(current.UserData || {}),
    Played: nextPlayed,
    PlayedPercentage: nextPlayed ? 100 : 0,
    PlaybackPositionTicks: 0,
  };
  playedBusy.value = true;

  try {
    const cleanBase = normalizeBaseUrl(ctx.baseUrl);
    const headers = await buildEmbyHeaders(ctx.accessToken);
    const res = await platformRequest<string>({
      url: `${cleanBase}/Users/${encodeURIComponent(ctx.userId)}/PlayedItems/${encodeURIComponent(targetId)}`,
      method: nextPlayed ? 'POST' : 'DELETE',
      headers,
      timeoutMs: 12000,
      responseType: 'text',
    });

    if (!res.ok) {
      if (item.value?.Id === targetId && item.value.UserData) {
        item.value.UserData.Played = prevPlayed;
        item.value.UserData.PlayedPercentage = prevPct;
        item.value.UserData.PlaybackPositionTicks = prevPosTicks;
      }
      pushToast('error', res.error || '更新观看状态失败，请稍后再试');
      return;
    }

    if (item.value?.Id === targetId && item.value.Type === 'Series' && episodes.value.length > 0) {
      episodes.value = episodes.value.map((ep) => ({
        ...ep,
        UserData: {
          ...(ep.UserData || {}),
          Played: nextPlayed,
          PlayedPercentage: nextPlayed ? 100 : 0,
          PlaybackPositionTicks: 0,
        },
      }));
    }

    pushToast('success', nextPlayed ? '已标记为看过' : '已取消已看标记');
  } catch (err) {
    if (item.value?.Id === targetId && item.value.UserData) {
      item.value.UserData.Played = prevPlayed;
      item.value.UserData.PlayedPercentage = prevPct;
      item.value.UserData.PlaybackPositionTicks = prevPosTicks;
    }
    pushToast('error', err instanceof Error ? err.message : '更新观看状态失败');
  } finally {
    playedBusy.value = false;
  }
}

function handleOpenOnlineSubtitle(overrideEpisode?: EmbyItem | null): void {
  if (!item.value) return;
  if (item.value.Type === 'Series') {
    const ep = overrideEpisode || activeSubtitleEpisode.value;
    if (!ep) {
      pushToast('info', '当前分季暂无可搜字幕的剧集');
      return;
    }
    subtitleTargetId.value = ep.Id;
    subtitleTargetTitle.value = formatItemDisplayTitle(ep);
    subtitleModalOpen.value = true;
    return;
  }

  subtitleTargetId.value = item.value.Id;
  subtitleTargetTitle.value = item.value.Name;
  subtitleModalOpen.value = true;
}

async function openPersonFilmography(person: EmbyPersonCard): Promise<void> {
  selectedPerson.value = person;
  personBio.value = '';
  filmographyItems.value = [];
  filmographyError.value = '';
  await loadPersonFilmography(person);
}

async function loadPersonFilmography(person: EmbyPersonCard): Promise<void> {
  const ctx = authContext.value;
  if (!ctx) return;

  const seq = ++filmographySeq;
  filmographyLoading.value = true;
  filmographyError.value = '';

  try {
    const cleanBase = normalizeBaseUrl(ctx.baseUrl);
    const headers = await buildEmbyHeaders(ctx.accessToken);
    const qs = new URLSearchParams({
      Recursive: 'true',
      IncludeItemTypes: 'Movie,Series',
      SortBy: 'ProductionYear,CommunityRating,SortName',
      SortOrder: 'Descending',
      Limit: '48',
      Fields:
        'PrimaryImageAspectRatio,Overview,CommunityRating,ProductionYear,RunTimeTicks,Genres,UserData',
      ImageTypeLimit: '1',
      EnableImageTypes: 'Primary,Backdrop',
    });
    if (person.Id) {
      qs.set('PersonIds', person.Id);
    } else {
      qs.set('Person', person.Name);
    }

    const itemsReq = platformRequest<{ Items?: EmbyItem[] }>({
      url: `${cleanBase}/Users/${encodeURIComponent(ctx.userId)}/Items?${qs.toString()}`,
      method: 'GET',
      headers,
      timeoutMs: 15000,
      responseType: 'json',
    });

    const bioReq = person.Id
      ? platformRequest<{ Overview?: string }>({
          url: `${cleanBase}/Users/${encodeURIComponent(ctx.userId)}/Items/${encodeURIComponent(person.Id)}?Fields=Overview`,
          method: 'GET',
          headers,
          timeoutMs: 10000,
          responseType: 'json',
        })
      : Promise.resolve(null);

    const [itemsRes, bioRes] = await Promise.all([itemsReq, bioReq]);
    if (seq !== filmographySeq) return;

    if (!itemsRes.ok) {
      filmographyError.value = itemsRes.error || '查询该演职员作品列表失败，请稍后重试';
      return;
    }

    filmographyItems.value = Array.isArray(itemsRes.data?.Items) ? itemsRes.data.Items : [];
    if (bioRes && bioRes.ok && typeof bioRes.data?.Overview === 'string') {
      personBio.value = bioRes.data.Overview.trim();
    }
  } catch (err) {
    if (seq !== filmographySeq) return;
    filmographyError.value = err instanceof Error ? err.message : '加载演职员作品时出现错误';
  } finally {
    if (seq === filmographySeq) {
      filmographyLoading.value = false;
    }
  }
}

function closePersonFilmography(): void {
  filmographySeq += 1;
  selectedPerson.value = null;
}

function handleSelectRelatedItem(target: EmbyItem): void {
  closePersonFilmography();
  const nextId = target.Type === 'Episode' && target.SeriesId ? target.SeriesId : target.Id;
  if (nextId === detailItemId.value) {
    scrollToTopSmooth();
    return;
  }
  openItemDetail(nextId);
  scrollToTopSmooth();
}

function handleQuickPlayRelated(target: EmbyItem): void {
  closePersonFilmography();
  if (target.Type === 'Series') {
    openItemDetail(target.Id);
    scrollToTopSmooth();
    return;
  }
  openBuiltInPlayer(target);
}

function scrollSimilarShelf(direction: 'left' | 'right'): void {
  const el = similarShelfRef.value;
  if (!el) return;
  const delta = Math.max(320, Math.round(el.clientWidth * 0.72));
  el.scrollBy({
    left: direction === 'left' ? -delta : delta,
    behavior: 'smooth',
  });
}

function handleSwitchSeason(seasonId: string): void {
  if (!item.value || selectedSeasonId.value === seasonId) return;
  selectedSeasonId.value = seasonId;
  void loadEpisodes(item.value.Id, seasonId);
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
  if (!stream?.Height && !stream?.Width) return stream?.Codec?.toUpperCase() || '';
  const h = stream.Height || 0;
  const w = stream.Width || 0;
  const tag =
    h >= 3800 || w >= 7000
      ? '8K 超清'
      : h >= 2000 || w >= 3600
        ? '4K 超清'
        : h >= 1000 || w >= 1800
          ? '1080P 高清'
          : h >= 700 || w >= 1200
            ? '720P'
            : `${h || w}P`;
  return stream.Codec ? `${tag} · ${stream.Codec.toUpperCase()}` : tag;
}

function handleGlobalKeyDown(evt: KeyboardEvent): void {
  if (evt.key === 'Escape' && selectedPerson.value && !subtitleModalOpen.value) {
    evt.preventDefault();
    closePersonFilmography();
  }
}

watch([detailItemId, lineRevision], ([nextId], [prevId]) => {
  if (nextId && nextId !== prevId) {
    scrollToTopSmooth();
  }
  void loadDetail();
});

onMounted(() => {
  void loadDetail();
  window.addEventListener('keydown', handleGlobalKeyDown);
});

onBeforeUnmount(() => {
  detailSeq += 1;
  episodeSeq += 1;
  similarSeq += 1;
  filmographySeq += 1;
  window.removeEventListener('keydown', handleGlobalKeyDown);
});
</script>

<template>
  <div ref="detailRootRef" class="safe-pb-page relative min-h-full pb-16">
    <!-- Lush Ambient Backdrop Hero Header -->
    <div class="relative overflow-hidden pb-4">
      <div v-if="backdropUrl" class="pointer-events-none absolute inset-0">
        <img
          :src="backdropUrl"
          :alt="item?.Name"
          class="detail-hero-img h-full w-full scale-[1.03] object-cover object-center"
        />
        <div class="detail-hero-scrim absolute inset-0" />
      </div>
      <div v-else class="detail-ambient-fallback pointer-events-none absolute inset-0" />

      <div class="relative z-10 mx-auto max-w-[1360px] px-4 pt-3 sm:px-7 sm:pt-4">
        <!-- Floating Glass Back Button -->
        <button
          type="button"
          class="detail-back-pill inline-flex h-9 items-center gap-1.5 rounded-full px-4 text-xs font-medium"
          @click="closeItemDetail"
        >
          <ArrowLeft class="h-3.5 w-3.5" />
          <span>返回</span>
        </button>

        <!-- Loading Skeleton -->
        <div v-if="loading" class="mt-6 flex flex-col gap-6 md:flex-row">
          <div
            class="skeleton-block mx-auto h-72 w-48 shrink-0 rounded-[20px] border border-white/[0.08] bg-white/[0.06] md:mx-0"
          />
          <div class="detail-glass-deck flex-1 space-y-4 rounded-[26px] p-6">
            <div class="skeleton-block h-9 w-2/3 rounded-[12px] bg-white/[0.08]" />
            <div class="skeleton-block h-5 w-1/2 rounded-full bg-white/[0.06]" />
            <div class="skeleton-block h-24 w-full rounded-[14px] bg-white/[0.06]" />
          </div>
        </div>

        <!-- Error State -->
        <div v-else-if="errorText" class="glass-panel mt-6 rounded-[24px] p-8 text-center">
          <p class="text-sm text-[#FAD4D6]">{{ errorText }}</p>
        </div>

        <!-- Hero Poster + Translucent Frosted Glass Metadata & Action Deck -->
        <div v-else-if="item" class="mt-6 flex flex-col items-stretch gap-6 md:flex-row md:items-end lg:gap-8">
          <!-- Poster -->
          <div
            class="detail-poster-frame mx-auto w-44 shrink-0 overflow-hidden rounded-[20px] shadow-cinema sm:w-52 md:mx-0 lg:w-56"
          >
            <img
              v-if="posterUrl"
              :src="posterUrl"
              :alt="item.Name"
              class="aspect-[2/3] w-full object-cover"
            />
            <div v-else class="flex aspect-[2/3] items-center justify-center text-[#6F7687]">
              <Film class="h-9 w-9 text-[#E5B869]/45" :stroke-width="1.5" />
            </div>
          </div>

          <!-- Frosted Glass Metadata & Action Deck -->
          <div
            class="detail-glass-deck min-w-0 flex-1 space-y-4 rounded-[24px] p-5 sm:rounded-[28px] sm:p-7"
          >
            <div>
              <h1 class="text-2xl font-bold tracking-tight text-[#EEF0F5] sm:text-4xl">
                {{ item.Name }}
              </h1>
              <p
                v-if="item.OriginalTitle && item.OriginalTitle !== item.Name"
                class="mt-1.5 text-sm text-[#8C93A4]"
              >
                {{ item.OriginalTitle }}
              </p>
            </div>

            <!-- Metadata Glass Pills -->
            <div class="flex flex-wrap items-center gap-2 text-xs text-[#C8CDD8]">
              <span
                v-if="item.CommunityRating"
                class="inline-flex items-center gap-1 rounded-full border border-[#E5B869]/35 bg-[#E5B869]/15 px-3 py-1 font-semibold text-[#E5B869] tabular-nums"
              >
                <Star class="h-3.5 w-3.5 fill-[#E5B869] text-[#E5B869]" />
                {{ item.CommunityRating.toFixed(1) }}
              </span>
              <span
                v-if="item.ProductionYear"
                class="glass-meta-chip rounded-full px-3 py-1 font-medium tabular-nums"
              >
                {{ item.ProductionYear }}
              </span>
              <span
                v-if="item.RunTimeTicks"
                class="glass-meta-chip inline-flex items-center gap-1 rounded-full px-3 py-1 tabular-nums"
              >
                <Clock class="h-3 w-3 text-[#8C93A4]" />
                {{ formatRuntimeTicks(item.RunTimeTicks) }}
              </span>
              <span
                v-for="genre in (item.Genres || []).slice(0, 5)"
                :key="genre"
                class="glass-meta-chip rounded-full px-3 py-1 text-[#A0A7B7]"
              >
                {{ genre }}
              </span>
            </div>

            <p v-if="item.Overview" class="max-w-3xl text-sm leading-relaxed text-[#B6BCCB]">
              {{ item.Overview }}
            </p>

            <!-- Primary Solid Play CTA + Compact Frosted Glass Action Pills -->
            <div class="flex flex-wrap items-center gap-2.5 pt-1.5">
              <button
                type="button"
                class="gold-btn flex h-11 items-center gap-2 rounded-full px-6 text-sm font-semibold"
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

              <!-- Favorite Toggle -->
              <button
                type="button"
                class="flex h-10 items-center gap-1.5 rounded-full px-4 text-xs font-medium transition-all duration-150 sm:text-[13px]"
                :class="
                  isFavorite
                    ? 'glass-pill-rose'
                    : 'glass-pill'
                "
                :disabled="favoriteBusy"
                :title="isFavorite ? '点击取消收藏' : '加入我的收藏'"
                @click="handleToggleFavorite"
              >
                <Heart class="h-3.5 w-3.5" :class="{ 'fill-current': isFavorite }" />
                <span>{{ isFavorite ? '已收藏' : '收藏' }}</span>
              </button>

              <!-- Mark Played Toggle -->
              <button
                type="button"
                class="flex h-10 items-center gap-1.5 rounded-full px-4 text-xs font-medium transition-all duration-150 sm:text-[13px]"
                :class="
                  isPlayed
                    ? 'glass-pill-emerald'
                    : 'glass-pill'
                "
                :disabled="playedBusy"
                :title="isPlayed ? '点击取消已看状态' : '标记为已看完'"
                @click="handleTogglePlayed"
              >
                <CheckCircle2 v-if="isPlayed" class="h-3.5 w-3.5" />
                <Check v-else class="h-3.5 w-3.5" />
                <span>{{ isPlayed ? '已看完' : '标为已看' }}</span>
              </button>

              <!-- Online Subtitle Search -->
              <button
                type="button"
                class="glass-pill flex h-10 items-center gap-1.5 rounded-full px-4 text-xs font-medium sm:text-[13px]"
                :disabled="item.Type === 'Series' && !activeSubtitleEpisode"
                :title="
                  item.Type === 'Series' && activeSubtitleEpisode
                    ? `为第 ${activeSubtitleEpisode.IndexNumber ?? 1} 集在线搜寻字幕`
                    : '从影库在线搜寻并挂载外挂字幕'
                "
                @click="handleOpenOnlineSubtitle()"
              >
                <Subtitles class="h-3.5 w-3.5 text-[#E5B869]" />
                <span>在线搜字幕</span>
              </button>

              <!-- External Player -->
              <button
                type="button"
                class="glass-pill flex h-10 items-center gap-1.5 rounded-full px-4 text-xs font-medium sm:text-[13px]"
                :disabled="item.Type === 'Series' && !nextEpisodeToPlay"
                @click="handlePrimaryExternalPlay"
              >
                <ExternalLink class="h-3.5 w-3.5 text-[#E5B869]" />
                <span>本机播放器</span>
              </button>

              <!-- Copy Direct Link -->
              <button
                type="button"
                class="glass-pill flex h-10 items-center gap-1.5 rounded-full px-4 text-xs font-medium sm:text-[13px]"
                :disabled="item.Type === 'Series' && !nextEpisodeToPlay"
                @click="handleCopyLink"
              >
                <Copy class="h-3.5 w-3.5" />
                <span>复制直链</span>
              </button>
            </div>
          </div>
        </div>
      </div>
    </div>

    <!-- Media Versions & Tracks Frosted Glass Card -->
    <div v-if="item && mediaSources.length > 0" class="mx-auto mt-6 max-w-[1360px] px-4 sm:mt-8 sm:px-7">
      <div class="glass-panel space-y-4 rounded-[22px] p-5 sm:rounded-[26px] sm:p-6">
        <div class="flex flex-wrap items-center justify-between gap-2.5">
          <h2 class="flex items-center gap-2 text-sm font-semibold text-[#EEF0F5]">
            <Layers class="h-4 w-4 text-[#E5B869]" />
            <span>片源版本与音轨字幕</span>
          </h2>

          <div v-if="activeSourceBadges.length > 0" class="flex flex-wrap items-center gap-1.5">
            <span
              v-for="badge in activeSourceBadges"
              :key="badge.label"
              class="rounded-full px-2.5 py-0.5 text-[11px] tabular-nums"
              :class="getSpecBadgeClass(badge.tone)"
            >
              {{ badge.label }}
            </span>
          </div>
        </div>

        <div v-if="mediaSources.length > 1" class="flex flex-wrap gap-2.5">
          <button
            v-for="(src, idx) in mediaSources"
            :key="src.Id"
            type="button"
            class="min-w-[min(14rem,100%)] rounded-[16px] px-4 py-3 text-left text-xs transition-all duration-150"
            :class="
              activeSource?.Id === src.Id
                ? 'glass-card-active text-[#F3D396]'
                : 'glass-well glass-well-interactive text-[#A0A7B7]'
            "
            @click="selectedSourceId = src.Id"
          >
            <p class="truncate font-medium">{{ src.Name || `版本 ${idx + 1}` }}</p>
            <div class="mt-1.5 flex flex-wrap items-center gap-1">
              <span
                v-for="badge in extractSourceSpecBadges(src)"
                :key="badge.label"
                class="rounded-full px-2 py-0.5 text-[10.5px] leading-tight tabular-nums"
                :class="getSpecBadgeClass(badge.tone)"
              >
                {{ badge.label }}
              </span>
              <span
                v-if="extractSourceSpecBadges(src).length === 0"
                class="text-[11px] text-[#7E8597] tabular-nums"
              >
                {{ describeResolution((src.MediaStreams || []).find((s) => s.Type === 'Video')) || '标准片源' }}
              </span>
            </div>
          </button>
        </div>

        <div class="grid grid-cols-1 gap-3.5 md:grid-cols-3">
          <div class="glass-well rounded-[18px] p-4">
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
            <p v-if="activeSource?.Size || activeSource?.Bitrate" class="mt-1 text-[11px] text-[#7E8597] tabular-nums">
              <span v-if="activeSource?.Size">体积 {{ formatBytes(activeSource.Size) }}</span>
              <span v-if="activeSource?.Size && activeSource?.Bitrate"> · </span>
              <span v-if="activeSource?.Bitrate">码率 {{ formatBitrate(activeSource.Bitrate) }}</span>
            </p>
          </div>

          <div class="glass-well rounded-[18px] p-4">
            <p class="flex items-center gap-1.5 text-xs text-[#7E8597] tabular-nums">
              <Volume2 class="h-3.5 w-3.5" /> 音轨（{{ audioStreams.length }}）
            </p>
            <div class="mt-2 flex flex-wrap gap-1.5">
              <span
                v-for="a in audioStreams.slice(0, 5)"
                :key="a.Index"
                class="glass-meta-chip rounded-full px-2.5 py-0.5 text-[11px] text-[#D6DAE4]"
              >
                {{ a.DisplayTitle || a.Language || a.Codec || '默认音轨' }}
              </span>
              <span v-if="audioStreams.length === 0" class="text-xs text-[#6F7687]">跟随片源默认音轨</span>
            </div>
          </div>

          <div class="glass-well rounded-[18px] p-4">
            <div class="flex items-center justify-between gap-2">
              <p class="flex items-center gap-1.5 text-xs text-[#7E8597] tabular-nums">
                <Subtitles class="h-3.5 w-3.5" /> 字幕（{{ subtitleStreams.length }}）
              </p>
              <button
                type="button"
                class="rounded-full px-2 py-0.5 text-[11px] font-medium text-[#E5B869] transition-opacity hover:opacity-80"
                @click="handleOpenOnlineSubtitle()"
              >
                在线搜字幕
              </button>
            </div>
            <div class="mt-2 flex flex-wrap gap-1.5">
              <span
                v-for="sub in subtitleStreams.slice(0, 6)"
                :key="sub.Index"
                class="glass-meta-chip rounded-full px-2.5 py-0.5 text-[11px] text-[#D6DAE4]"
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
    <div v-if="item && item.Type === 'Series'" class="mx-auto mt-8 max-w-[1360px] space-y-5 px-4 sm:px-7">
      <div class="flex flex-wrap items-center justify-between gap-3">
        <div
          v-if="seasons.length > 0"
          class="no-scrollbar -mx-4 flex flex-nowrap items-center gap-2 overflow-x-auto px-4 pb-0.5 sm:mx-0 sm:flex-wrap sm:overflow-visible sm:px-0"
        >
          <button
            v-for="season in seasons"
            :key="season.Id"
            type="button"
            class="shrink-0 whitespace-nowrap rounded-full px-4 py-1.5 text-xs font-medium transition-all duration-150"
            :class="selectedSeasonId === season.Id ? 'glass-pill-active font-semibold' : 'glass-pill'"
            @click="handleSwitchSeason(season.Id)"
          >
            {{ season.Name }}
          </button>
        </div>

        <!-- Per-episode online subtitle picker for Series -->
        <div v-if="episodes.length > 0" class="flex flex-wrap items-center gap-2">
          <select
            :value="activeSubtitleEpisode?.Id || ''"
            class="glass-select h-9 max-w-[230px] rounded-full px-3.5 text-xs"
            aria-label="选择要搜字幕的剧集"
            @change="selectedSeasonSubEpisodeId = ($event.target as HTMLSelectElement).value"
          >
            <option v-for="ep in episodes" :key="ep.Id" :value="ep.Id">
              第 {{ ep.IndexNumber ?? '?' }} 集 · {{ ep.Name || '未命名' }}
            </option>
          </select>
          <button
            type="button"
            class="glass-pill flex h-9 items-center gap-1.5 rounded-full px-3.5 text-xs font-medium"
            @click="handleOpenOnlineSubtitle(activeSubtitleEpisode)"
          >
            <Subtitles class="h-3.5 w-3.5 text-[#E5B869]" />
            <span>搜本集字幕</span>
          </button>
        </div>
      </div>

      <div v-if="episodesLoading" class="grid grid-cols-1 gap-4 sm:grid-cols-2 sm:gap-5 lg:grid-cols-3 xl:grid-cols-4">
        <div
          v-for="n in 4"
          :key="n"
          class="skeleton-block aspect-video rounded-[18px] border border-white/[0.06] bg-white/[0.05]"
        />
      </div>

      <div
        v-else-if="episodes.length > 0"
        class="grid grid-cols-1 gap-4 sm:grid-cols-2 sm:gap-5 lg:grid-cols-3 xl:grid-cols-4"
      >
        <EpisodeCard
          v-for="ep in episodes"
          :key="ep.Id"
          :episode="ep"
          @play="(e) => openBuiltInPlayer(e)"
          @external-play="(e) => playWithExternalPlayer(e)"
        />
      </div>

      <div v-else class="glass-panel rounded-[22px] p-8 text-center text-sm text-[#8C93A4]">
        当前分季暂无可播剧集
      </div>
    </div>

    <!-- Cast & Crew Section -->
    <section
      v-if="item && castAndCrew.length > 0"
      class="mx-auto mt-9 max-w-[1360px] space-y-4 px-4 sm:mt-10 sm:px-7"
    >
      <div class="flex flex-wrap items-baseline justify-between gap-2">
        <h2 class="flex items-center gap-2 text-[16px] font-semibold text-[#EEF0F5]">
          <Users class="h-4 w-4 text-[#E5B869]" />
          <span>演职员</span>
        </h2>
        <span class="text-xs text-[#7E8597]">点击演职员可查看影库中参演的全部作品</span>
      </div>

      <div class="no-scrollbar -mx-4 flex gap-3.5 overflow-x-auto px-4 pb-2 sm:mx-0 sm:gap-4 sm:px-0">
        <button
          v-for="person in castAndCrew"
          :key="getPersonKey(person)"
          type="button"
          class="glass-panel glass-cast-card group flex w-[116px] shrink-0 flex-col items-center rounded-[22px] px-3 py-4 text-center transition-all duration-150 hover:-translate-y-0.5 sm:w-[130px]"
          @click="openPersonFilmography(person)"
        >
          <div
            class="glass-avatar-ring relative h-16 w-16 overflow-hidden rounded-full transition-colors group-hover:border-[#E5B869]/55 sm:h-[74px] sm:w-[74px]"
          >
            <img
              v-if="getPersonAvatarUrl(person) && !brokenPersonIds[getPersonKey(person)]"
              :src="getPersonAvatarUrl(person)"
              :alt="person.Name"
              loading="lazy"
              class="h-full w-full object-cover object-top"
              @error="markPersonAvatarBroken(person)"
            />
            <div
              v-else
              class="flex h-full w-full items-center justify-center bg-[#E5B869]/15 text-lg font-semibold text-[#E5B869]"
            >
              {{ getPersonMonogram(person.Name) }}
            </div>
          </div>

          <p
            class="mt-3 w-full truncate text-[12.5px] font-medium text-[#EEF0F5] transition-colors group-hover:text-[#F3D396]"
            :title="person.Name"
          >
            {{ person.Name }}
          </p>
          <p
            class="mt-0.5 w-full truncate text-[11px] text-[#7E8597]"
            :title="formatPersonRole(person)"
          >
            {{ formatPersonRole(person) }}
          </p>
        </button>
      </div>
    </section>

    <!-- Similar Recommendations Horizontal Poster Shelf -->
    <section
      v-if="item && (similarLoading || similarItems.length > 0)"
      class="mx-auto mt-9 max-w-[1360px] space-y-4 px-4 sm:mt-10 sm:px-7"
    >
      <div class="flex items-center justify-between gap-3">
        <div class="flex items-baseline gap-2.5">
          <h2 class="text-[16px] font-semibold text-[#EEF0F5]">相似推荐</h2>
          <span class="hidden text-xs text-[#7E8597] sm:inline">根据题材与风格为您推荐</span>
        </div>

        <div v-if="similarItems.length > 4" class="hidden items-center gap-2 sm:flex">
          <button
            type="button"
            class="glass-pill flex h-8 w-8 items-center justify-center rounded-full"
            aria-label="向左滚动相似推荐"
            @click="scrollSimilarShelf('left')"
          >
            <ChevronLeft class="h-4 w-4" />
          </button>
          <button
            type="button"
            class="glass-pill flex h-8 w-8 items-center justify-center rounded-full"
            aria-label="向右滚动相似推荐"
            @click="scrollSimilarShelf('right')"
          >
            <ChevronRight class="h-4 w-4" />
          </button>
        </div>
      </div>

      <div
        v-if="similarLoading && similarItems.length === 0"
        class="no-scrollbar -mx-4 flex gap-4 overflow-x-auto px-4 pb-1 sm:mx-0 sm:px-0"
      >
        <div
          v-for="n in 6"
          :key="n"
          class="skeleton-block aspect-[2/3] w-[152px] shrink-0 rounded-[16px] border border-white/[0.06] bg-white/[0.05] sm:w-[172px]"
        />
      </div>

      <div
        v-else
        ref="similarShelfRef"
        class="no-scrollbar -mx-4 flex gap-4 overflow-x-auto px-4 pb-2 sm:mx-0 sm:gap-5 sm:px-0"
      >
        <div
          v-for="sim in similarItems"
          :key="sim.Id"
          class="w-[152px] shrink-0 sm:w-[174px]"
        >
          <PosterCard
            :item="sim"
            @select="handleSelectRelatedItem"
            @quick-play="handleQuickPlayRelated"
          />
        </div>
      </div>
    </section>

    <!-- Built-in Person Filmography Floating Glass Modal -->
    <Teleport to="body">
      <div
        v-if="selectedPerson"
        role="dialog"
        aria-modal="true"
        class="glass-modal-backdrop fixed inset-0 z-[85] flex items-center justify-center p-4 backdrop-blur-lg"
        @click.self="closePersonFilmography"
      >
        <div
          class="modal-surface glass-modal flex max-h-[86dvh] w-full max-w-4xl flex-col overflow-hidden rounded-[28px]"
        >
          <!-- Modal Header -->
          <div class="flex items-center justify-between gap-4 border-b border-white/[0.08] px-6 py-4 sm:px-7 sm:py-5">
            <div class="flex min-w-0 items-center gap-3.5">
              <div class="glass-avatar-ring h-12 w-12 shrink-0 overflow-hidden rounded-full">
                <img
                  v-if="
                    getPersonAvatarUrl(selectedPerson) &&
                    !brokenPersonIds[getPersonKey(selectedPerson)]
                  "
                  :src="getPersonAvatarUrl(selectedPerson)"
                  :alt="selectedPerson.Name"
                  class="h-full w-full object-cover object-top"
                  @error="markPersonAvatarBroken(selectedPerson)"
                />
                <div
                  v-else
                  class="flex h-full w-full items-center justify-center bg-[#E5B869]/15 text-base font-semibold text-[#E5B869]"
                >
                  {{ getPersonMonogram(selectedPerson.Name) }}
                </div>
              </div>
              <div class="min-w-0">
                <h3 class="truncate text-[16px] font-semibold text-[#EEF0F5]">
                  {{ selectedPerson.Name }}
                </h3>
                <p class="mt-0.5 text-xs text-[#8C93A4] tabular-nums">
                  {{ formatPersonRole(selectedPerson) }}
                  <span v-if="!filmographyLoading && !filmographyError">
                    · 影库收录 {{ filmographyItems.length }} 部作品
                  </span>
                </p>
              </div>
            </div>

            <button
              type="button"
              class="glass-close-circle flex h-9 w-9 shrink-0 items-center justify-center rounded-full"
              aria-label="关闭作品列表"
              @click="closePersonFilmography"
            >
              <X class="h-4 w-4" />
            </button>
          </div>

          <!-- Modal Body -->
          <div class="flex-1 space-y-5 overflow-y-auto px-6 py-5 sm:px-7 sm:py-6">
            <p
              v-if="personBio"
              class="glass-well line-clamp-3 rounded-[18px] px-4 py-3.5 text-xs leading-relaxed text-[#A0A7B7]"
            >
              {{ personBio }}
            </p>

            <div
              v-if="filmographyLoading"
              class="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-4"
            >
              <div
                v-for="n in 8"
                :key="n"
                class="skeleton-block aspect-[2/3] rounded-[16px] border border-white/[0.06] bg-white/[0.05]"
              />
            </div>

            <div
              v-else-if="filmographyError"
              class="glass-well rounded-[20px] border-[#E5484D]/30 p-6 text-center"
            >
              <AlertCircle class="mx-auto h-7 w-7 text-[#F28488]" :stroke-width="1.6" />
              <p class="mt-2 text-sm text-[#EEF0F5]">{{ filmographyError }}</p>
              <button
                type="button"
                class="gold-btn mt-4 inline-flex items-center gap-1.5 rounded-full px-5 py-2 text-xs font-semibold"
                @click="loadPersonFilmography(selectedPerson)"
              >
                <RefreshCw class="h-3.5 w-3.5" />
                <span>重新加载</span>
              </button>
            </div>

            <div
              v-else-if="filmographyItems.length === 0"
              class="glass-well rounded-[20px] p-8 text-center"
            >
              <Film class="mx-auto h-8 w-8 text-[#6F7687]" :stroke-width="1.5" />
              <p class="mt-2.5 text-sm font-medium text-[#EEF0F5]">影库暂未收录其他相关作品</p>
              <p class="mt-1 text-xs text-[#8C93A4]">
                该演职员目前在您的影库里仅关联了当前影片
              </p>
            </div>

            <div v-else class="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-4">
              <PosterCard
                v-for="work in filmographyItems"
                :key="work.Id"
                :item="work"
                @select="handleSelectRelatedItem"
                @quick-play="handleQuickPlayRelated"
              />
            </div>
          </div>
        </div>
      </div>
    </Teleport>

    <!-- Online Subtitle Search Modal -->
    <OnlineSubtitleModal
      :open="subtitleModalOpen"
      :item-id="subtitleTargetId"
      :item-title="subtitleTargetTitle"
      @close="subtitleModalOpen = false"
      @downloaded="refreshDetailSilently"
    />
  </div>
</template>

<style scoped>
.detail-hero-img {
  opacity: 0.52;
  filter: saturate(1.12);
}

.detail-hero-scrim {
  background:
    radial-gradient(ellipse at 25% 15%, rgba(229, 184, 105, 0.12), transparent 58%),
    linear-gradient(
      to bottom,
      rgba(10, 12, 16, 0.34) 0%,
      rgba(10, 12, 16, 0.68) 58%,
      var(--cas-canvas, #0a0c10) 100%
    );
}

.detail-ambient-fallback {
  background: radial-gradient(ellipse at top, rgba(229, 184, 105, 0.1), transparent 68%);
}

:global(html.light) .detail-hero-img {
  opacity: 0.42;
  filter: saturate(1.18);
}

:global(html.light) .detail-hero-scrim {
  background:
    radial-gradient(ellipse at 20% 10%, rgba(229, 184, 105, 0.18), transparent 56%),
    linear-gradient(
      to bottom,
      rgba(247, 245, 240, 0.34) 0%,
      rgba(247, 245, 240, 0.72) 60%,
      var(--cas-canvas, #f7f5f0) 100%
    );
}

:global(html.light) .detail-ambient-fallback {
  background: radial-gradient(ellipse at top, rgba(200, 147, 58, 0.12), transparent 68%);
}

.detail-back-pill {
  background: rgba(14, 18, 28, 0.56);
  backdrop-filter: blur(20px) saturate(150%);
  -webkit-backdrop-filter: blur(20px) saturate(150%);
  border: 1px solid rgba(255, 255, 255, 0.16);
  color: #eef0f5;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.18),
    0 10px 24px -12px rgba(0, 0, 0, 0.65);
  transition:
    background-color 150ms ease,
    border-color 150ms ease,
    transform 120ms ease;
}

.detail-back-pill:hover {
  background: rgba(24, 30, 44, 0.72);
  border-color: rgba(255, 255, 255, 0.26);
}

.detail-back-pill:active {
  transform: scale(0.97);
}

:global(html.light) .detail-back-pill {
  background: rgba(255, 254, 251, 0.68);
  border-color: rgba(255, 255, 255, 0.86);
  color: #1c1917;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.96),
    0 10px 24px -12px rgba(28, 25, 23, 0.24),
    0 1px 3px rgba(28, 25, 23, 0.08);
}

:global(html.light) .detail-back-pill:hover {
  background: rgba(255, 255, 255, 0.9);
}

.detail-poster-frame {
  background: rgba(18, 22, 32, 0.72);
  border: 1px solid rgba(255, 255, 255, 0.15);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.18),
    0 24px 56px -18px rgba(0, 0, 0, 0.75);
}

:global(html.light) .detail-poster-frame {
  background: rgba(255, 255, 255, 0.85);
  border-color: rgba(255, 255, 255, 0.9);
  box-shadow:
    0 24px 54px -18px rgba(28, 25, 23, 0.34),
    0 2px 8px rgba(28, 25, 23, 0.08);
}

.detail-glass-deck {
  background: rgba(14, 18, 28, 0.44);
  backdrop-filter: blur(24px) saturate(155%);
  -webkit-backdrop-filter: blur(24px) saturate(155%);
  border: 1px solid rgba(255, 255, 255, 0.13);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.18),
    0 24px 60px -24px rgba(0, 0, 0, 0.72);
}

:global(html.light) .detail-glass-deck {
  background: rgba(255, 254, 250, 0.54);
  backdrop-filter: blur(24px) saturate(170%);
  -webkit-backdrop-filter: blur(24px) saturate(170%);
  border-color: rgba(255, 255, 255, 0.84);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.96),
    0 20px 52px -22px rgba(28, 25, 23, 0.2),
    0 2px 6px rgba(28, 25, 23, 0.06);
}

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

.glass-cast-card:hover {
  border-color: rgba(229, 184, 105, 0.48);
}

:global(html.light) .glass-cast-card:hover {
  background: rgba(255, 255, 255, 0.88);
  border-color: rgba(184, 132, 50, 0.5);
}

.glass-well {
  background: rgba(255, 255, 255, 0.045);
  border: 1px solid rgba(255, 255, 255, 0.09);
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.08);
}

.glass-well-interactive:hover {
  background: rgba(255, 255, 255, 0.085);
  border-color: rgba(255, 255, 255, 0.18);
}

:global(html.light) .glass-well {
  background: rgba(255, 255, 255, 0.58);
  border-color: rgba(28, 25, 23, 0.08);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.9),
    0 4px 14px -8px rgba(28, 25, 23, 0.08);
}

:global(html.light) .glass-well-interactive:hover {
  background: rgba(255, 255, 255, 0.86);
  border-color: rgba(28, 25, 23, 0.18);
}

.glass-card-active {
  background: rgba(229, 184, 105, 0.12);
  border: 1px solid rgba(229, 184, 105, 0.48);
  box-shadow:
    inset 0 1px 0 rgba(255, 240, 200, 0.24),
    0 10px 26px -16px rgba(229, 184, 105, 0.35);
}

:global(html.light) .glass-card-active {
  background: rgba(255, 250, 238, 0.88);
  border-color: rgba(184, 132, 50, 0.52);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.96),
    0 8px 22px -12px rgba(184, 132, 50, 0.24);
}

.glass-meta-chip {
  background: rgba(255, 255, 255, 0.075);
  border: 1px solid rgba(255, 255, 255, 0.1);
}

:global(html.light) .glass-meta-chip {
  background: rgba(255, 255, 255, 0.66);
  border-color: rgba(28, 25, 23, 0.09);
}

.glass-avatar-ring {
  background: rgba(255, 255, 255, 0.06);
  border: 1px solid rgba(255, 255, 255, 0.13);
}

:global(html.light) .glass-avatar-ring {
  background: rgba(28, 25, 23, 0.05);
  border-color: rgba(28, 25, 23, 0.1);
}

.glass-pill,
.glass-close-circle {
  background: rgba(255, 255, 255, 0.075);
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
  border: 1px solid rgba(255, 255, 255, 0.13);
  color: #e4e7f0;
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.14);
  transition:
    background-color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    border-color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    color 150ms cubic-bezier(0.22, 1, 0.36, 1),
    transform 120ms cubic-bezier(0.22, 1, 0.36, 1);
}

.glass-pill:hover:not(:disabled),
.glass-close-circle:hover:not(:disabled) {
  background: rgba(255, 255, 255, 0.14);
  border-color: rgba(255, 255, 255, 0.24);
  color: #ffffff;
}

.glass-pill:active:not(:disabled),
.glass-close-circle:active:not(:disabled) {
  transform: scale(0.97);
}

.glass-pill:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

:global(html.light) .glass-pill,
:global(html.light) .glass-close-circle {
  background: rgba(255, 255, 255, 0.72);
  border-color: rgba(28, 25, 23, 0.11);
  color: #292524;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.94),
    0 3px 10px -4px rgba(28, 25, 23, 0.09);
}

:global(html.light) .glass-pill:hover:not(:disabled),
:global(html.light) .glass-close-circle:hover:not(:disabled) {
  background: rgba(255, 255, 255, 0.94);
  border-color: rgba(28, 25, 23, 0.2);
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

.glass-pill-rose {
  background: rgba(229, 72, 77, 0.16);
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
  border: 1px solid rgba(242, 132, 136, 0.45);
  color: #f6a0a3;
  box-shadow: inset 0 1px 0 rgba(255, 220, 220, 0.16);
}

:global(html.light) .glass-pill-rose {
  background: rgba(254, 242, 242, 0.84);
  border-color: rgba(220, 38, 38, 0.34);
  color: #b91c1c;
}

.glass-pill-emerald {
  background: rgba(76, 195, 138, 0.15);
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
  border: 1px solid rgba(76, 195, 138, 0.44);
  color: #63d49e;
  box-shadow: inset 0 1px 0 rgba(210, 255, 235, 0.16);
}

:global(html.light) .glass-pill-emerald {
  background: rgba(240, 253, 244, 0.86);
  border-color: rgba(22, 163, 74, 0.36);
  color: #15803d;
}

.glass-select {
  background: rgba(255, 255, 255, 0.07);
  border: 1px solid rgba(255, 255, 255, 0.12);
  color: #eef0f5;
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.1);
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
  border-color: rgba(28, 25, 23, 0.12);
  color: #1c1917;
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.94);
}

:global(html.light) .glass-select option {
  background-color: #ffffff;
  color: #1c1917;
}

.glass-modal-backdrop {
  background: rgba(6, 8, 12, 0.64);
}

:global(html.light) .glass-modal-backdrop {
  background: rgba(28, 25, 23, 0.34);
}

.glass-modal {
  background: rgba(16, 20, 30, 0.78);
  backdrop-filter: blur(24px) saturate(155%);
  -webkit-backdrop-filter: blur(24px) saturate(155%);
  border: 1px solid rgba(255, 255, 255, 0.13);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.18),
    0 32px 84px -20px rgba(0, 0, 0, 0.8);
}

:global(html.light) .glass-modal {
  background: rgba(255, 254, 250, 0.82);
  backdrop-filter: blur(24px) saturate(170%);
  -webkit-backdrop-filter: blur(24px) saturate(170%);
  border-color: rgba(255, 255, 255, 0.86);
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.98),
    0 28px 72px -18px rgba(28, 25, 23, 0.24),
    0 2px 8px rgba(28, 25, 23, 0.06);
}
</style>
