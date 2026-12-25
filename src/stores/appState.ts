import { computed, nextTick, reactive, ref, watch } from 'vue';
import {
  addMpvSubtitle,
  copyTextToClipboard,
  detectExternalPlayers,
  getDeviceIdentity,
  getMpvEngineStatus,
  getPlatformKind,
  launchExternalPlayer,
  playNativeAndroidVideo,
  sendMpvCommand,
  setMpvBounds,
  startMpvEngine,
  stopMpvEngine,
  subscribeMpvEvents,
  switchMpvUrl,
  syncDesktopTheme,
} from '@/services/platform';
import {
  buildStaticDirectUrl,
  fetchSeasonEpisodes,
  normalizeBaseUrl,
  pingEmbyLine,
  remapStreamUrlToLine,
  reportPlaybackEvent,
  resolvePlayback,
} from '@/services/emby';
import type { EmbyAuthContext } from '@/services/emby';
import type {
  ActiveMpvSession,
  AppTab,
  DetectedPlayer,
  DeviceIdentity,
  EdgeLine,
  EmbyItem,
  EmbyMediaSource,
  LineLatency,
  MpvEngineStatus,
  MpvPlaybackEvent,
  PlaybackResolution,
  PlayModePreference,
  ResolvedTheme,
  ServerProfile,
  ThemeMode,
  ToastMessage,
} from '@/types/media';

const STORAGE_STATE_KEY = 'cas_client_app_state_v1';

interface PersistedState {
  profiles: ServerProfile[];
  activeProfileId: string;
  preferredPlayerId: string;
  customPlayerPath: string;
  preferredPlayMode: PlayModePreference;
  themeMode: ThemeMode;
}

function normalizePlayMode(raw: unknown): PlayModePreference {
  if (raw === 'mpv' || raw === 'direct' || raw === 'compat' || raw === 'auto') {
    return raw;
  }
  return 'auto';
}

function normalizeThemeMode(raw: unknown): ThemeMode {
  if (raw === 'dark' || raw === 'light' || raw === 'system') {
    return raw;
  }
  return 'dark';
}

function loadPersisted(): PersistedState {
  try {
    const raw = localStorage.getItem(STORAGE_STATE_KEY);
    if (raw) {
      const parsed = JSON.parse(raw) as Partial<PersistedState>;
      return {
        profiles: Array.isArray(parsed.profiles) ? parsed.profiles : [],
        activeProfileId: typeof parsed.activeProfileId === 'string' ? parsed.activeProfileId : '',
        preferredPlayerId: typeof parsed.preferredPlayerId === 'string' ? parsed.preferredPlayerId : '',
        customPlayerPath: typeof parsed.customPlayerPath === 'string' ? parsed.customPlayerPath : '',
        preferredPlayMode: normalizePlayMode(parsed.preferredPlayMode),
        themeMode: normalizeThemeMode(parsed.themeMode),
      };
    }
  } catch {
    // ignore corrupted storage
  }
  return {
    profiles: [],
    activeProfileId: '',
    preferredPlayerId: '',
    customPlayerPath: '',
    preferredPlayMode: 'auto',
    themeMode: 'dark',
  };
}

const initial = loadPersisted();

export const profiles = ref<ServerProfile[]>(initial.profiles);
export const activeProfileId = ref<string>(initial.activeProfileId);
export const preferredPlayerId = ref<string>(initial.preferredPlayerId);
export const customPlayerPath = ref<string>(initial.customPlayerPath);
export const preferredPlayMode = ref<PlayModePreference>(initial.preferredPlayMode);
export const themeMode = ref<ThemeMode>(initial.themeMode);

const systemPrefersDark = ref<boolean>(
  typeof window !== 'undefined' && typeof window.matchMedia === 'function'
    ? window.matchMedia('(prefers-color-scheme: dark)').matches
    : true
);

export const resolvedTheme = computed<ResolvedTheme>(() => {
  if (themeMode.value === 'system') {
    return systemPrefersDark.value ? 'dark' : 'light';
  }
  return themeMode.value;
});

export const currentTab = ref<AppTab>('home');
export const selectedLibraryId = ref<string>('');
export const selectedLibraryName = ref<string>('');
export const detailItemId = ref<string | null>(null);
export const showLineModal = ref<boolean>(false);
export const showLoginScreen = ref<boolean>(false);
export const lineRevision = ref<number>(0);

export const deviceIdentity = ref<DeviceIdentity | null>(null);
export const detectedPlayers = ref<DetectedPlayer[]>([]);
export const platformKind = ref(getPlatformKind());

export const mpvStatus = ref<MpvEngineStatus>({
  available: false,
  executablePath: '',
  source: 'none',
});
export const activeMpvSession = ref<ActiveMpvSession | null>(null);

export const latencies = reactive<Record<string, LineLatency>>({});
export const toasts = ref<ToastMessage[]>([]);

export const activePlayback = ref<PlaybackResolution | null>(null);
export const playbackLoading = ref<boolean>(false);

let toastSeq = 1;
let themeMediaQuery: MediaQueryList | null = null;
let themeMediaListenerInstalled = false;
let themeSyncSeq = 0;
let lastThemeIpcKey = '';
let mpvSessionToken = 0;
let mpvProgressTimer: number | null = null;
let mpvStartedReported = false;
let mpvStoppedReported = false;
let mpvIntentionalStop = false;
let mpvEventUnsubscribe: (() => void) | null = null;

export function persistState(): void {
  try {
    const data: PersistedState = {
      profiles: profiles.value,
      activeProfileId: activeProfileId.value,
      preferredPlayerId: preferredPlayerId.value,
      customPlayerPath: customPlayerPath.value,
      preferredPlayMode: preferredPlayMode.value,
      themeMode: themeMode.value,
    };
    localStorage.setItem(STORAGE_STATE_KEY, JSON.stringify(data));
  } catch {
    // ignore quota issues
  }
}

function applyDomTheme(resolved: ResolvedTheme): void {
  if (typeof document === 'undefined') return;
  const root = document.documentElement;
  root.classList.remove('dark', 'light');
  root.classList.add(resolved);
  root.setAttribute('data-theme', resolved);
  const meta = document.querySelector('meta[name="theme-color"]');
  if (meta) {
    meta.setAttribute('content', resolved === 'light' ? '#F7F5F0' : '#0A0C10');
  }
}

function syncThemeToEnvironment(forceIpc = false): void {
  const mode = themeMode.value;
  const resolved = resolvedTheme.value;
  applyDomTheme(resolved);

  const playerOverlayActive = Boolean(activeMpvSession.value || activePlayback.value);
  const chromeTheme: ResolvedTheme = playerOverlayActive ? 'dark' : resolved;
  const ipcKey = `${chromeTheme}|${mode}|${playerOverlayActive ? '1' : '0'}`;
  if (!forceIpc && ipcKey === lastThemeIpcKey) {
    return;
  }
  lastThemeIpcKey = ipcKey;
  const seq = ++themeSyncSeq;

  void syncDesktopTheme(
    chromeTheme,
    mode,
    playerOverlayActive ? { temporary: true } : undefined
  ).then((res) => {
    if (seq !== themeSyncSeq || !res) return;
    if (mode === 'system' && typeof res.systemDark === 'boolean') {
      if (systemPrefersDark.value !== res.systemDark) {
        systemPrefersDark.value = res.systemDark;
      }
    }
  });
}

function installSystemThemeListener(): void {
  if (themeMediaListenerInstalled || typeof window === 'undefined' || typeof window.matchMedia !== 'function') {
    return;
  }
  themeMediaListenerInstalled = true;
  themeMediaQuery = window.matchMedia('(prefers-color-scheme: dark)');
  systemPrefersDark.value = themeMediaQuery.matches;
  const onChange = (evt: MediaQueryListEvent) => {
    systemPrefersDark.value = evt.matches;
  };
  if (typeof themeMediaQuery.addEventListener === 'function') {
    themeMediaQuery.addEventListener('change', onChange);
  } else if (typeof themeMediaQuery.addListener === 'function') {
    themeMediaQuery.addListener(onChange);
  }
}

export function setThemeMode(mode: ThemeMode): void {
  const next = normalizeThemeMode(mode);
  themeMode.value = next;
  persistState();
  syncThemeToEnvironment();
}

export function toggleTheme(): void {
  setThemeMode(resolvedTheme.value === 'dark' ? 'light' : 'dark');
}

installSystemThemeListener();
watch(
  [themeMode, resolvedTheme, activeMpvSession, activePlayback],
  () => {
    syncThemeToEnvironment();
  },
  { immediate: true }
);

export function pushToast(kind: ToastMessage['kind'], text: string): void {
  const id = toastSeq++;
  toasts.value = [...toasts.value.slice(-3), { id, kind, text }];
  window.setTimeout(() => {
    toasts.value = toasts.value.filter((t) => t.id !== id);
  }, 3600);
}

export function dismissToast(id: number): void {
  toasts.value = toasts.value.filter((t) => t.id !== id);
}

export const activeProfile = computed<ServerProfile | null>(() => {
  if (!profiles.value.length) return null;
  return profiles.value.find((p) => p.id === activeProfileId.value) || profiles.value[0] || null;
});

export const activeLine = computed<EdgeLine | null>(() => {
  const prof = activeProfile.value;
  if (!prof || !prof.lines.length) return null;
  return prof.lines.find((l) => l.id === prof.activeLineId) || prof.lines[0] || null;
});

export const isAuthenticated = computed<boolean>(() => {
  const prof = activeProfile.value;
  const line = activeLine.value;
  return Boolean(prof && prof.accessToken && prof.userId && line && line.url && !showLoginScreen.value);
});

export const authContext = computed<EmbyAuthContext | null>(() => {
  const prof = activeProfile.value;
  const line = activeLine.value;
  if (!prof || !line || !prof.accessToken || !prof.userId) return null;
  return {
    baseUrl: line.url,
    userId: prof.userId,
    accessToken: prof.accessToken,
  };
});

export function createId(prefix = 'id'): string {
  return `${prefix}_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 8)}`;
}

/**
 * Detect whether a MediaSource requires the built-in native full-format GPU engine
 * (4K HDR10 / Dolby Vision / 10bit H.265 / MKV / TS / TrueHD Atmos / DTS / ASS / PGS / SubRip).
 */
export function needsNativeFullFormatEngine(mediaSource?: EmbyMediaSource | null): boolean {
  if (!mediaSource) return false;

  const container = String(mediaSource.Container || '').toLowerCase();
  const pathAndName = `${mediaSource.Path || ''} ${mediaSource.Name || ''}`.toLowerCase();

  if (/\b(mkv|matroska|ts|m2ts|mts|avi|rmvb|rm|iso)\b/i.test(container)) {
    return true;
  }
  if (/\.(mkv|ts|m2ts|mts|avi|rmvb|rm|iso)(\?|$|\s)/i.test(pathAndName)) {
    return true;
  }
  if (
    /(?:^|[\s._\-[\]()])(hevc|h\.?265|x265|dv|dovi|dolby|hdr10\+?|truehd|atmos|dts(?:-?hd)?|ac-?3|e-?ac-?3|flac)(?:$|[\s._\-[\]()])/i.test(
      pathAndName
    )
  ) {
    return true;
  }

  const streams = Array.isArray(mediaSource.MediaStreams) ? mediaSource.MediaStreams : [];
  for (const s of streams) {
    if (!s) continue;
    const type = String(s.Type || '').toLowerCase();
    const meta = [
      s.Codec,
      s.Profile,
      s.DisplayTitle,
      s.Title,
      s.VideoRange,
      s.VideoRangeType,
      s.ColorTransfer,
    ]
      .filter(Boolean)
      .join(' ')
      .toLowerCase();

    if (type === 'video') {
      if (
        /(?:^|[\s._\-[\]()/])(hevc|h\.?265|x265|dv|dovi|dolby|dvhe|dvh1|hdr10\+?|hdr|hlg|10bit|main\s*10)(?:$|[\s._\-[\]()/])/i.test(
          meta
        )
      ) {
        return true;
      }
      if (typeof s.BitDepth === 'number' && s.BitDepth >= 10) {
        return true;
      }
    } else if (type === 'audio') {
      if (
        /(?:^|[\s._\-[\]()/])(truehd|atmos|dts|dtshd|dts-hd|dca|ac3|ac-3|eac3|ec-3|ec3|dolby|flac|mlp)(?:$|[\s._\-[\]()/])/i.test(
          meta
        )
      ) {
        return true;
      }
    } else if (type === 'subtitle') {
      if (
        /(?:^|[\s._\-[\]()/])(ass|ssa|pgs|pgssub|hdmv_pgs_subtitle|subrip|srt|sup)(?:$|[\s._\-[\]()/])/i.test(
          meta
        )
      ) {
        return true;
      }
    }
  }

  return false;
}

function clearMpvProgressTimer(): void {
  if (mpvProgressTimer !== null) {
    window.clearInterval(mpvProgressTimer);
    mpvProgressTimer = null;
  }
}

function sendMpvEmbyReport(
  kind: 'start' | 'progress' | 'stop',
  session: ActiveMpvSession,
  positionOverride?: number
): void {
  const ctx = authContext.value;
  if (!ctx) return;
  const pos =
    typeof positionOverride === 'number' && Number.isFinite(positionOverride)
      ? positionOverride
      : session.timePos || session.playback.resumeSeconds || 0;
  void reportPlaybackEvent(ctx, kind, {
    itemId: session.playback.item.Id,
    mediaSourceId: session.playback.mediaSource.Id || session.playback.item.Id,
    playSessionId: session.playback.playSessionId,
    positionSeconds: pos,
    isPaused: session.paused,
  });
}

function collectExternalSubtitleUrls(ctx: EmbyAuthContext, playback: PlaybackResolution): string[] {
  const streams = playback.mediaSource.MediaStreams || [];
  const base = normalizeBaseUrl(ctx.baseUrl);
  const sourceId = playback.mediaSource.Id || playback.item.Id;
  const urls: string[] = [];

  for (const s of streams) {
    if (!s || String(s.Type || '').toLowerCase() !== 'subtitle') continue;
    // STRICT: ONLY include genuinely external subtitles (IsExternal === true).
    // Embedded MKV/PGS/ASS/SRT subtitles are decoded natively by mpv at zero server cost.
    if (s.IsExternal !== true) continue;

    let url = '';
    if (s.DeliveryUrl) {
      url = remapStreamUrlToLine(s.DeliveryUrl, ctx.baseUrl, ctx.accessToken);
    } else {
      const codec = String(s.Codec || '').toLowerCase();
      const ext = codec === 'ass' || codec === 'ssa' || codec === 'vtt' ? codec : 'srt';
      url = `${base}/Videos/${playback.item.Id}/${sourceId}/Subtitles/${s.Index}/0/Stream.${ext}?api_key=${encodeURIComponent(ctx.accessToken)}`;
    }
    if (url && !urls.includes(url)) {
      urls.push(url);
    }
    if (urls.length >= 12) break;
  }

  return urls;
}

function buildNativeMpvDirectUrl(ctx: EmbyAuthContext, playback: PlaybackResolution): string {
  const devId = deviceIdentity.value?.deviceId || 'cas-win-mpv';
  const raw = playback.directUrl || '';
  if (raw && !/\.m3u8(\?|$)/i.test(raw) && !/\/hls/i.test(raw) && !/transcod/i.test(raw)) {
    return remapStreamUrlToLine(raw, ctx.baseUrl, ctx.accessToken, ctx.userId, devId);
  }
  return buildStaticDirectUrl(ctx, playback.item.Id, playback.mediaSource, devId);
}

function handleIncomingMpvEvent(evt: MpvPlaybackEvent): void {
  const session = activeMpvSession.value;
  if (!session) return;

  if (evt.state) {
    session.running = evt.state.running;
    session.connected = evt.state.connected;
    session.buffering = evt.state.buffering;
    session.paused = evt.state.paused;
    if (typeof evt.state.timePos === 'number' && Number.isFinite(evt.state.timePos)) {
      session.timePos = evt.state.timePos;
    }
    if (typeof evt.state.duration === 'number' && Number.isFinite(evt.state.duration) && evt.state.duration > 0) {
      session.duration = evt.state.duration;
    }
    session.volume = evt.state.volume;
    session.speed = evt.state.speed;
    session.sid = evt.state.sid;
    session.aid = evt.state.aid;
    session.subDelay = evt.state.subDelay;
    session.eofReached = evt.state.eofReached;
    if (Array.isArray(evt.state.trackList)) {
      session.tracks = evt.state.trackList;
    }
  }

  if (evt.type === 'started') {
    if (!mpvStartedReported) {
      mpvStartedReported = true;
      sendMpvEmbyReport('start', session);
    }
    return;
  }

  if (evt.type === 'lifecycle' && (evt.event === 'file-loaded' || evt.event === 'playback-restart')) {
    session.lastError = '';
    if (!mpvStartedReported) {
      mpvStartedReported = true;
      sendMpvEmbyReport('start', session);
    }
    return;
  }

  if (evt.type === 'property' && evt.name === 'pause') {
    if (mpvStartedReported && !mpvStoppedReported) {
      sendMpvEmbyReport('progress', session);
    }
    return;
  }

  if (evt.type === 'property' && evt.name === 'eof-reached' && evt.data === true) {
    if (mpvStartedReported && !mpvStoppedReported) {
      sendMpvEmbyReport('progress', session);
    }
    pushToast('info', '影片已播放结束，进度已同步至影库');
    return;
  }

  if (evt.type === 'error' && evt.error) {
    session.buffering = false;
    session.lastError = evt.error;
    return;
  }

  if (evt.type === 'exit') {
    clearMpvProgressTimer();
    const finalPos =
      typeof evt.lastPosition === 'number' && Number.isFinite(evt.lastPosition)
        ? evt.lastPosition
        : session.timePos;
    if (!mpvStoppedReported) {
      mpvStoppedReported = true;
      sendMpvEmbyReport('stop', session, finalPos);
    }
    const endedNormally = Boolean(evt.eofReached);
    if (!mpvIntentionalStop && !endedNormally) {
      session.running = false;
      session.connected = false;
      session.buffering = false;
      if (!session.lastError) {
        session.lastError = evt.error || '内置播放引擎意外退出，请点击“切换线路重试”或“从头播放（忽略断点）”';
      }
      return;
    }
    activeMpvSession.value = null;
    if (endedNormally) {
      pushToast('info', '影片已播放结束，进度已同步至影库');
    }
  }
}

export async function refreshMpvStatus(): Promise<void> {
  mpvStatus.value = await getMpvEngineStatus();
}

export async function initializeClient(): Promise<void> {
  installSystemThemeListener();
  syncThemeToEnvironment();
  platformKind.value = getPlatformKind();
  deviceIdentity.value = await getDeviceIdentity();
  await Promise.all([refreshDetectedPlayers(), refreshMpvStatus()]);
  if (!mpvEventUnsubscribe) {
    mpvEventUnsubscribe = subscribeMpvEvents(handleIncomingMpvEvent);
  }
}

export async function refreshDetectedPlayers(): Promise<void> {
  detectedPlayers.value = await detectExternalPlayers();
  if (!preferredPlayerId.value && detectedPlayers.value.length) {
    const firstInstalled = detectedPlayers.value.find((p) => p.installed);
    if (firstInstalled) {
      preferredPlayerId.value = firstInstalled.id;
      persistState();
    }
  }
}

export function setPreferredPlayer(playerId: string): void {
  preferredPlayerId.value = playerId;
  persistState();
}

export function setCustomPlayerPath(exePath: string): void {
  customPlayerPath.value = exePath;
  if (exePath) {
    preferredPlayerId.value = 'custom';
  }
  persistState();
}

export function setPreferredPlayMode(mode: PlayModePreference): void {
  preferredPlayMode.value = mode;
  persistState();
}

export function saveAuthenticatedProfile(profile: ServerProfile): void {
  const idx = profiles.value.findIndex((p) => p.id === profile.id);
  if (idx >= 0) {
    const next = [...profiles.value];
    next[idx] = profile;
    profiles.value = next;
  } else {
    profiles.value = [profile, ...profiles.value];
  }
  activeProfileId.value = profile.id;
  showLoginScreen.value = false;
  detailItemId.value = null;
  currentTab.value = 'home';
  lineRevision.value += 1;
  persistState();
}

export function enterSavedProfile(profileId: string): void {
  const found = profiles.value.find((p) => p.id === profileId);
  if (!found) return;
  activeProfileId.value = found.id;
  showLoginScreen.value = false;
  detailItemId.value = null;
  currentTab.value = 'home';
  lineRevision.value += 1;
  persistState();
  pushToast('success', `已进入影库：${found.name}`);
}

export function removeSavedProfile(profileId: string): void {
  profiles.value = profiles.value.filter((p) => p.id !== profileId);
  if (activeProfileId.value === profileId) {
    activeProfileId.value = profiles.value[0]?.id || '';
    if (!activeProfileId.value) {
      showLoginScreen.value = true;
    }
  }
  persistState();
}

export function signOutToLogin(): void {
  void stopNativeMpvSession(true);
  activePlayback.value = null;
  detailItemId.value = null;
  showLoginScreen.value = true;
}

export function switchActiveLine(lineId: string, silent = false): boolean {
  const prof = activeProfile.value;
  if (!prof) return false;
  const target = prof.lines.find((l) => l.id === lineId);
  if (!target) return false;
  if (prof.activeLineId === target.id) return true;

  if (!silent && activeMpvSession.value) {
    void switchNativeMpvLine(lineId);
    return true;
  }

  prof.activeLineId = target.id;
  profiles.value = [...profiles.value];
  lineRevision.value += 1;
  persistState();
  if (!silent) {
    pushToast('success', `已切换播放线路：${target.name}`);
  }
  return true;
}

export function addLineToActiveProfile(name: string, url: string, tag?: string): EdgeLine | null {
  const prof = activeProfile.value;
  if (!prof) return null;
  const cleanUrl = normalizeBaseUrl(url);
  if (!cleanUrl) return null;
  const line: EdgeLine = {
    id: createId('line'),
    name: name.trim() || '自定义线路',
    url: cleanUrl,
    tag: tag?.trim() || undefined,
  };
  prof.lines = [...prof.lines, line];
  profiles.value = [...profiles.value];
  persistState();
  return line;
}

export function removeLineFromActiveProfile(lineId: string): void {
  const prof = activeProfile.value;
  if (!prof || prof.lines.length <= 1) {
    pushToast('info', '至少需要保留一条可用线路');
    return;
  }
  prof.lines = prof.lines.filter((l) => l.id !== lineId);
  if (prof.activeLineId === lineId) {
    prof.activeLineId = prof.lines[0].id;
    lineRevision.value += 1;
  }
  profiles.value = [...profiles.value];
  persistState();
}

export function updateActiveByoConfig(portalUrl: string, accessCode: string): void {
  const prof = activeProfile.value;
  if (!prof) return;
  prof.byoPortalUrl = normalizeBaseUrl(portalUrl);
  prof.byoAccessCode = accessCode.trim();
  profiles.value = [...profiles.value];
  persistState();
}

export async function measureLineLatency(line: EdgeLine): Promise<LineLatency> {
  const res = await pingEmbyLine(line.url);
  const entry: LineLatency = {
    lineId: line.id,
    ok: res.ok,
    ms: res.ms,
    checkedAt: Date.now(),
    serverName: res.serverName,
    error: res.error,
  };
  latencies[line.id] = entry;
  return entry;
}

export async function measureAllActiveLines(): Promise<void> {
  const prof = activeProfile.value;
  if (!prof) return;
  await Promise.all(prof.lines.map((line) => measureLineLatency(line)));
}

export function navigateTab(tab: AppTab, library?: { id: string; name: string }): void {
  detailItemId.value = null;
  currentTab.value = tab;
  if (tab === 'library' && library) {
    selectedLibraryId.value = library.id;
    selectedLibraryName.value = library.name;
  }
}

export function openItemDetail(itemId: string): void {
  detailItemId.value = itemId;
}

export function closeItemDetail(): void {
  detailItemId.value = null;
}

async function startNativeMpvPlayback(
  resolved: PlaybackResolution,
  opts?: { resumeSecondsOverride?: number }
): Promise<void> {
  const ctx = authContext.value;
  const line = activeLine.value;
  if (!ctx || !line) return;

  // Report stop for any prior running session cleanly before switching
  if (activeMpvSession.value && !mpvStoppedReported) {
    mpvStoppedReported = true;
    sendMpvEmbyReport('stop', activeMpvSession.value);
  }
  clearMpvProgressTimer();

  const token = ++mpvSessionToken;
  mpvStartedReported = false;
  mpvStoppedReported = false;
  mpvIntentionalStop = false;

  const effectiveResume =
    typeof opts?.resumeSecondsOverride === 'number'
      ? Math.max(0, Math.floor(opts.resumeSecondsOverride))
      : resolved.resumeSeconds || 0;

  const runtimeSec = resolved.mediaSource.RunTimeTicks
    ? Math.floor(resolved.mediaSource.RunTimeTicks / 10_000_000)
    : resolved.item.RunTimeTicks
      ? Math.floor(resolved.item.RunTimeTicks / 10_000_000)
      : 0;

  const session: ActiveMpvSession = {
    playback: resolved,
    lineId: line.id,
    lineName: line.name,
    running: true,
    connected: false,
    buffering: true,
    paused: false,
    timePos: effectiveResume,
    duration: runtimeSec,
    volume: 100,
    speed: 1,
    sid: 'auto',
    aid: 'auto',
    subDelay: 0,
    tracks: [],
    eofReached: false,
    minimized: false,
    startedAt: Date.now(),
    lastError: '',
    episodes: activeMpvSession.value?.playback.item.SeriesId === resolved.item.SeriesId
      ? activeMpvSession.value?.episodes || []
      : [],
    episodesLoading: false,
  };
  activeMpvSession.value = session;

  // Allow the unified cinema stage to mount and push exact stage bounds before spawning mpv --wid
  await nextTick();
  await new Promise<void>((resolve) => window.requestAnimationFrame(() => resolve()));
  if (token !== mpvSessionToken) return;

  const streamUrl = buildNativeMpvDirectUrl(ctx, resolved);
  const subtitles = collectExternalSubtitleUrls(ctx, resolved);

  const res = await startMpvEngine({
    url: streamUrl,
    title: resolved.displayTitle,
    resumeSeconds: effectiveResume,
    subtitles,
  });

  if (token !== mpvSessionToken) return;

  if (!res.ok) {
    if (activeMpvSession.value) {
      activeMpvSession.value.running = false;
      activeMpvSession.value.connected = false;
      activeMpvSession.value.buffering = false;
      activeMpvSession.value.lastError =
        res.error || '内置全格式播放引擎启动失败，请重试或切换线路';
    }
    return;
  }

  if (activeMpvSession.value && res.state) {
    activeMpvSession.value.connected = res.state.connected;
    activeMpvSession.value.running = res.state.running;
  }

  if (activeMpvSession.value && !mpvStartedReported) {
    mpvStartedReported = true;
    sendMpvEmbyReport('start', activeMpvSession.value);
  }

  // Automatic 10s Emby progress sync
  clearMpvProgressTimer();
  mpvProgressTimer = window.setInterval(() => {
    const cur = activeMpvSession.value;
    if (!cur || !cur.running || mpvStoppedReported) {
      clearMpvProgressTimer();
      return;
    }
    sendMpvEmbyReport('progress', cur);
  }, 10_000);

  // Load season episodes for prev/next episode switching
  if (
    resolved.item.Type === 'Episode' &&
    resolved.item.SeriesId &&
    activeMpvSession.value &&
    activeMpvSession.value.episodes.length === 0
  ) {
    activeMpvSession.value.episodesLoading = true;
    fetchSeasonEpisodes(ctx, resolved.item.SeriesId, resolved.item.SeasonId)
      .then((list) => {
        if (token === mpvSessionToken && activeMpvSession.value) {
          activeMpvSession.value.episodes = list;
        }
      })
      .catch(() => undefined)
      .finally(() => {
        if (token === mpvSessionToken && activeMpvSession.value) {
          activeMpvSession.value.episodesLoading = false;
        }
      });
  }
}

export async function stopNativeMpvSession(silent = false): Promise<void> {
  mpvIntentionalStop = true;
  clearMpvProgressTimer();
  const prev = activeMpvSession.value;
  activeMpvSession.value = null;
  mpvSessionToken += 1;

  void setMpvBounds({ x: 0, y: 0, width: 0, height: 0, visible: false });
  const res = await stopMpvEngine();
  if (prev && !mpvStoppedReported) {
    mpvStoppedReported = true;
    const pos =
      typeof res.lastPosition === 'number' && res.lastPosition > 0
        ? res.lastPosition
        : prev.timePos;
    sendMpvEmbyReport('stop', prev, pos);
  }
  if (!silent && prev) {
    pushToast('info', '已停止播放并同步观看进度');
  }
}

export async function switchNativeMpvLine(
  lineId: string,
  opts?: { startSecondsOverride?: number; forceSameLine?: boolean }
): Promise<void> {
  const session = activeMpvSession.value;
  if (!session) return;
  if (!opts?.forceSameLine && session.lineId === lineId && !session.lastError) return;

  const ok = switchActiveLine(lineId, true);
  if (!ok) return;

  const ctx = authContext.value;
  const line = activeLine.value;
  if (!ctx || !line) return;

  const exactSecond =
    typeof opts?.startSecondsOverride === 'number'
      ? Math.max(0, Math.floor(opts.startSecondsOverride))
      : Math.max(0, Math.floor(session.timePos || 0));

  session.lineId = line.id;
  session.lineName = line.name;
  session.lastError = '';
  session.buffering = true;

  // If mpv disconnected/exited after an earlier error, cleanly restart it on the new line
  if (!session.connected || !session.running) {
    await startNativeMpvPlayback(session.playback, { resumeSecondsOverride: exactSecond });
    return;
  }

  // Re-negotiate PlaybackInfo on the newly selected Edge/Emby line so StrmEdge / Emby 4.10
  // records playback identity hints cleanly before mpv opens the stream (prevents 403).
  try {
    const fresh = await resolvePlayback(ctx, session.playback.item, session.playback.mediaSource.Id);
    if (activeMpvSession.value) {
      activeMpvSession.value.playback = fresh;
    }
  } catch {
    // Fallback to remapped URL with explicit UserId & DeviceId below
  }

  const activePb = activeMpvSession.value?.playback || session.playback;
  const nextUrl = buildNativeMpvDirectUrl(ctx, activePb);
  const subtitles = collectExternalSubtitleUrls(ctx, activePb);
  const res = await switchMpvUrl({
    url: nextUrl,
    startSeconds: exactSecond,
    title: session.playback.displayTitle,
    lineName: line.name,
    subtitles,
  });

  if (res.ok && activeMpvSession.value) {
    activeMpvSession.value.lineId = line.id;
    activeMpvSession.value.lineName = line.name;
    activeMpvSession.value.lastError = '';
    activeMpvSession.value.buffering = true;
    if (exactSecond === 0) {
      activeMpvSession.value.timePos = 0;
    }
    pushToast(
      'success',
      exactSecond > 1
        ? `已无缝切换至「${line.name}」并从当前秒数续播`
        : `已切换至「${line.name}」并从头开始播放`
    );
  } else if (activeMpvSession.value) {
    activeMpvSession.value.buffering = false;
    activeMpvSession.value.lastError = res.error || '切换线路失败，请重试';
  }
}

export async function restartNativeMpvFromBeginning(): Promise<void> {
  const session = activeMpvSession.value;
  if (!session) return;
  await switchNativeMpvLine(session.lineId, { startSecondsOverride: 0, forceSameLine: true });
}

export async function retryNativeMpvCurrentLine(): Promise<void> {
  const session = activeMpvSession.value;
  if (!session) return;
  await switchNativeMpvLine(session.lineId, { forceSameLine: true });
}

export async function mountNativeMpvLocalSubtitle(filePath?: string): Promise<void> {
  if (!activeMpvSession.value) return;
  const res = await addMpvSubtitle(filePath ? { filePath } : undefined);
  if (res.canceled) return;
  if (res.ok) {
    pushToast('success', `已挂载本地字幕：${res.fileName || '字幕文件'}`);
  } else {
    pushToast('error', res.error || '挂载本地字幕失败');
  }
}

export async function runNativeMpvCommand(args: unknown[]): Promise<boolean> {
  if (!activeMpvSession.value) return false;
  const res = await sendMpvCommand(args);
  if (!res.ok && res.error) {
    pushToast('error', res.error);
  }
  return res.ok;
}

export async function adjustNativeMpvSubDelay(deltaSeconds: number): Promise<void> {
  if (!activeMpvSession.value) return;
  if (deltaSeconds === 0) {
    const ok = await runNativeMpvCommand(['set_property', 'sub-delay', 0]);
    if (ok) {
      await sendMpvCommand(['show-text', '字幕时间已重置同步', 1800]);
    }
    return;
  }
  const ok = await runNativeMpvCommand(['add', 'sub-delay', deltaSeconds]);
  if (ok) {
    const next = Number(((activeMpvSession.value.subDelay || 0) + deltaSeconds).toFixed(1));
    const sign = next > 0 ? `+${next}` : `${next}`;
    await sendMpvCommand(['show-text', `字幕时间微调：${sign} 秒`, 1800]);
  }
}

export async function selectNativeMpvAudioTrack(trackId: number): Promise<void> {
  const ok = await runNativeMpvCommand(['set_property', 'aid', trackId]);
  if (ok) {
    await sendMpvCommand(['show-text', `已切换音轨 #${trackId}`, 1800]);
  }
}

export async function selectNativeMpvSubTrack(trackId: number | 'no'): Promise<void> {
  const ok = await runNativeMpvCommand(['set_property', 'sid', trackId]);
  if (ok) {
    await sendMpvCommand(['show-text', trackId === 'no' ? '已关闭字幕' : `已切换字幕 #${trackId}`, 1800]);
  }
}

export async function playNativeMpvEpisode(episode: EmbyItem): Promise<void> {
  await openBuiltInPlayer(episode, undefined, undefined, { forceNativeMpv: true });
}

export async function switchNativeMpvToWebPlayer(): Promise<void> {
  const session = activeMpvSession.value;
  if (!session) return;
  const resumeSec = Math.floor(session.timePos || 0);
  const nextPlayback: PlaybackResolution = {
    ...session.playback,
    resumeSeconds: resumeSec,
  };
  await stopNativeMpvSession(true);
  activePlayback.value = nextPlayback;
  pushToast('info', '已切换回主窗口影院播放');
}

async function startNativeAndroidPlayback(resolved: PlaybackResolution): Promise<void> {
  const ctx = authContext.value;
  const line = activeLine.value;
  if (!ctx || !line) {
    activePlayback.value = resolved;
    return;
  }

  let episodes: EmbyItem[] = [];
  if (resolved.item.Type === 'Episode' && resolved.item.SeriesId) {
    try {
      episodes = await fetchSeasonEpisodes(ctx, resolved.item.SeriesId, resolved.item.SeasonId);
    } catch {
      episodes = [];
    }
  }
  const epIdx = episodes.findIndex((e) => e.Id === resolved.item.Id);
  const hasPrev = epIdx > 0;
  const hasNext = epIdx >= 0 && epIdx < episodes.length - 1;

  const cleanBase = normalizeBaseUrl(ctx.baseUrl);
  const sourceId = resolved.mediaSource.Id || resolved.item.Id;
  const subTracks = (resolved.mediaSource.MediaStreams || [])
    .filter((s) => String(s.Type || '').toLowerCase() === 'subtitle' && s.IsExternal === true)
    .map((s) => {
      const rawUrl = s.DeliveryUrl
        ? remapStreamUrlToLine(s.DeliveryUrl, cleanBase, ctx.accessToken)
        : `${cleanBase}/Videos/${resolved.item.Id}/${sourceId}/Subtitles/${s.Index}/0/Stream.vtt?api_key=${encodeURIComponent(ctx.accessToken)}`;
      return {
        label: s.DisplayTitle || s.Title || s.Language || `字幕 #${s.Index}`,
        language: s.Language || '',
        url: rawUrl,
        isDefault: Boolean(s.IsDefault),
      };
    });

  const devId = deviceIdentity.value?.deviceId || 'cas-mobile';
  const streamUrl = remapStreamUrlToLine(resolved.directUrl, cleanBase, ctx.accessToken, ctx.userId, devId);
  void reportPlaybackEvent(ctx, 'start', {
    itemId: resolved.item.Id,
    mediaSourceId: sourceId,
    playSessionId: resolved.playSessionId,
    positionSeconds: resolved.resumeSeconds || 0,
    isPaused: false,
  });

  const result = await playNativeAndroidVideo({
    url: streamUrl,
    title: resolved.displayTitle,
    subtitle: line.name,
    resumeMs: Math.max(0, Math.floor((resolved.resumeSeconds || 0) * 1000)),
    authToken: ctx.accessToken,
    subtitles: subTracks,
    hasPrev,
    hasNext,
  });

  if (!result || result.error) {
    pushToast('info', `${result?.error || '原生全格式引擎暂不可用'}，已切换内置网页影院播放`);
    activePlayback.value = resolved;
    return;
  }

  const posSec = Math.max(0, Math.floor((result.positionMs || 0) / 1000));
  void reportPlaybackEvent(ctx, 'stop', {
    itemId: resolved.item.Id,
    mediaSourceId: sourceId,
    playSessionId: resolved.playSessionId,
    positionSeconds: posSec,
    isPaused: false,
  });

  if (result.action === 'next' && hasNext) {
    await openBuiltInPlayer(episodes[epIdx + 1]);
  } else if (result.action === 'prev' && hasPrev) {
    await openBuiltInPlayer(episodes[epIdx - 1]);
  } else if (result.action === 'ended' && hasNext) {
    await openBuiltInPlayer(episodes[epIdx + 1]);
  } else if (result.action === 'switch_line') {
    showLineModal.value = true;
  }
}

export async function openBuiltInPlayer(
  item: EmbyItem,
  preferredMediaSourceId?: string,
  audioStreamIndex?: number,
  options?: { forceWebPlayer?: boolean; forceNativeMpv?: boolean }
): Promise<void> {
  const ctx = authContext.value;
  if (!ctx) {
    pushToast('error', '请先登录影库账号');
    return;
  }
  playbackLoading.value = true;
  try {
    const resolved = await resolvePlayback(ctx, item, preferredMediaSourceId, audioStreamIndex);

    const canUseMpv = platformKind.value === 'windows' && mpvStatus.value.available;
    const shouldUseMpv =
      canUseMpv &&
      !options?.forceWebPlayer &&
      (Boolean(options?.forceNativeMpv) ||
        preferredPlayMode.value === 'mpv' ||
        (preferredPlayMode.value === 'auto' && needsNativeFullFormatEngine(resolved.mediaSource)));

    const shouldUseAndroidNative =
      (platformKind.value === 'android' || platformKind.value === 'ios') &&
      !options?.forceWebPlayer &&
      (preferredPlayMode.value === 'mpv' ||
        (preferredPlayMode.value === 'auto' && needsNativeFullFormatEngine(resolved.mediaSource)));

    if (shouldUseMpv) {
      activePlayback.value = null;
      await startNativeMpvPlayback(resolved);
    } else if (shouldUseAndroidNative) {
      activePlayback.value = null;
      playbackLoading.value = false;
      await startNativeAndroidPlayback(resolved);
      return;
    } else {
      if (activeMpvSession.value) {
        await stopNativeMpvSession(true);
      }
      activePlayback.value = resolved;
    }
  } catch (err) {
    pushToast('error', err instanceof Error ? err.message : '获取播放地址失败，请尝试切换线路');
  } finally {
    playbackLoading.value = false;
  }
}

export function closeBuiltInPlayer(): void {
  activePlayback.value = null;
}

export async function playWithExternalPlayer(
  item: EmbyItem,
  opts?: { mediaSourceId?: string; playerId?: string; directUrlOverride?: string; titleOverride?: string }
): Promise<void> {
  const ctx = authContext.value;
  if (!ctx) {
    pushToast('error', '请先登录影库账号');
    return;
  }

  let streamUrl = opts?.directUrlOverride || '';
  let title = opts?.titleOverride || item.Name || 'CloudAutoStrm';

  if (!streamUrl) {
    playbackLoading.value = true;
    try {
      const resolved = await resolvePlayback(ctx, item, opts?.mediaSourceId);
      streamUrl = resolved.directUrl;
      title = resolved.displayTitle;
    } catch (err) {
      pushToast('error', err instanceof Error ? err.message : '解析播放地址失败');
      return;
    } finally {
      playbackLoading.value = false;
    }
  }

  const chosenId = opts?.playerId || preferredPlayerId.value;
  let executablePath = '';
  let packageName = '';

  if (chosenId === 'custom' && customPlayerPath.value) {
    executablePath = customPlayerPath.value;
  } else {
    const match = detectedPlayers.value.find((p) => p.id === chosenId);
    if (match) {
      executablePath = match.executablePath || '';
      packageName = match.packageName || '';
    }
  }

  const res = await launchExternalPlayer({
    url: streamUrl,
    title,
    playerId: chosenId,
    executablePath,
    packageName,
  });

  if (res.ok) {
    pushToast('success', '已调用本机播放器打开影片');
  } else {
    pushToast('info', res.error || '拉起本机播放器失败');
  }
}

export async function copyPlaybackDirectLink(
  item: EmbyItem,
  opts?: { mediaSourceId?: string; directUrlOverride?: string }
): Promise<void> {
  const ctx = authContext.value;
  if (!ctx) return;

  let streamUrl = opts?.directUrlOverride || '';
  if (!streamUrl) {
    try {
      const resolved = await resolvePlayback(ctx, item, opts?.mediaSourceId);
      streamUrl = resolved.directUrl;
    } catch {
      pushToast('error', '获取直链失败，请稍后重试');
      return;
    }
  }

  const ok = await copyTextToClipboard(streamUrl);
  if (ok) {
    pushToast('success', '播放直链已复制到剪贴板');
  } else {
    pushToast('error', '复制失败，请手动重试');
  }
}
