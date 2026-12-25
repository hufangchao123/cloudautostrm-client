import { buildEmbyHeaders, normalizeBaseUrl } from '@/services/emby';
import type { EmbyAuthContext } from '@/services/emby';
import { platformRequest } from '@/services/platform';
import type { EmbyItem, EmbyMediaSource, EmbyMediaStream } from '@/types/media';

export type VideoSpecFilter = 'all' | '4k' | 'hdr' | 'dv';

export type WatchStatusFilter = 'all' | 'unplayed' | 'played' | 'favorite';

export interface LibraryFilterOptions {
  parentId?: string;
  includeTypes?: string;
  genre?: string;
  year?: string;
  videoSpec?: VideoSpecFilter;
  watchFilter?: WatchStatusFilter;
  sortBy?: string;
  sortOrder?: 'Ascending' | 'Descending';
  startIndex?: number;
  limit?: number;
}

export interface MediaBadgeInfo {
  is4K: boolean;
  isDV: boolean;
  isHDR: boolean;
  isAtmos: boolean;
  resolutionLabel: string;
  audioLabel: string;
}

export interface ItemChapter {
  name: string;
  startSec: number;
}

export interface RemoteSubtitleResult {
  Id: string;
  Name: string;
  Format: string;
  Language: string;
  ProviderName: string;
  DownloadCount?: number;
  CommunityRating?: number;
  IsHashMatch?: boolean;
}

export interface EmbyPersonRef {
  Id?: string;
  Name: string;
  PrimaryImageTag?: string;
}

const DEFAULT_ITEM_FIELDS =
  'PrimaryImageAspectRatio,CommunityRating,ProductionYear,Overview,MediaSources,UserData,Genres,RunTimeTicks';

function buildQueryUrl(
  baseUrl: string,
  path: string,
  params?: Record<string, string | number | boolean | undefined>
): string {
  const clean = normalizeBaseUrl(baseUrl);
  if (!clean) return '';
  const qs = new URLSearchParams();
  if (params) {
    for (const [k, v] of Object.entries(params)) {
      if (v !== undefined && v !== null && v !== '') {
        qs.set(k, String(v));
      }
    }
  }
  const query = qs.toString();
  return `${clean}${path}${query ? `?${query}` : ''}`;
}

async function extrasGet<T>(
  ctx: EmbyAuthContext,
  path: string,
  params?: Record<string, string | number | boolean | undefined>,
  opts?: { timeoutMs?: number; allow404Empty?: boolean }
): Promise<T | null> {
  const url = buildQueryUrl(ctx.baseUrl, path, params);
  if (!url) {
    throw new Error('影库线路地址无效，请检查当前线路设置');
  }
  const headers = await buildEmbyHeaders(ctx.accessToken);
  const res = await platformRequest<T>({
    url,
    method: 'GET',
    headers,
    timeoutMs: opts?.timeoutMs ?? 15000,
    responseType: 'json',
  });
  if (!res.ok) {
    if (opts?.allow404Empty && res.status === 404) {
      return null;
    }
    if (res.status === 401) {
      throw new Error('登录状态已失效，请重新登录');
    }
    throw new Error(res.error || '读取影库内容失败，请尝试切换其他线路');
  }
  return res.data;
}

function expandYearFilter(raw?: string): string | undefined {
  const clean = (raw || '').trim();
  if (!clean || clean === 'all') return undefined;

  if (/^\d{4}$/.test(clean)) {
    return clean;
  }

  const decadeMatch = clean.match(/^(\d{4})s$/i);
  if (decadeMatch) {
    const start = Number.parseInt(decadeMatch[1], 10);
    const list: number[] = [];
    for (let y = start; y <= start + 9; y += 1) {
      list.push(y);
    }
    return list.join(',');
  }

  const rangeMatch = clean.match(/^(\d{4})\s*[-–~]\s*(\d{4})$/);
  if (rangeMatch) {
    const a = Number.parseInt(rangeMatch[1], 10);
    const b = Number.parseInt(rangeMatch[2], 10);
    const lo = Math.min(a, b);
    const hi = Math.min(Math.max(a, b), lo + 49);
    const list: number[] = [];
    for (let y = lo; y <= hi; y += 1) {
      list.push(y);
    }
    return list.join(',');
  }

  return clean;
}

/**
 * 收藏或取消收藏影片/剧集。
 * isFavorite = true 发送收藏请求，false 发送取消收藏请求；返回操作是否成功。
 */
export async function toggleFavoriteItem(
  ctx: EmbyAuthContext,
  itemId: string,
  isFavorite: boolean
): Promise<boolean> {
  const clean = normalizeBaseUrl(ctx.baseUrl);
  if (!clean || !ctx.userId || !itemId) return false;

  const headers = await buildEmbyHeaders(ctx.accessToken);
  const res = await platformRequest({
    url: `${clean}/Users/${encodeURIComponent(ctx.userId)}/FavoriteItems/${encodeURIComponent(itemId)}`,
    method: isFavorite ? 'POST' : 'DELETE',
    headers,
    timeoutMs: 10000,
    responseType: 'json',
  });
  return Boolean(res.ok);
}

/**
 * 标记影片/剧集/分集为已看或未看。
 * isPlayed = true 标记已看，false 标记未看；返回操作是否成功。
 */
export async function togglePlayedItem(
  ctx: EmbyAuthContext,
  itemId: string,
  isPlayed: boolean
): Promise<boolean> {
  const clean = normalizeBaseUrl(ctx.baseUrl);
  if (!clean || !ctx.userId || !itemId) return false;

  const headers = await buildEmbyHeaders(ctx.accessToken);
  const res = await platformRequest({
    url: `${clean}/Users/${encodeURIComponent(ctx.userId)}/PlayedItems/${encodeURIComponent(itemId)}`,
    method: isPlayed ? 'POST' : 'DELETE',
    headers,
    timeoutMs: 10000,
    responseType: 'json',
  });
  return Boolean(res.ok);
}

/**
 * 获取同类推荐影片/剧集。
 */
export async function fetchSimilarItems(
  ctx: EmbyAuthContext,
  itemId: string,
  limit = 12
): Promise<EmbyItem[]> {
  if (!itemId || !normalizeBaseUrl(ctx.baseUrl)) return [];
  try {
    const data = await extrasGet<{ Items?: EmbyItem[] }>(
      ctx,
      `/Items/${encodeURIComponent(itemId)}/Similar`,
      {
        UserId: ctx.userId,
        Limit: limit,
        Fields: 'PrimaryImageAspectRatio,CommunityRating,ProductionYear,Overview,MediaSources,UserData',
        ImageTypeLimit: 1,
        EnableImageTypes: 'Primary,Backdrop',
      },
      { allow404Empty: true }
    );
    return Array.isArray(data?.Items) ? data.Items : [];
  } catch {
    return [];
  }
}

/**
 * 获取演职人员详细信息。
 */
export async function fetchPersonDetail(
  ctx: EmbyAuthContext,
  personId: string
): Promise<EmbyItem | null> {
  if (!personId || !ctx.userId || !normalizeBaseUrl(ctx.baseUrl)) return null;
  try {
    const data = await extrasGet<EmbyItem>(
      ctx,
      `/Users/${encodeURIComponent(ctx.userId)}/Items/${encodeURIComponent(personId)}`,
      {
        Fields: 'Overview,PremiereDate,ProductionLocations,PrimaryImageAspectRatio',
      },
      { allow404Empty: true }
    );
    return data && typeof data === 'object' ? data : null;
  } catch {
    return null;
  }
}

/**
 * 获取演职人员参演/执导作品列表。
 */
export async function fetchPersonFilmography(
  ctx: EmbyAuthContext,
  personId: string,
  limit = 36
): Promise<EmbyItem[]> {
  if (!personId || !ctx.userId || !normalizeBaseUrl(ctx.baseUrl)) return [];
  try {
    const data = await extrasGet<{ Items?: EmbyItem[] }>(
      ctx,
      `/Users/${encodeURIComponent(ctx.userId)}/Items`,
      {
        PersonIds: personId,
        Recursive: true,
        IncludeItemTypes: 'Movie,Series',
        SortBy: 'PremiereDate,ProductionYear',
        SortOrder: 'Descending',
        Limit: limit,
        Fields: DEFAULT_ITEM_FIELDS,
        ImageTypeLimit: 1,
        EnableImageTypes: 'Primary,Backdrop',
      },
      { allow404Empty: true }
    );
    return Array.isArray(data?.Items) ? data.Items : [];
  } catch {
    return [];
  }
}

/**
 * 获取片库下全部可用类型标签（如科幻、悬疑、动画等）。
 */
export async function fetchLibraryGenres(
  ctx: EmbyAuthContext,
  parentId?: string
): Promise<string[]> {
  if (!ctx.userId || !normalizeBaseUrl(ctx.baseUrl)) return [];
  try {
    const data = await extrasGet<{ Items?: Array<{ Name?: string }> }>(
      ctx,
      '/Genres',
      {
        UserId: ctx.userId,
        ParentId: parentId || undefined,
        Recursive: true,
        IncludeItemTypes: 'Movie,Series',
        SortBy: 'SortName',
        SortOrder: 'Ascending',
      },
      { allow404Empty: true }
    );
    const seen = new Set<string>();
    const names: string[] = [];
    for (const entry of data?.Items || []) {
      const name = String(entry?.Name || '').trim();
      if (name && !seen.has(name)) {
        seen.add(name);
        names.push(name);
      }
    }
    return names;
  } catch {
    return [];
  }
}

/**
 * 获取影库合集（系列专题）。
 */
export async function fetchCollections(
  ctx: EmbyAuthContext,
  limit = 16
): Promise<EmbyItem[]> {
  if (!ctx.userId || !normalizeBaseUrl(ctx.baseUrl)) return [];
  try {
    const data = await extrasGet<{ Items?: EmbyItem[] }>(
      ctx,
      `/Users/${encodeURIComponent(ctx.userId)}/Items`,
      {
        IncludeItemTypes: 'BoxSet',
        Recursive: true,
        SortBy: 'DateCreated',
        SortOrder: 'Descending',
        Limit: limit,
        Fields: 'PrimaryImageAspectRatio,Overview,ChildCount,ProductionYear,CommunityRating,Genres,UserData',
        ImageTypeLimit: 1,
        EnableImageTypes: 'Primary,Backdrop,Thumb',
      },
      { allow404Empty: true }
    );
    return Array.isArray(data?.Items) ? data.Items : [];
  } catch {
    return [];
  }
}

/**
 * 提取影片画质与音效徽章信息（4K / 杜比视界 / HDR / 杜比全景声 / 音轨类型）。
 */
export function extractMediaBadges(item: EmbyItem): MediaBadgeInfo {
  const sources: EmbyMediaSource[] = Array.isArray(item?.MediaSources) ? item.MediaSources : [];

  let is4K = false;
  let isDV = false;
  let isHDR = false;
  let isAtmos = false;
  let maxWidth = 0;
  let maxHeight = 0;
  let resFromText = '';

  let hasDtsX = false;
  let hasTrueHd = false;
  let hasDtsHd = false;
  let hasDts = false;
  let hasDolbyDigital = false;
  let hasLossless = false;
  let maxAudioChannels = 0;

  for (const src of sources) {
    if (!src) continue;
    const fileText = `${src.Name || ''} ${src.Path || ''}`;

    if (/(?:^|[\s._\-[\]()/])(8k|4320p?)(?:$|[\s._\-[\]()/])/i.test(fileText)) {
      is4K = true;
      resFromText = '8K';
    } else if (/(?:^|[\s._\-[\]()/])(4k|2160p?|uhd)(?:$|[\s._\-[\]()/])/i.test(fileText)) {
      is4K = true;
      if (resFromText !== '8K') resFromText = '4K';
    } else if (/(?:^|[\s._\-[\]()/])(1080[pi]?|fhd)(?:$|[\s._\-[\]()/])/i.test(fileText)) {
      if (!resFromText) resFromText = '1080P';
    } else if (/(?:^|[\s._\-[\]()/])720p?(?:$|[\s._\-[\]()/])/i.test(fileText)) {
      if (!resFromText) resFromText = '720P';
    }

    if (/(?:^|[\s._\-[\]()/])(dovi|dolby[\s._-]*vision|dv)(?:$|[\s._\-[\]()/])/i.test(fileText)) {
      isDV = true;
    }
    if (/(?:^|[\s._\-[\]()/])(hdr10\+?|hdr10plus|hdr|hlg)(?:$|[\s._\-[\]()/])/i.test(fileText)) {
      isHDR = true;
    }
    if (/(?:^|[\s._\-[\]()/])(atmos|dolby[\s._-]*atmos)(?:$|[\s._\-[\]()/])/i.test(fileText)) {
      isAtmos = true;
    }
    if (/(?:^|[\s._\-[\]()/])dts[\s._:-]*x(?:$|[\s._\-[\]()/])/i.test(fileText)) {
      hasDtsX = true;
    } else if (/(?:^|[\s._\-[\]()/])truehd(?:$|[\s._\-[\]()/])/i.test(fileText)) {
      hasTrueHd = true;
    } else if (/(?:^|[\s._\-[\]()/])dts[\s._-]*hd(?:$|[\s._\-[\]()/])/i.test(fileText)) {
      hasDtsHd = true;
    } else if (/(?:^|[\s._\-[\]()/])dts(?:$|[\s._\-[\]()/])/i.test(fileText)) {
      hasDts = true;
    } else if (/(?:^|[\s._\-[\]()/])(ddp|dd\+|eac-?3|e-ac-?3|ac-?3|dd5\.1)(?:$|[\s._\-[\]()/])/i.test(fileText)) {
      hasDolbyDigital = true;
    }

    const streams: EmbyMediaStream[] = Array.isArray(src.MediaStreams) ? src.MediaStreams : [];
    for (const s of streams) {
      if (!s) continue;
      const streamType = String(s.Type || '').toLowerCase();

      if (streamType === 'video') {
        if (typeof s.Width === 'number' && s.Width > maxWidth) maxWidth = s.Width;
        if (typeof s.Height === 'number' && s.Height > maxHeight) maxHeight = s.Height;

        const videoRange = String(s.VideoRange || '').trim();
        const videoRangeType = String(s.VideoRangeType || '').trim();
        const colorTransfer = String(s.ColorTransfer || '').trim().toLowerCase();
        const videoMeta = [s.Codec, s.Profile, s.DisplayTitle, s.Title, videoRange, videoRangeType]
          .filter(Boolean)
          .join(' ');

        if (/(?:dolby[\s._-]*vision|dovi|dvhe|dvh1|(?:^|[\s._\-[\]()/])dv(?:$|[\s._\-[\]()/]))/i.test(videoMeta)) {
          isDV = true;
        }

        const isPureDoviOnly =
          videoRangeType !== '' &&
          /^dovi$/i.test(videoRangeType) &&
          !/(hdr10|hlg)/i.test(`${s.DisplayTitle || ''} ${s.Title || ''}`);

        if (
          /(?:hdr10\+?|hdr10plus|hlg)/i.test(videoMeta) ||
          colorTransfer === 'smpte2084' ||
          colorTransfer === 'arib-std-b67' ||
          (!isPureDoviOnly && /(?:^|[\s._\-[\]()/])hdr(?:$|[\s._\-[\]()/])/i.test(videoMeta))
        ) {
          isHDR = true;
        }

        if (/(?:^|[\s._\-[\]()/])(4k|2160p?|uhd)(?:$|[\s._\-[\]()/])/i.test(videoMeta)) {
          is4K = true;
          if (resFromText !== '8K') resFromText = '4K';
        }
      } else if (streamType === 'audio') {
        if (typeof s.Channels === 'number' && s.Channels > maxAudioChannels) {
          maxAudioChannels = s.Channels;
        }
        const audioMeta = [s.Codec, s.Profile, s.DisplayTitle, s.Title].filter(Boolean).join(' ');

        if (/\batmos\b|dolby[\s._-]*atmos/i.test(audioMeta)) {
          isAtmos = true;
        }
        if (/dts[\s._:-]*x/i.test(audioMeta)) {
          hasDtsX = true;
        }
        if (/\b(truehd|mlp)\b/i.test(audioMeta)) {
          hasTrueHd = true;
        }
        if (/dts[\s._-]*hd/i.test(audioMeta)) {
          hasDtsHd = true;
        } else if (/\b(dts|dca)\b/i.test(audioMeta)) {
          hasDts = true;
        }
        if (/\b(eac3|ec-?3|e-ac-?3|ac3|ac-3|ddp|dolby\s*digital)\b/i.test(audioMeta)) {
          hasDolbyDigital = true;
        }
        if (/\b(flac|alac|pcm_s\w+|pcm)\b/i.test(audioMeta)) {
          hasLossless = true;
        }
      }
    }
  }

  let resolutionLabel = '';
  if (maxWidth >= 7000 || maxHeight >= 4000) {
    is4K = true;
    resolutionLabel = '8K';
  } else if (maxWidth >= 3600 || maxHeight >= 2000) {
    is4K = true;
    resolutionLabel = '4K';
  } else if (maxWidth >= 1800 || maxHeight >= 1000) {
    resolutionLabel = '1080P';
  } else if (maxWidth >= 1200 || maxHeight >= 680) {
    resolutionLabel = '720P';
  } else if (maxWidth > 0 || maxHeight > 0) {
    resolutionLabel = '标清';
  } else if (resFromText) {
    resolutionLabel = resFromText;
  }

  let audioLabel = '';
  if (isAtmos) {
    audioLabel = '杜比全景声';
  } else if (hasDtsX) {
    audioLabel = 'DTS:X';
  } else if (hasTrueHd) {
    audioLabel = 'TrueHD';
  } else if (hasDtsHd) {
    audioLabel = 'DTS-HD';
  } else if (hasDts) {
    audioLabel = 'DTS';
  } else if (hasDolbyDigital) {
    if (maxAudioChannels >= 8) {
      audioLabel = '杜比 7.1';
    } else if (maxAudioChannels >= 6) {
      audioLabel = '杜比 5.1';
    } else {
      audioLabel = '杜比音效';
    }
  } else if (hasLossless) {
    audioLabel = '无损音轨';
  } else if (maxAudioChannels >= 8) {
    audioLabel = '7.1 声道';
  } else if (maxAudioChannels >= 6) {
    audioLabel = '5.1 声道';
  }

  return {
    is4K,
    isDV,
    isHDR,
    isAtmos,
    resolutionLabel,
    audioLabel,
  };
}

/**
 * 多维筛选片库内容（支持分类、类型、年份、画质规格、观看状态、随机排序等）。
 */
export async function fetchFilteredLibraryItems(
  ctx: EmbyAuthContext,
  opts: LibraryFilterOptions = {}
): Promise<{ items: EmbyItem[]; totalCount: number }> {
  const limit = opts.limit && opts.limit > 0 ? opts.limit : 36;
  const startIndex = opts.startIndex && opts.startIndex > 0 ? opts.startIndex : 0;
  const videoSpec: VideoSpecFilter = opts.videoSpec || 'all';
  const watchFilter: WatchStatusFilter = opts.watchFilter || 'all';

  let filtersParam: string | undefined;
  if (watchFilter === 'unplayed') {
    filtersParam = 'IsUnplayed';
  } else if (watchFilter === 'played') {
    filtersParam = 'IsPlayed';
  } else if (watchFilter === 'favorite') {
    filtersParam = 'IsFavorite';
  }

  const needsClientVideoRefine = videoSpec === 'hdr' || videoSpec === 'dv';
  const requestLimit = needsClientVideoRefine
    ? Math.min(Math.max(limit * 5, 180), 250)
    : limit;

  const params: Record<string, string | number | boolean | undefined> = {
    ParentId: opts.parentId || undefined,
    Recursive: true,
    IncludeItemTypes: opts.includeTypes || 'Movie,Series',
    SortBy: opts.sortBy || 'DateCreated,SortName',
    SortOrder: opts.sortOrder || 'Descending',
    StartIndex: startIndex,
    Limit: requestLimit,
    Genres: opts.genre && opts.genre !== 'all' ? opts.genre : undefined,
    Years: expandYearFilter(opts.year),
    Filters: filtersParam,
    Is4K: videoSpec === '4k' ? true : undefined,
    Fields: DEFAULT_ITEM_FIELDS,
    ImageTypeLimit: 1,
    EnableImageTypes: 'Primary,Backdrop',
  };

  const data = await extrasGet<{ Items?: EmbyItem[]; TotalRecordCount?: number }>(
    ctx,
    `/Users/${encodeURIComponent(ctx.userId)}/Items`,
    params
  );

  const rawItems = Array.isArray(data?.Items) ? data.Items : [];
  const rawTotal = data?.TotalRecordCount ?? rawItems.length;

  if (!needsClientVideoRefine) {
    return {
      items: rawItems,
      totalCount: rawTotal,
    };
  }

  const refined = rawItems.filter((item) => {
    const badges = extractMediaBadges(item);
    if (videoSpec === 'dv') return badges.isDV;
    return badges.isHDR || badges.isDV;
  });

  return {
    items: refined,
    totalCount: refined.length,
  };
}

/**
 * 读取影片章节信息（可用于跳过片头/片尾及章节定位）。
 */
export async function fetchItemChapters(
  ctx: EmbyAuthContext,
  itemId: string
): Promise<ItemChapter[]> {
  if (!itemId || !ctx.userId || !normalizeBaseUrl(ctx.baseUrl)) return [];
  try {
    const data = await extrasGet<{
      Chapters?: Array<{ Name?: string; StartPositionTicks?: number; MarkerType?: string }>;
    }>(
      ctx,
      `/Users/${encodeURIComponent(ctx.userId)}/Items/${encodeURIComponent(itemId)}`,
      {
        Fields: 'Chapters',
      },
      { allow404Empty: true, timeoutMs: 10000 }
    );
    const raw = Array.isArray(data?.Chapters) ? data.Chapters : [];
    const chapters: ItemChapter[] = [];

    raw.forEach((ch, idx) => {
      const ticks = ch?.StartPositionTicks;
      if (typeof ticks !== 'number' || !Number.isFinite(ticks) || ticks < 0) return;

      let name = String(ch.Name || '').trim();
      if (!name) {
        const marker = String(ch.MarkerType || '').toLowerCase();
        if (marker === 'introstart') name = '片头开始';
        else if (marker === 'introend') name = '片头结束';
        else if (marker === 'creditsstart') name = '片尾开始';
        else name = `第 ${idx + 1} 章`;
      }

      chapters.push({
        name,
        startSec: Math.max(0, Math.round(ticks / 10_000_000)),
      });
    });

    chapters.sort((a, b) => a.startSec - b.startSec);
    return chapters;
  } catch {
    return [];
  }
}

/**
 * 在线搜索影库配置的远程字幕列表。
 */
export async function searchRemoteSubtitles(
  ctx: EmbyAuthContext,
  itemId: string,
  language = 'chi'
): Promise<RemoteSubtitleResult[]> {
  if (!itemId || !normalizeBaseUrl(ctx.baseUrl)) return [];
  const lang = (language || 'chi').trim() || 'chi';
  const url = buildQueryUrl(
    ctx.baseUrl,
    `/Items/${encodeURIComponent(itemId)}/RemoteSearch/Subtitles/${encodeURIComponent(lang)}`
  );
  const headers = await buildEmbyHeaders(ctx.accessToken);
  const res = await platformRequest<unknown[]>({
    url,
    method: 'GET',
    headers,
    timeoutMs: 20000,
    responseType: 'json',
  });

  if (!res.ok) {
    if (res.status === 404) return [];
    if (res.status === 401) {
      throw new Error('登录状态已失效，请重新登录');
    }
    if (res.status === 403) {
      throw new Error('当前账号暂无在线搜索字幕权限');
    }
    throw new Error(res.error || '在线搜索字幕失败，请确认影库已开启字幕插件');
  }

  const list = Array.isArray(res.data) ? res.data : [];
  const results: RemoteSubtitleResult[] = [];

  for (const raw of list) {
    if (!raw || typeof raw !== 'object') continue;
    const rec = raw as Record<string, unknown>;
    const id = String(rec.Id || '').trim();
    if (!id) continue;
    results.push({
      Id: id,
      Name: String(rec.Name || '未命名字幕').trim(),
      Format: String(rec.Format || 'srt').trim(),
      Language: String(rec.Language || lang).trim(),
      ProviderName: String(rec.ProviderName || '在线字幕源').trim(),
      DownloadCount: typeof rec.DownloadCount === 'number' ? rec.DownloadCount : undefined,
      CommunityRating: typeof rec.CommunityRating === 'number' ? rec.CommunityRating : undefined,
      IsHashMatch: typeof rec.IsHashMatch === 'boolean' ? rec.IsHashMatch : undefined,
    });
  }

  return results;
}

/**
 * 通知影库下载并挂载指定的远程字幕。
 */
export async function downloadRemoteSubtitle(
  ctx: EmbyAuthContext,
  itemId: string,
  subtitleId: string
): Promise<{ ok: boolean; error?: string }> {
  const clean = normalizeBaseUrl(ctx.baseUrl);
  if (!clean || !itemId || !subtitleId) {
    return { ok: false, error: '字幕参数不完整，请重试' };
  }

  const headers = await buildEmbyHeaders(ctx.accessToken);
  const res = await platformRequest({
    url: `${clean}/Items/${encodeURIComponent(itemId)}/RemoteSearch/Subtitles/${encodeURIComponent(subtitleId)}`,
    method: 'POST',
    headers,
    timeoutMs: 20000,
    responseType: 'json',
  });

  if (res.ok) {
    return { ok: true };
  }
  if (res.status === 401) {
    return { ok: false, error: '登录状态已失效，请重新登录' };
  }
  if (res.status === 403) {
    return { ok: false, error: '当前账号暂无下载字幕权限' };
  }
  if (res.status === 404) {
    return { ok: false, error: '该字幕已失效或影库不支持自动下载' };
  }
  return {
    ok: false,
    error: res.error || '下载字幕失败，请换一条字幕再试',
  };
}

/**
 * 构建演职人员头像地址（优先按人员编号获取，无编号时自动按姓名回退）。
 */
export function getPersonImageUrl(
  ctx: EmbyAuthContext,
  person: EmbyPersonRef,
  maxWidth = 240
): string {
  const cleanBase = normalizeBaseUrl(ctx.baseUrl);
  if (!cleanBase) return '';

  const params = new URLSearchParams({
    maxWidth: String(maxWidth),
    quality: '86',
    api_key: ctx.accessToken,
  });
  if (person.PrimaryImageTag) {
    params.set('tag', person.PrimaryImageTag);
  }

  if (person.Id) {
    return `${cleanBase}/Items/${encodeURIComponent(person.Id)}/Images/Primary?${params.toString()}`;
  }

  const cleanName = (person.Name || '').trim();
  if (!cleanName) return '';
  return `${cleanBase}/Persons/${encodeURIComponent(cleanName)}/Images/Primary?${params.toString()}`;
}
