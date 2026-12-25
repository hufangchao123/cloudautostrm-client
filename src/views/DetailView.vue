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
  <div ref="detailRootRef" class="relative min-h-full pb-12">
    <!-- Backdrop Header -->
    <div class="relative overflow-hidden">
      <div v-if="backdropUrl" class="absolute inset-0">
        <img :src="backdropUrl" :alt="item?.Name" class="detail-backdrop-img h-full w-full object-cover opacity-35" />
        <div class="detail-backdrop-scrim absolute inset-0 bg-gradient-to-b from-[#0A0C10]/55 via-[#0A0C10]/85 to-[#0A0C10]" />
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
          <div class="skeleton-block h-72 w-48 shrink-0 rounded-[12px] bg-[#12151C]" />
          <div class="flex-1 space-y-4">
            <div class="skeleton-block h-9 w-2/3 rounded-[10px] bg-[#12151C]" />
            <div class="skeleton-block h-24 w-full rounded-[10px] bg-[#12151C]" />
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

            <!-- Primary & Quick Action Buttons -->
            <div class="flex flex-wrap items-center gap-2.5 pt-1">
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
                class="ghost-btn flex h-10 items-center gap-2 rounded-[10px] px-3.5 text-sm"
                :disabled="item.Type === 'Series' && !nextEpisodeToPlay"
                @click="handleCopyLink"
              >
                <Copy class="h-4 w-4" />
                <span>复制直链</span>
              </button>

              <!-- Favorite Toggle -->
              <button
                type="button"
                class="flex h-10 items-center gap-1.5 rounded-[10px] px-3.5 text-sm font-medium transition-colors"
                :class="
                  isFavorite
                    ? 'border border-[#E5484D]/45 bg-[#E5484D]/12 text-[#F28488]'
                    : 'ghost-btn'
                "
                :disabled="favoriteBusy"
                :title="isFavorite ? '点击取消收藏' : '加入我的收藏'"
                @click="handleToggleFavorite"
              >
                <Heart class="h-4 w-4" :class="{ 'fill-current': isFavorite }" />
                <span>{{ isFavorite ? '已收藏' : '收藏' }}</span>
              </button>

              <!-- Mark Played Toggle -->
              <button
                type="button"
                class="flex h-10 items-center gap-1.5 rounded-[10px] px-3.5 text-sm font-medium transition-colors"
                :class="
                  isPlayed
                    ? 'border border-[#4CC38A]/45 bg-[#4CC38A]/12 text-[#4CC38A]'
                    : 'ghost-btn'
                "
                :disabled="playedBusy"
                :title="isPlayed ? '点击取消已看状态' : '标记为已看完'"
                @click="handleTogglePlayed"
              >
                <CheckCircle2 v-if="isPlayed" class="h-4 w-4" />
                <Check v-else class="h-4 w-4" />
                <span>{{ isPlayed ? '已看完' : '标为已看' }}</span>
              </button>

              <!-- Online Subtitle Search -->
              <button
                type="button"
                class="ghost-btn flex h-10 items-center gap-1.5 rounded-[10px] px-3.5 text-sm"
                :disabled="item.Type === 'Series' && !activeSubtitleEpisode"
                :title="
                  item.Type === 'Series' && activeSubtitleEpisode
                    ? `为第 ${activeSubtitleEpisode.IndexNumber ?? 1} 集在线搜寻字幕`
                    : '从影库在线搜寻并挂载外挂字幕'
                "
                @click="handleOpenOnlineSubtitle()"
              >
                <Subtitles class="h-4 w-4 text-[#E5B869]" />
                <span>在线搜字幕</span>
              </button>
            </div>
          </div>
        </div>
      </div>
    </div>

    <!-- Media Versions & Tracks Card -->
    <div v-if="item && mediaSources.length > 0" class="mx-auto mt-8 max-w-[1360px] px-5 sm:px-7">
      <div class="cinema-surface space-y-4 rounded-[14px] p-5">
        <div class="flex flex-wrap items-center justify-between gap-2.5">
          <h2 class="flex items-center gap-2 text-sm font-semibold text-[#EEF0F5]">
            <Layers class="h-4 w-4 text-[#8C93A4]" />
            <span>片源版本与音轨字幕</span>
          </h2>

          <div v-if="activeSourceBadges.length > 0" class="flex flex-wrap items-center gap-1.5">
            <span
              v-for="badge in activeSourceBadges"
              :key="badge.label"
              class="rounded-[6px] px-2 py-0.5 text-[11px] tabular-nums"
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
            class="min-w-[min(14rem,100%)] rounded-[12px] border px-3.5 py-2.5 text-left text-xs transition-colors"
            :class="
              activeSource?.Id === src.Id
                ? 'border-[#E5B869]/45 bg-[#181C26] text-[#F3D396]'
                : 'border-white/[0.06] bg-[#0F1218] text-[#A0A7B7] hover:border-white/[0.14]'
            "
            @click="selectedSourceId = src.Id"
          >
            <p class="truncate font-medium">{{ src.Name || `版本 ${idx + 1}` }}</p>
            <div class="mt-1.5 flex flex-wrap items-center gap-1">
              <span
                v-for="badge in extractSourceSpecBadges(src)"
                :key="badge.label"
                class="rounded-[5px] px-1.5 py-0.5 text-[10.5px] leading-tight tabular-nums"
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
            <p v-if="activeSource?.Size || activeSource?.Bitrate" class="mt-1 text-[11px] text-[#7E8597] tabular-nums">
              <span v-if="activeSource?.Size">体积 {{ formatBytes(activeSource.Size) }}</span>
              <span v-if="activeSource?.Size && activeSource?.Bitrate"> · </span>
              <span v-if="activeSource?.Bitrate">码率 {{ formatBitrate(activeSource.Bitrate) }}</span>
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
            <div class="flex items-center justify-between gap-2">
              <p class="flex items-center gap-1.5 text-xs text-[#7E8597] tabular-nums">
                <Subtitles class="h-3.5 w-3.5" /> 字幕（{{ subtitleStreams.length }}）
              </p>
              <button
                type="button"
                class="text-[11px] font-medium text-[#E5B869] transition-opacity hover:opacity-80"
                @click="handleOpenOnlineSubtitle()"
              >
                在线搜字幕
              </button>
            </div>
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
      <div class="flex flex-wrap items-center justify-between gap-3">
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

        <!-- Per-episode online subtitle picker for Series -->
        <div v-if="episodes.length > 0" class="flex flex-wrap items-center gap-2">
          <select
            :value="activeSubtitleEpisode?.Id || ''"
            class="cinema-input h-8 max-w-[220px] rounded-[9px] px-2.5 text-xs"
            aria-label="选择要搜字幕的剧集"
            @change="selectedSeasonSubEpisodeId = ($event.target as HTMLSelectElement).value"
          >
            <option v-for="ep in episodes" :key="ep.Id" :value="ep.Id">
              第 {{ ep.IndexNumber ?? '?' }} 集 · {{ ep.Name || '未命名' }}
            </option>
          </select>
          <button
            type="button"
            class="ghost-btn flex h-8 items-center gap-1.5 rounded-[9px] px-3 text-xs"
            @click="handleOpenOnlineSubtitle(activeSubtitleEpisode)"
          >
            <Subtitles class="h-3.5 w-3.5 text-[#E5B869]" />
            <span>搜本集字幕</span>
          </button>
        </div>
      </div>

      <div v-if="episodesLoading" class="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4">
        <div v-for="n in 4" :key="n" class="skeleton-block aspect-video rounded-[14px] bg-[#12151C]" />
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

    <!-- Cast & Crew Section -->
    <section
      v-if="item && castAndCrew.length > 0"
      class="mx-auto mt-9 max-w-[1360px] space-y-3.5 px-5 sm:px-7"
    >
      <div class="flex items-baseline justify-between gap-2">
        <h2 class="flex items-center gap-2 text-[16px] font-semibold text-[#EEF0F5]">
          <Users class="h-4 w-4 text-[#E5B869]" />
          <span>演职员</span>
        </h2>
        <span class="text-xs text-[#7E8597]">点击演职员可查看影库中参演的全部作品</span>
      </div>

      <div class="no-scrollbar flex gap-3.5 overflow-x-auto pb-2">
        <button
          v-for="person in castAndCrew"
          :key="getPersonKey(person)"
          type="button"
          class="group flex w-[112px] shrink-0 flex-col items-center rounded-[14px] border border-white/[0.06] bg-[#12151C] px-2.5 py-3.5 text-center transition-all duration-150 hover:-translate-y-0.5 hover:border-[#E5B869]/45 sm:w-[124px]"
          @click="openPersonFilmography(person)"
        >
          <div
            class="relative h-16 w-16 overflow-hidden rounded-full border border-white/[0.08] bg-[#0F1218] transition-colors group-hover:border-[#E5B869]/50 sm:h-[72px] sm:w-[72px]"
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
            class="mt-2.5 w-full truncate text-[12.5px] font-medium text-[#EEF0F5] transition-colors group-hover:text-[#F3D396]"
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
      class="mx-auto mt-9 max-w-[1360px] space-y-3.5 px-5 sm:px-7"
    >
      <div class="flex items-center justify-between gap-3">
        <div class="flex items-baseline gap-2.5">
          <h2 class="text-[16px] font-semibold text-[#EEF0F5]">相似推荐</h2>
          <span class="hidden text-xs text-[#7E8597] sm:inline">根据题材与风格为您推荐</span>
        </div>

        <div v-if="similarItems.length > 4" class="hidden items-center gap-1.5 sm:flex">
          <button
            type="button"
            class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[8px]"
            aria-label="向左滚动相似推荐"
            @click="scrollSimilarShelf('left')"
          >
            <ChevronLeft class="h-4 w-4" />
          </button>
          <button
            type="button"
            class="ghost-btn flex h-7 w-7 items-center justify-center rounded-[8px]"
            aria-label="向右滚动相似推荐"
            @click="scrollSimilarShelf('right')"
          >
            <ChevronRight class="h-4 w-4" />
          </button>
        </div>
      </div>

      <div v-if="similarLoading && similarItems.length === 0" class="no-scrollbar flex gap-4 overflow-x-auto pb-1">
        <div
          v-for="n in 6"
          :key="n"
          class="skeleton-block aspect-[2/3] w-[152px] shrink-0 rounded-[12px] bg-[#12151C] sm:w-[172px]"
        />
      </div>

      <div
        v-else
        ref="similarShelfRef"
        class="no-scrollbar flex gap-4 overflow-x-auto pb-2"
      >
        <div
          v-for="sim in similarItems"
          :key="sim.Id"
          class="w-[152px] shrink-0 sm:w-[172px]"
        >
          <PosterCard
            :item="sim"
            @select="handleSelectRelatedItem"
            @quick-play="handleQuickPlayRelated"
          />
        </div>
      </div>
    </section>

    <!-- Built-in Person Filmography Modal -->
    <Teleport to="body">
      <div
        v-if="selectedPerson"
        class="fixed inset-0 z-[85] flex items-center justify-center bg-black/72 p-4 backdrop-blur-md"
        @click.self="closePersonFilmography"
      >
        <div
          class="modal-surface flex max-h-[86dvh] w-full max-w-4xl flex-col overflow-hidden rounded-[24px] shadow-cinema sm:rounded-[28px]"
        >
          <!-- Modal Header -->
          <div class="flex items-center justify-between gap-4 border-b border-white/[0.06] px-6 py-4">
            <div class="flex min-w-0 items-center gap-3.5">
              <div
                class="h-12 w-12 shrink-0 overflow-hidden rounded-full border border-white/[0.1] bg-[#0F1218]"
              >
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
              class="shrink-0 rounded-[9px] p-1.5 text-[#8C93A4] transition-colors hover:bg-white/[0.08] hover:text-[#EEF0F5]"
              aria-label="关闭作品列表"
              @click="closePersonFilmography"
            >
              <X class="h-4 w-4" />
            </button>
          </div>

          <!-- Modal Body -->
          <div class="flex-1 space-y-5 overflow-y-auto px-6 py-5">
            <p
              v-if="personBio"
              class="line-clamp-3 rounded-[12px] border border-white/[0.06] bg-[#12151C] px-4 py-3 text-xs leading-relaxed text-[#A0A7B7]"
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
                class="skeleton-block aspect-[2/3] rounded-[12px] bg-[#12151C]"
              />
            </div>

            <div
              v-else-if="filmographyError"
              class="rounded-[14px] border border-[#E5484D]/25 bg-[#12151C] p-6 text-center"
            >
              <AlertCircle class="mx-auto h-7 w-7 text-[#F28488]" :stroke-width="1.6" />
              <p class="mt-2 text-sm text-[#EEF0F5]">{{ filmographyError }}</p>
              <button
                type="button"
                class="gold-btn mt-4 inline-flex items-center gap-1.5 rounded-[10px] px-4 py-2 text-xs"
                @click="loadPersonFilmography(selectedPerson)"
              >
                <RefreshCw class="h-3.5 w-3.5" />
                <span>重新加载</span>
              </button>
            </div>

            <div
              v-else-if="filmographyItems.length === 0"
              class="rounded-[14px] border border-white/[0.06] bg-[#12151C] p-8 text-center"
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
