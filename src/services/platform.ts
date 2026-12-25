import { Capacitor, CapacitorHttp, registerPlugin } from '@capacitor/core';
import type {
  MpvStageBounds,
  MpvStartOptions,
  MpvSwitchUrlOptions,
  NativeHttpRequestOptions,
  NativeHttpResponse,
} from '@/types/desktop';
import type {
  DetectedPlayer,
  DeviceIdentity,
  MpvEngineSnapshot,
  MpvEngineStatus,
  MpvPlaybackEvent,
  PlatformKind,
} from '@/types/media';

interface ExternalPlayerPluginContract {
  openVideo(options: {
    url: string;
    title: string;
    packageName?: string;
  }): Promise<{ ok: boolean; launchedPackage?: string; message?: string }>;
  listPlayers(): Promise<{
    players: Array<{
      id: string;
      name: string;
      packageName: string;
      installed: boolean;
      description: string;
    }>;
  }>;
}

const AndroidExternalPlayer = registerPlugin<ExternalPlayerPluginContract>('ExternalPlayer');

export interface NativeAndroidSubtitleTrack {
  label: string;
  language?: string;
  url: string;
  mimeType?: string;
  isDefault?: boolean;
}

export interface NativeAndroidPlayOptions {
  url: string;
  title: string;
  subtitle?: string;
  resumeMs?: number;
  authToken?: string;
  userAgent?: string;
  subtitles?: NativeAndroidSubtitleTrack[];
  hasPrev?: boolean;
  hasNext?: boolean;
}

export interface NativeAndroidPlayResult {
  completed: boolean;
  positionMs: number;
  durationMs: number;
  action: 'close' | 'ended' | 'next' | 'prev' | 'switch_line';
  error?: string;
}

const AndroidNativePlayer = registerPlugin<{
  play(options: NativeAndroidPlayOptions): Promise<NativeAndroidPlayResult>;
}>('NativePlayer');

export async function playNativeAndroidVideo(
  options: NativeAndroidPlayOptions
): Promise<NativeAndroidPlayResult | null> {
  if (!isAndroidApp() && !isIosApp()) return null;
  try {
    return await AndroidNativePlayer.play(options);
  } catch (err) {
    return {
      completed: false,
      positionMs: 0,
      durationMs: 0,
      action: 'close',
      error: err instanceof Error ? err.message : '原生全格式播放器启动失败',
    };
  }
}

const STORAGE_DEVICE_KEY = 'cas_client_device_identity_v1';

let cachedIdentity: DeviceIdentity | null = null;

export function getPlatformKind(): PlatformKind {
  if (typeof window !== 'undefined' && window.casDesktop?.isElectron) {
    return 'windows';
  }
  if (Capacitor.isNativePlatform() && Capacitor.getPlatform() === 'android') {
    return 'android';
  }
  if (Capacitor.isNativePlatform() && Capacitor.getPlatform() === 'ios') {
    return 'ios';
  }
  return 'web';
}

export function isElectronApp(): boolean {
  return getPlatformKind() === 'windows';
}

export function isAndroidApp(): boolean {
  return getPlatformKind() === 'android';
}

export function isIosApp(): boolean {
  return getPlatformKind() === 'ios';
}

function generateFallbackUuid(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID();
  }
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0;
    const v = c === 'x' ? r : (r & 0x3) | 0x8;
    return v.toString(16);
  });
}

async function createWebCryptoFingerprint(seed: string): Promise<{ publicKey: string; fingerprint: string; algorithm: string }> {
  try {
    if (typeof crypto !== 'undefined' && crypto.subtle) {
      const kp = await crypto.subtle.generateKey(
        { name: 'ECDSA', namedCurve: 'P-256' },
        true,
        ['sign', 'verify']
      );
      const spki = await crypto.subtle.exportKey('spki', kp.publicKey);
      const digest = await crypto.subtle.digest('SHA-256', spki);
      const bytes = new Uint8Array(spki);
      let bin = '';
      for (let i = 0; i < bytes.length; i += 1) bin += String.fromCharCode(bytes[i]);
      const publicKey = btoa(bin);
      const fingerprint = Array.from(new Uint8Array(digest))
        .map((b) => b.toString(16).padStart(2, '0'))
        .join('')
        .slice(0, 16);
      return { publicKey, fingerprint, algorithm: 'ec-p256' };
    }
  } catch {
    // Fallback below on insecure HTTP contexts
  }
  const clean = seed.replace(/-/g, '').slice(0, 16).padEnd(16, '0');
  return { publicKey: '', fingerprint: clean, algorithm: 'local-id' };
}

export async function getDeviceIdentity(): Promise<DeviceIdentity> {
  if (cachedIdentity) return cachedIdentity;

  if (window.casDesktop?.getDeviceIdentity) {
    try {
      const id = await window.casDesktop.getDeviceIdentity();
      cachedIdentity = id;
      return id;
    } catch {
      // Fallback below
    }
  }

  const platform = getPlatformKind();
  const defaultDeviceName =
    platform === 'ios'
      ? 'CloudAutoStrm-iOS'
      : platform === 'android'
        ? 'CloudAutoStrm-Android'
        : 'CloudAutoStrm-Web';

  const normalizeAsciiDeviceName = (raw?: string): string => {
    const clean = (raw || '').replace(/[^\x20-\x7E]/g, '').replace(/["\\\r\n]/g, '').trim();
    return clean || defaultDeviceName;
  };

  try {
    const saved = localStorage.getItem(STORAGE_DEVICE_KEY);
    if (saved) {
      const parsed = JSON.parse(saved) as Partial<DeviceIdentity>;
      if (parsed.deviceId && parsed.fingerprint) {
        const cleanName = normalizeAsciiDeviceName(parsed.deviceName);
        cachedIdentity = {
          deviceId: parsed.deviceId,
          deviceName: cleanName,
          publicKey: parsed.publicKey || '',
          fingerprint: parsed.fingerprint,
          algorithm: parsed.algorithm || 'local-id',
          platform,
        };
        if (cleanName !== parsed.deviceName) {
          try {
            localStorage.setItem(STORAGE_DEVICE_KEY, JSON.stringify(cachedIdentity));
          } catch {
            // Ignore quota error
          }
        }
        return cachedIdentity;
      }
    }
  } catch {
    // Ignore parse error
  }

  const deviceId = generateFallbackUuid();
  const keyInfo = await createWebCryptoFingerprint(deviceId);
  const identity: DeviceIdentity = {
    deviceId,
    deviceName: defaultDeviceName,
    publicKey: keyInfo.publicKey,
    fingerprint: keyInfo.fingerprint,
    algorithm: keyInfo.algorithm,
    platform,
  };

  try {
    localStorage.setItem(STORAGE_DEVICE_KEY, JSON.stringify(identity));
  } catch {
    // Ignore storage quota error
  }

  cachedIdentity = identity;
  return identity;
}

export async function platformRequest<T = unknown>(
  opts: NativeHttpRequestOptions
): Promise<NativeHttpResponse<T>> {
  const startedAt = Date.now();
  const method = (opts.method || 'GET').toUpperCase();

  // 1. Electron Native Node HTTP proxy (zero CORS)
  if (window.casDesktop?.request) {
    return window.casDesktop.request<T>(opts);
  }

  // 2. Capacitor Native HTTP on Android / iOS (zero CORS)
  if (Capacitor.isNativePlatform()) {
    try {
      const headers: Record<string, string> = {};
      for (const [k, v] of Object.entries(opts.headers || {})) {
        // Ensure strict ASCII header values for iOS URLSession / Emby HTTP.sys compatibility
        headers[k] = String(v ?? '').replace(/[^\x20-\x7E]/g, '').trim();
      }
      if (opts.body !== undefined && opts.body !== null && method !== 'GET' && method !== 'HEAD') {
        if (!Object.keys(headers).some((k) => k.toLowerCase() === 'content-type')) {
          headers['Content-Type'] = 'application/json';
        }
      }
      const res = await CapacitorHttp.request({
        url: opts.url,
        method,
        headers,
        data: opts.body,
        connectTimeout: opts.timeoutMs || 15000,
        readTimeout: opts.timeoutMs || 15000,
        responseType: opts.responseType === 'base64' ? 'blob' : opts.responseType || 'json',
      });
      const ok = res.status >= 200 && res.status < 300;
      return {
        ok,
        status: res.status,
        statusText: ok ? 'OK' : `HTTP_${res.status}`,
        headers: res.headers || {},
        data: (res.data ?? null) as T | null,
        finalUrl: res.url || opts.url,
        elapsedMs: Date.now() - startedAt,
        error: ok ? null : `服务返回状态 ${res.status}`,
      };
    } catch {
      return {
        ok: false,
        status: 0,
        statusText: 'NETWORK_ERROR',
        headers: {},
        data: null,
        finalUrl: opts.url,
        elapsedMs: Date.now() - startedAt,
        error: '暂时无法连接到该地址，请检查网络或切换其他线路',
      };
    }
  }

  // 3. Web browser fetch fallback (for Vite dev preview)
  const controller = new AbortController();
  const timer = window.setTimeout(() => controller.abort(), opts.timeoutMs || 15000);
  try {
    const headers: Record<string, string> = { ...(opts.headers || {}) };
    let body: BodyInit | undefined;
    if (opts.body !== undefined && opts.body !== null && method !== 'GET' && method !== 'HEAD') {
      if (typeof opts.body === 'string') {
        body = opts.body;
      } else {
        body = JSON.stringify(opts.body);
        if (!Object.keys(headers).some((k) => k.toLowerCase() === 'content-type')) {
          headers['Content-Type'] = 'application/json; charset=utf-8';
        }
      }
    }

    const res = await fetch(opts.url, {
      method,
      headers,
      body,
      signal: controller.signal,
    });

    let data: unknown = null;
    if (opts.responseType === 'text') {
      data = await res.text();
    } else {
      const text = await res.text();
      if (text.trim()) {
        try {
          data = JSON.parse(text);
        } catch {
          data = text;
        }
      }
    }

    const respHeaders: Record<string, string> = {};
    res.headers.forEach((v, k) => {
      respHeaders[k.toLowerCase()] = v;
    });

    return {
      ok: res.ok,
      status: res.status,
      statusText: res.statusText,
      headers: respHeaders,
      data: data as T | null,
      finalUrl: res.url || opts.url,
      elapsedMs: Date.now() - startedAt,
      error: res.ok ? null : `服务返回状态 ${res.status}`,
    };
  } catch (err) {
    const aborted = err instanceof DOMException && err.name === 'AbortError';
    return {
      ok: false,
      status: 0,
      statusText: aborted ? 'ETIMEDOUT' : 'NETWORK_ERROR',
      headers: {},
      data: null,
      finalUrl: opts.url,
      elapsedMs: Date.now() - startedAt,
      error: aborted
        ? '连接超时，该线路可能暂时不可达'
        : '无法连接服务地址，请检查网络或在客户端内直接打开',
    };
  } finally {
    window.clearTimeout(timer);
  }
}

export async function detectExternalPlayers(): Promise<DetectedPlayer[]> {
  if (window.casDesktop?.detectPlayers) {
    try {
      return await window.casDesktop.detectPlayers();
    } catch {
      return [];
    }
  }

  if (isAndroidApp() || isIosApp()) {
    try {
      const res = await AndroidExternalPlayer.listPlayers();
      if (res?.players?.length) {
        return res.players;
      }
    } catch {
      // Fall back to preset chooser list
    }
    return [
      {
        id: 'android-chooser',
        name: '系统视频播放器选择',
        installed: true,
        packageName: '',
        description: '弹出手机已安装的播放器列表（支持 VidHub、mpv、MX Player、VLC、Nova）',
      },
      {
        id: 'vidhub',
        name: 'VidHub',
        installed: false,
        packageName: 'com.okaapps.vidhub',
        description: '高颜值影院级移动端播放器',
      },
      {
        id: 'mpv-android',
        name: 'mpv-android',
        installed: false,
        packageName: 'is.xyz.mpv',
        description: '强悍软硬解播放器，兼容各类字幕与高码率',
      },
      {
        id: 'mxplayer',
        name: 'MX Player',
        installed: false,
        packageName: 'com.mxtech.videoplayer.ad',
        description: '经典安卓手势视频播放器',
      },
      {
        id: 'vlc-android',
        name: 'VLC',
        installed: false,
        packageName: 'org.videolan.vlc',
        description: '全能视频播放器',
      },
    ];
  }

  return [];
}

export async function launchExternalPlayer(opts: {
  url: string;
  title: string;
  playerId?: string;
  executablePath?: string;
  packageName?: string;
}): Promise<{ ok: boolean; error?: string }> {
  if (window.casDesktop?.launchPlayer) {
    return window.casDesktop.launchPlayer({
      url: opts.url,
      title: opts.title,
      playerId: opts.playerId,
      executablePath: opts.executablePath,
    });
  }

  if (isAndroidApp() || isIosApp()) {
    try {
      const res = await AndroidExternalPlayer.openVideo({
        url: opts.url,
        title: opts.title,
        packageName: opts.packageName || '',
      });
      if (res?.ok) {
        return { ok: true };
      }
      return { ok: false, error: res?.message || '手机上未找到可用的外部视频播放器' };
    } catch {
      return { ok: false, error: '拉起手机播放器失败，您可以复制播放地址后手动打开' };
    }
  }

  // Web preview fallback: copy link & inform user
  const copied = await copyTextToClipboard(opts.url);
  return {
    ok: false,
    error: copied
      ? '网页预览模式无法直接拉起本地软件，已帮您复制播放地址，请粘贴到播放器打开'
      : '请使用 Windows 桌面端或 Android 客户端一键拉起本机播放器',
  };
}

export async function pickCustomPlayerBinary(): Promise<string | null> {
  if (!window.casDesktop?.pickCustomPlayer) return null;
  const res = await window.casDesktop.pickCustomPlayer();
  if (res.canceled || !res.executablePath) return null;
  return res.executablePath;
}

export async function openExternalUrl(url: string): Promise<void> {
  if (window.casDesktop?.openExternal) {
    await window.casDesktop.openExternal(url);
    return;
  }
  window.open(url, '_blank', 'noopener,noreferrer');
}

export async function copyTextToClipboard(text: string): Promise<boolean> {
  try {
    if (navigator.clipboard && window.isSecureContext) {
      await navigator.clipboard.writeText(text);
      return true;
    }
  } catch {
    // Fallback below for LAN HTTP
  }

  try {
    const textarea = document.createElement('textarea');
    textarea.value = text;
    textarea.setAttribute('readonly', '');
    textarea.style.position = 'fixed';
    textarea.style.left = '-9999px';
    textarea.style.top = '0';
    document.body.appendChild(textarea);
    textarea.select();
    textarea.setSelectionRange(0, text.length);
    const ok = document.execCommand('copy');
    document.body.removeChild(textarea);
    return ok;
  } catch {
    return false;
  }
}

export async function getMpvEngineStatus(): Promise<MpvEngineStatus> {
  if (window.casDesktop?.mpvStatus) {
    try {
      return await window.casDesktop.mpvStatus();
    } catch {
      // fall through
    }
  }
  return {
    available: false,
    executablePath: '',
    source: 'none',
  };
}

export async function startMpvEngine(
  opts: MpvStartOptions
): Promise<{ ok: boolean; state?: MpvEngineSnapshot; error?: string }> {
  if (!window.casDesktop?.mpvStart) {
    return { ok: false, error: '当前运行环境不支持内置原生全格式引擎' };
  }
  return window.casDesktop.mpvStart(opts);
}

export async function sendMpvCommand(
  args: unknown[]
): Promise<{ ok: boolean; data?: unknown; error?: string }> {
  if (!window.casDesktop?.mpvCommand) {
    return { ok: false, error: '当前运行环境不支持内置原生引擎控制' };
  }
  return window.casDesktop.mpvCommand(args);
}

export async function addMpvSubtitle(opts?: {
  filePath?: string;
}): Promise<{ ok: boolean; canceled?: boolean; filePath?: string; fileName?: string; error?: string }> {
  if (!window.casDesktop?.mpvAddSubtitle) {
    return { ok: false, error: '当前运行环境不支持挂载本地字幕到内置引擎' };
  }
  return window.casDesktop.mpvAddSubtitle(opts);
}

export async function switchMpvUrl(
  opts: MpvSwitchUrlOptions
): Promise<{ ok: boolean; startSeconds?: number; state?: MpvEngineSnapshot; error?: string }> {
  if (!window.casDesktop?.mpvSwitchUrl) {
    return { ok: false, error: '当前运行环境不支持内置引擎无缝换线' };
  }
  return window.casDesktop.mpvSwitchUrl(opts);
}

export async function stopMpvEngine(): Promise<{ ok: boolean; lastPosition?: number }> {
  if (!window.casDesktop?.mpvStop) {
    return { ok: true, lastPosition: 0 };
  }
  return window.casDesktop.mpvStop();
}

export function subscribeMpvEvents(listener: (event: MpvPlaybackEvent) => void): () => void {
  if (!window.casDesktop?.onMpvEvent) {
    return () => undefined;
  }
  return window.casDesktop.onMpvEvent(listener);
}

export async function setMpvBounds(bounds: MpvStageBounds): Promise<{ ok: boolean; wid?: string }> {
  if (!window.casDesktop?.mpvSetBounds) {
    return { ok: false };
  }
  try {
    return await window.casDesktop.mpvSetBounds(bounds);
  } catch {
    return { ok: false };
  }
}

export async function toggleDesktopFullscreen(): Promise<{ ok: boolean; fullScreen: boolean }> {
  if (window.casDesktop?.toggleFullscreen) {
    try {
      return await window.casDesktop.toggleFullscreen();
    } catch {
      return { ok: false, fullScreen: false };
    }
  }
  try {
    if (!document.fullscreenElement) {
      await document.documentElement.requestFullscreen();
      return { ok: true, fullScreen: true };
    }
    await document.exitFullscreen();
    return { ok: true, fullScreen: false };
  } catch {
    return { ok: false, fullScreen: Boolean(document.fullscreenElement) };
  }
}

export async function getDesktopFullscreen(): Promise<boolean> {
  if (window.casDesktop?.isFullscreen) {
    try {
      return await window.casDesktop.isFullscreen();
    } catch {
      return false;
    }
  }
  return Boolean(document.fullscreenElement);
}

export function subscribeDesktopFullscreen(listener: (isFull: boolean) => void): () => void {
  if (window.casDesktop?.onFullscreenChange) {
    return window.casDesktop.onFullscreenChange(listener);
  }
  const onChange = () => listener(Boolean(document.fullscreenElement));
  document.addEventListener('fullscreenchange', onChange);
  return () => document.removeEventListener('fullscreenchange', onChange);
}

export async function syncDesktopTheme(
  theme: 'dark' | 'light',
  sourceMode?: 'dark' | 'light' | 'system',
  opts?: { temporary?: boolean }
): Promise<{
  ok: boolean;
  theme: 'dark' | 'light';
  source?: 'dark' | 'light' | 'system';
  systemDark?: boolean;
} | null> {
  if (!window.casDesktop?.setTheme) {
    return null;
  }
  try {
    return await window.casDesktop.setTheme(theme, sourceMode, opts);
  } catch {
    return null;
  }
}
