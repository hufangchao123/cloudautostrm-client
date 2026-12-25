import { getDeviceIdentity, platformRequest } from '@/services/platform';
import type { EmbyItem, EmbyMediaSource, PlaybackResolution } from '@/types/media';

const CLIENT_NAME = 'CloudAutoStrm';
const CLIENT_VERSION = '0.4.0';

export function normalizeBaseUrl(raw: string): string {
  const trimmed = raw.trim().replace(/\/+$/, '');
  if (!trimmed) return '';
  if (/^https?:\/\//i.test(trimmed)) return trimmed;
  return `http://${trimmed}`;
}

function sanitizeHeaderToken(value: string, fallback = 'CloudAutoStrm'): string {
  const ascii = value
    .replace(/[^\x20-\x7E]/g, '')
    .replace(/["\\\r\n;,=]/g, '')
    .trim();
  return ascii || fallback;
}

export async function buildEmbyHeaders(accessToken?: string): Promise<Record<string, string>> {
  const id = await getDeviceIdentity();
  const safeDevice = sanitizeHeaderToken(id.deviceName || 'CloudAutoStrm', 'CloudAutoStrm');
  const safeId = sanitizeHeaderToken(id.deviceId, 'cas-client');
  const safeFp = sanitizeHeaderToken(id.fingerprint, '00000000');
  const safePlatform = sanitizeHeaderToken(id.platform, 'app');
  let auth = `MediaBrowser Client="${CLIENT_NAME}", Device="${safeDevice}", DeviceId="${safeId}", Version="${CLIENT_VERSION}"`;
  if (accessToken) {
    auth += `, Token="${sanitizeHeaderToken(accessToken, '')}"`;
  }
  const headers: Record<string, string> = {
    'X-Emby-Authorization': auth,
    'X-CAS-Client-Device': `${safeId};fp=${safeFp};platform=${safePlatform}`,
    Accept: 'application/json',
  };
  if (accessToken) {
    headers['X-Emby-Token'] = sanitizeHeaderToken(accessToken, accessToken);
  }
  return headers;
}

export async function pingEmbyLine(baseUrl: string): Promise<{
  ok: boolean;
  ms: number | null;
  serverName?: string;
  version?: string;
  error?: string;
}> {
  const clean = normalizeBaseUrl(baseUrl);
  if (!clean) {
    return { ok: false, ms: null, error: '请填写服务地址' };
  }
  const headers = await buildEmbyHeaders();
  const res = await platformRequest<{ ServerName?: string; Version?: string; Id?: string }>({
    url: `${clean}/System/Info/Public`,
    method: 'GET',
    headers,
    timeoutMs: 6000,
    responseType: 'json',
  });
  if (res.ok && res.data && typeof res.data === 'object') {
    return {
      ok: true,
      ms: res.elapsedMs,
      serverName: res.data.ServerName || '媒体影库',
      version: res.data.Version || '',
    };
  }
  return {
    ok: false,
    ms: null,
    error: res.error || '暂时连不上该线路',
  };
}

export async function authenticateByName(
  baseUrl: string,
  username: string,
  password: string
): Promise<{
  ok: boolean;
  userId?: string;
  username?: string;
  accessToken?: string;
  serverId?: string;
  error?: string;
}> {
  const clean = normalizeBaseUrl(baseUrl);
  if (!clean) return { ok: false, error: '请填写观影服务地址' };
  const headers = await buildEmbyHeaders();
  const res = await platformRequest<{
    User?: { Id?: string; Name?: string };
    AccessToken?: string;
    ServerId?: string;
  }>({
    url: `${clean}/Users/AuthenticateByName`,
    method: 'POST',
    headers: {
      ...headers,
      'Content-Type': 'application/json',
    },
    body: {
      Username: username.trim(),
      Pw: password,
    },
    timeoutMs: 12000,
    responseType: 'json',
  });

  if (res.ok && res.data?.AccessToken && res.data?.User?.Id) {
    return {
      ok: true,
      userId: res.data.User.Id,
      username: res.data.User.Name || username.trim(),
      accessToken: res.data.AccessToken,
      serverId: res.data.ServerId || '',
    };
  }

  if (res.status === 401 || res.status === 403) {
    return { ok: false, error: '账号名或密码不对，请核对后再试' };
  }
  if (res.status === 404) {
    return { ok: false, error: '该地址未提供标准影库登录服务，请检查端口是否正确' };
  }
  return {
    ok: false,
    error: res.error || '登录失败，请检查地址和网络状态',
  };
}

export interface EmbyAuthContext {
  baseUrl: string;
  userId: string;
  accessToken: string;
}

async function embyGet<T>(
  ctx: EmbyAuthContext,
  path: string,
  params?: Record<string, string | number | boolean | undefined>,
  timeoutMs = 15000
): Promise<T> {
  const clean = normalizeBaseUrl(ctx.baseUrl);
  const qs = new URLSearchParams();
  if (params) {
    for (const [k, v] of Object.entries(params)) {
      if (v !== undefined && v !== null && v !== '') {
        qs.set(k, String(v));
      }
    }
  }
  const query = qs.toString();
  const url = `${clean}${path}${query ? `?${query}` : ''}`;
  const headers = await buildEmbyHeaders(ctx.accessToken);
  const res = await platformRequest<T>({
    url,
    method: 'GET',
    headers,
    timeoutMs,
    responseType: 'json',
  });
  if (!res.ok) {
    if (res.status === 401) {
      throw new Error('登录状态已失效，请重新登录');
    }
    throw new Error(res.error || '读取影库内容失败，请尝试切换其他线路');
  }
  return res.data as T;
}

export async function fetchUserViews(ctx: EmbyAuthContext): Promise<EmbyItem[]> {
  const data = await embyGet<{ Items?: EmbyItem[] }>(ctx, `/Users/${ctx.userId}/Views`);
  return (data?.Items || []).filter((v) => v.CollectionType !== 'livetv');
}

export async function fetchResumeItems(ctx: EmbyAuthContext, limit = 16): Promise<EmbyItem[]> {
  const data = await embyGet<{ Items?: EmbyItem[] }>(ctx, `/Users/${ctx.userId}/Items/Resume`, {
    Limit: limit,
    Recursive: true,
    Fields: 'PrimaryImageAspectRatio,BasicSyncInfo,Overview,CommunityRating,ProductionYear,RunTimeTicks,MediaSources,Genres',
    ImageTypeLimit: 1,
    EnableImageTypes: 'Primary,Backdrop,Thumb',
    MediaTypes: 'Video',
  });
  return data?.Items || [];
}

export async function fetchLatestItems(ctx: EmbyAuthContext, limit = 18): Promise<EmbyItem[]> {
  const data = await embyGet<EmbyItem[]>(ctx, `/Users/${ctx.userId}/Items/Latest`, {
    Limit: limit,
    Fields: 'PrimaryImageAspectRatio,Overview,CommunityRating,ProductionYear,RunTimeTicks,Genres',
    ImageTypeLimit: 1,
    EnableImageTypes: 'Primary,Backdrop,Thumb',
    IncludeItemTypes: 'Movie,Series',
  });
  return Array.isArray(data) ? data : [];
}

export async function fetchTopRatedItems(ctx: EmbyAuthContext, limit = 18): Promise<EmbyItem[]> {
  const data = await embyGet<{ Items?: EmbyItem[] }>(ctx, `/Users/${ctx.userId}/Items`, {
    SortBy: 'CommunityRating,SortName',
    SortOrder: 'Descending',
    IncludeItemTypes: 'Movie,Series',
    Recursive: true,
    Limit: limit,
    MinCommunityRating: 7,
    Fields: 'PrimaryImageAspectRatio,Overview,CommunityRating,ProductionYear,RunTimeTicks,Genres',
    ImageTypeLimit: 1,
    EnableImageTypes: 'Primary,Backdrop',
  });
  if (data?.Items && data.Items.length >= 4) {
    return data.Items;
  }
  const fallback = await embyGet<{ Items?: EmbyItem[] }>(ctx, `/Users/${ctx.userId}/Items`, {
    SortBy: 'CommunityRating,DateCreated',
    SortOrder: 'Descending',
    IncludeItemTypes: 'Movie,Series',
    Recursive: true,
    Limit: limit,
    Fields: 'PrimaryImageAspectRatio,Overview,CommunityRating,ProductionYear,RunTimeTicks,Genres',
    ImageTypeLimit: 1,
    EnableImageTypes: 'Primary,Backdrop',
  });
  return fallback?.Items || [];
}

export async function fetchLibraryItems(
  ctx: EmbyAuthContext,
  opts: {
    parentId?: string;
    includeTypes?: string;
    sortBy?: string;
    sortOrder?: 'Ascending' | 'Descending';
    startIndex?: number;
    limit?: number;
  }
): Promise<{ items: EmbyItem[]; totalCount: number }> {
  const data = await embyGet<{ Items?: EmbyItem[]; TotalRecordCount?: number }>(
    ctx,
    `/Users/${ctx.userId}/Items`,
    {
      ParentId: opts.parentId,
      Recursive: true,
      IncludeItemTypes: opts.includeTypes || 'Movie,Series',
      SortBy: opts.sortBy || 'DateCreated,SortName',
      SortOrder: opts.sortOrder || 'Descending',
      StartIndex: opts.startIndex || 0,
      Limit: opts.limit || 36,
      Fields: 'PrimaryImageAspectRatio,Overview,CommunityRating,ProductionYear,RunTimeTicks,Genres',
      ImageTypeLimit: 1,
      EnableImageTypes: 'Primary,Backdrop',
    }
  );
  return {
    items: data?.Items || [],
    totalCount: data?.TotalRecordCount ?? data?.Items?.length ?? 0,
  };
}

export async function searchLibraryItems(ctx: EmbyAuthContext, term: string): Promise<EmbyItem[]> {
  const clean = term.trim();
  if (!clean) return [];
  const data = await embyGet<{ Items?: EmbyItem[] }>(ctx, `/Users/${ctx.userId}/Items`, {
    SearchTerm: clean,
    Recursive: true,
    IncludeItemTypes: 'Movie,Series,Episode',
    Limit: 36,
    Fields:
      'PrimaryImageAspectRatio,Overview,CommunityRating,ProductionYear,RunTimeTicks,SeriesName,ParentIndexNumber,IndexNumber,Genres',
    ImageTypeLimit: 1,
    EnableImageTypes: 'Primary,Backdrop,Thumb',
  });
  return data?.Items || [];
}

export async function fetchItemDetail(ctx: EmbyAuthContext, itemId: string): Promise<EmbyItem> {
  return embyGet<EmbyItem>(ctx, `/Users/${ctx.userId}/Items/${itemId}`, {
    Fields:
      'Overview,Genres,People,MediaSources,MediaStreams,Studios,Taglines,CommunityRating,OfficialRating,ProductionYear,RunTimeTicks,UserData',
  });
}

export async function fetchSeriesSeasons(ctx: EmbyAuthContext, seriesId: string): Promise<EmbyItem[]> {
  const data = await embyGet<{ Items?: EmbyItem[] }>(ctx, `/Shows/${seriesId}/Seasons`, {
    UserId: ctx.userId,
    Fields: 'ItemCounts,PrimaryImageAspectRatio,Overview',
  });
  return data?.Items || [];
}

export async function fetchSeasonEpisodes(
  ctx: EmbyAuthContext,
  seriesId: string,
  seasonId?: string
): Promise<EmbyItem[]> {
  const data = await embyGet<{ Items?: EmbyItem[] }>(ctx, `/Shows/${seriesId}/Episodes`, {
    UserId: ctx.userId,
    SeasonId: seasonId,
    Fields: 'Overview,PrimaryImageAspectRatio,RunTimeTicks,MediaSources,UserData',
  });
  return data?.Items || [];
}

function buildBrowserDeviceProfile() {
  return {
    MaxStreamingBitrate: 140000000,
    DirectPlayProfiles: [
      {
        Container: 'mkv,mp4,m4v,mov,ts,m2ts,avi,flv,webm',
        Type: 'Video',
        VideoCodec: 'h264,hevc,vp8,vp9,av1,mpeg2video,vc1',
        AudioCodec: 'aac,mp3,opus,flac,ac3,eac3,truehd,dts,dca,mlp,pcm,vorbis,wma',
      },
    ],
    TranscodingProfiles: [
      {
        Container: 'ts',
        Type: 'Video',
        AudioCodec: 'aac,mp3',
        VideoCodec: 'h264',
        Context: 'Streaming',
        Protocol: 'hls',
        MaxAudioChannels: '2',
        MinSegments: '1',
        BreakOnNonKeyFrames: true,
      },
    ],
  };
}

export function buildStaticDirectUrl(
  ctx: EmbyAuthContext,
  itemId: string,
  mediaSource: EmbyMediaSource,
  deviceId: string
): string {
  const cleanBase = normalizeBaseUrl(ctx.baseUrl);
  const sourceId = mediaSource.Id || itemId;
  const directParams = new URLSearchParams({
    Static: 'true',
    MediaSourceId: sourceId,
    DeviceId: deviceId,
    api_key: ctx.accessToken,
  });
  if (ctx.userId) {
    directParams.set('UserId', ctx.userId);
  }
  return `${cleanBase}/Videos/${itemId}/stream?${directParams.toString()}`;
}

function isTrueStaticDirectUrl(rawUrl: string): boolean {
  if (!rawUrl) return false;
  try {
    const u = new URL(rawUrl);
    const pathLower = u.pathname.toLowerCase();
    if (
      pathLower.includes('.m3u8') ||
      pathLower.includes('/hls') ||
      pathLower.includes('transcod')
    ) {
      return false;
    }
    const staticParam = (u.searchParams.get('Static') || u.searchParams.get('static') || '').toLowerCase();
    if (staticParam === 'false' || staticParam === '0') return false;
    if (u.searchParams.get('TranscodeReasons')) return false;
    if ((u.searchParams.get('SubtitleMethod') || '').toLowerCase() === 'encode') return false;
    if (staticParam === 'true' || staticParam === '1') return true;
    return !u.searchParams.get('VideoCodec') && !u.searchParams.get('AudioCodec');
  } catch {
    return false;
  }
}

export function remapStreamUrlToLine(
  rawUrl: string,
  targetBaseUrl: string,
  accessToken: string,
  userId?: string,
  deviceId?: string
): string {
  const cleanTarget = normalizeBaseUrl(targetBaseUrl);
  if (!rawUrl || !cleanTarget) return rawUrl;
  try {
    const targetOrigin = new URL(cleanTarget);
    const parsed = rawUrl.startsWith('/') ? new URL(rawUrl, cleanTarget) : new URL(rawUrl);
    parsed.protocol = targetOrigin.protocol;
    parsed.hostname = targetOrigin.hostname;
    parsed.port = targetOrigin.port;
    if (accessToken && !parsed.searchParams.get('api_key') && !parsed.searchParams.get('ApiKey')) {
      parsed.searchParams.set('api_key', accessToken);
    }
    if (userId && !parsed.searchParams.get('UserId') && !parsed.searchParams.get('userId')) {
      parsed.searchParams.set('UserId', userId);
    }
    if (deviceId && !parsed.searchParams.get('DeviceId') && !parsed.searchParams.get('deviceId')) {
      parsed.searchParams.set('DeviceId', deviceId);
    }
    return parsed.toString();
  } catch {
    return rawUrl;
  }
}

export function buildMediaUrlsForLine(
  ctx: EmbyAuthContext,
  itemId: string,
  mediaSource: EmbyMediaSource,
  deviceId: string,
  audioStreamIndex?: number
): { directUrl: string; hlsUrl: string } {
  const cleanBase = normalizeBaseUrl(ctx.baseUrl);
  const sourceId = mediaSource.Id || itemId;

  let directUrl = '';
  if (mediaSource.DirectStreamUrl) {
    const candidate = remapStreamUrlToLine(
      mediaSource.DirectStreamUrl,
      cleanBase,
      ctx.accessToken,
      ctx.userId,
      deviceId
    );
    if (isTrueStaticDirectUrl(candidate)) {
      directUrl = candidate;
    }
  }
  if (!directUrl) {
    directUrl = buildStaticDirectUrl(ctx, itemId, mediaSource, deviceId);
  }

  let hlsUrl = '';
  if (mediaSource.TranscodingUrl) {
    hlsUrl = remapStreamUrlToLine(
      mediaSource.TranscodingUrl,
      cleanBase,
      ctx.accessToken,
      ctx.userId,
      deviceId
    );
  } else {
    const hlsParams = new URLSearchParams({
      MediaSourceId: sourceId,
      DeviceId: deviceId,
      api_key: ctx.accessToken,
      VideoCodec: 'h264',
      AudioCodec: 'aac,mp3',
      TranscodingMaxAudioChannels: '2',
      SegmentContainer: 'ts',
    });
    if (ctx.userId) {
      hlsParams.set('UserId', ctx.userId);
    }
    if (audioStreamIndex !== undefined && audioStreamIndex >= 0) {
      hlsParams.set('AudioStreamIndex', String(audioStreamIndex));
    }
    hlsUrl = `${cleanBase}/Videos/${itemId}/master.m3u8?${hlsParams.toString()}`;
  }

  return { directUrl, hlsUrl };
}

export function formatItemDisplayTitle(item: EmbyItem): string {
  if (item.Type === 'Episode' && item.SeriesName) {
    const s = item.ParentIndexNumber !== undefined ? `第${item.ParentIndexNumber}季` : '';
    const e = item.IndexNumber !== undefined ? `第${item.IndexNumber}集` : '';
    const prefix = [item.SeriesName, s, e].filter(Boolean).join(' ');
    return item.Name ? `${prefix} · ${item.Name}` : prefix;
  }
  return item.Name || '正在播放';
}

export async function resolvePlayback(
  ctx: EmbyAuthContext,
  item: EmbyItem,
  preferredMediaSourceId?: string,
  audioStreamIndex?: number
): Promise<PlaybackResolution> {
  const cleanBase = normalizeBaseUrl(ctx.baseUrl);
  const headers = await buildEmbyHeaders(ctx.accessToken);
  const id = await getDeviceIdentity();

  let mediaSources: EmbyMediaSource[] = [];
  let playSessionId = `cas_${Date.now()}`;

  const postRes = await platformRequest<{
    MediaSources?: EmbyMediaSource[];
    PlaySessionId?: string;
  }>({
    url: `${cleanBase}/Items/${item.Id}/PlaybackInfo?UserId=${encodeURIComponent(ctx.userId)}&AutoOpenLiveStream=true`,
    method: 'POST',
    headers: {
      ...headers,
      'Content-Type': 'application/json; charset=utf-8',
    },
    body: {
      UserId: ctx.userId,
      MediaSourceId: preferredMediaSourceId || undefined,
      AudioStreamIndex: audioStreamIndex,
      DeviceProfile: buildBrowserDeviceProfile(),
    },
    timeoutMs: 15000,
    responseType: 'json',
  });

  if (postRes.ok && postRes.data?.MediaSources?.length) {
    mediaSources = postRes.data.MediaSources;
    if (postRes.data.PlaySessionId) playSessionId = postRes.data.PlaySessionId;
  } else {
    const getRes = await platformRequest<{
      MediaSources?: EmbyMediaSource[];
      PlaySessionId?: string;
    }>({
      url: `${cleanBase}/Items/${item.Id}/PlaybackInfo?UserId=${encodeURIComponent(ctx.userId)}`,
      method: 'GET',
      headers,
      timeoutMs: 12000,
      responseType: 'json',
    });
    if (getRes.ok && getRes.data?.MediaSources?.length) {
      mediaSources = getRes.data.MediaSources;
      if (getRes.data.PlaySessionId) playSessionId = getRes.data.PlaySessionId;
    } else if (item.MediaSources?.length) {
      mediaSources = item.MediaSources;
    }
  }

  const chosen: EmbyMediaSource =
    mediaSources.find((s) => preferredMediaSourceId && s.Id === preferredMediaSourceId) ||
    mediaSources[0] || {
      Id: item.Id,
      Name: item.Name,
    };

  const { directUrl, hlsUrl } = buildMediaUrlsForLine(ctx, item.Id, chosen, id.deviceId, audioStreamIndex);
  const resumeTicks = item.UserData?.PlaybackPositionTicks || 0;
  const resumeSeconds = resumeTicks > 50_000_000 ? Math.floor(resumeTicks / 10_000_000) : 0;

  return {
    item,
    mediaSource: chosen,
    playSessionId,
    directUrl,
    hlsUrl,
    resumeSeconds,
    displayTitle: formatItemDisplayTitle(item),
  };
}

export async function reportPlaybackEvent(
  ctx: EmbyAuthContext,
  kind: 'start' | 'progress' | 'stop',
  payload: {
    itemId: string;
    mediaSourceId: string;
    playSessionId: string;
    positionSeconds: number;
    isPaused?: boolean;
  }
): Promise<void> {
  const cleanBase = normalizeBaseUrl(ctx.baseUrl);
  const headers = await buildEmbyHeaders(ctx.accessToken);
  const endpoint =
    kind === 'start'
      ? '/Sessions/Playing'
      : kind === 'progress'
        ? '/Sessions/Playing/Progress'
        : '/Sessions/Playing/Stopped';

  const positionTicks = Math.max(0, Math.floor(payload.positionSeconds * 10_000_000));
  await platformRequest({
    url: `${cleanBase}${endpoint}`,
    method: 'POST',
    headers: {
      ...headers,
      'Content-Type': 'application/json; charset=utf-8',
    },
    body: {
      ItemId: payload.itemId,
      MediaSourceId: payload.mediaSourceId,
      PlaySessionId: payload.playSessionId,
      PositionTicks: positionTicks,
      IsPaused: Boolean(payload.isPaused),
      CanSeek: true,
      PlayMethod: 'DirectStream',
    },
    timeoutMs: 8000,
    responseType: 'text',
  }).catch(() => undefined);
}

export function getItemPosterUrl(ctx: EmbyAuthContext, item: EmbyItem, maxWidth = 420): string {
  const cleanBase = normalizeBaseUrl(ctx.baseUrl);
  if (!cleanBase) return '';

  const tag = item.ImageTags?.Primary || item.SeriesPrimaryImageTag;
  const targetId = item.ImageTags?.Primary ? item.Id : item.SeriesId || item.Id;
  const params = new URLSearchParams({
    maxWidth: String(maxWidth),
    quality: '88',
    api_key: ctx.accessToken,
  });
  if (tag) params.set('tag', tag);
  return `${cleanBase}/Items/${targetId}/Images/Primary?${params.toString()}`;
}

export function getItemBackdropUrl(ctx: EmbyAuthContext, item: EmbyItem, maxWidth = 1280): string {
  const cleanBase = normalizeBaseUrl(ctx.baseUrl);
  if (!cleanBase) return '';

  const ownTag = item.BackdropImageTags?.[0];
  if (ownTag) {
    const params = new URLSearchParams({
      maxWidth: String(maxWidth),
      quality: '84',
      tag: ownTag,
      api_key: ctx.accessToken,
    });
    return `${cleanBase}/Items/${item.Id}/Images/Backdrop/0?${params.toString()}`;
  }

  const parentId = item.ParentBackdropItemId || item.SeriesId;
  const parentTag = item.ParentBackdropImageTags?.[0];
  if (parentId && parentTag) {
    const params = new URLSearchParams({
      maxWidth: String(maxWidth),
      quality: '84',
      tag: parentTag,
      api_key: ctx.accessToken,
    });
    return `${cleanBase}/Items/${parentId}/Images/Backdrop/0?${params.toString()}`;
  }

  if (item.ImageTags?.Thumb) {
    const params = new URLSearchParams({
      maxWidth: String(maxWidth),
      quality: '84',
      tag: item.ImageTags.Thumb,
      api_key: ctx.accessToken,
    });
    return `${cleanBase}/Items/${item.Id}/Images/Thumb?${params.toString()}`;
  }

  return getItemPosterUrl(ctx, item, Math.min(maxWidth, 640));
}

export function formatRuntimeTicks(ticks?: number): string {
  if (!ticks || ticks <= 0) return '';
  const totalMinutes = Math.round(ticks / 600_000_000);
  if (totalMinutes < 60) return `${totalMinutes} 分钟`;
  const h = Math.floor(totalMinutes / 60);
  const m = totalMinutes % 60;
  return m > 0 ? `${h} 小时 ${m} 分` : `${h} 小时`;
}

export function formatProgressPercent(item: EmbyItem): number {
  const pct = item.UserData?.PlayedPercentage;
  if (typeof pct === 'number' && !Number.isNaN(pct)) {
    return Math.min(100, Math.max(0, Math.round(pct)));
  }
  const pos = item.UserData?.PlaybackPositionTicks || 0;
  const total = item.RunTimeTicks || 0;
  if (pos > 0 && total > 0) {
    return Math.min(100, Math.max(1, Math.round((pos / total) * 100)));
  }
  return 0;
}

export function formatBytes(bytes?: number): string {
  if (!bytes || bytes <= 0) return '';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  let idx = 0;
  let val = bytes;
  while (val >= 1024 && idx < units.length - 1) {
    val /= 1024;
    idx += 1;
  }
  return `${val.toFixed(idx >= 3 ? 2 : 1)} ${units[idx]}`;
}
