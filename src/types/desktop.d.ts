import type {
  DetectedPlayer,
  DeviceIdentity,
  MpvEngineSnapshot,
  MpvEngineStatus,
  MpvPlaybackEvent,
} from './media';

export interface NativeHttpRequestOptions {
  url: string;
  method?: string;
  headers?: Record<string, string>;
  body?: unknown;
  timeoutMs?: number;
  responseType?: 'json' | 'text' | 'base64';
}

export interface NativeHttpResponse<T = unknown> {
  ok: boolean;
  status: number;
  statusText: string;
  headers: Record<string, string>;
  data: T | null;
  finalUrl: string;
  elapsedMs: number;
  error: string | null;
}

export interface MpvStageBounds {
  x: number;
  y: number;
  width: number;
  height: number;
  visible: boolean;
}

export interface MpvStartOptions {
  url: string;
  title?: string;
  token?: string;
  wid?: string;
  noEmbed?: boolean;
  resumeSeconds?: number;
  subtitles?: Array<string | { url: string; title?: string; lang?: string }>;
}

export interface MpvSwitchUrlOptions {
  url: string;
  startSeconds?: number;
  title?: string;
  token?: string;
  lineName?: string;
  subtitles?: string[];
}

export interface DesktopBridge {
  isElectron: boolean;
  request: <T = unknown>(opts: NativeHttpRequestOptions) => Promise<NativeHttpResponse<T>>;
  getDeviceIdentity: () => Promise<DeviceIdentity>;
  detectPlayers: () => Promise<DetectedPlayer[]>;
  launchPlayer: (opts: {
    playerId?: string;
    executablePath?: string;
    url: string;
    title: string;
  }) => Promise<{ ok: boolean; error?: string; executablePath?: string }>;
  pickCustomPlayer: () => Promise<{ canceled: boolean; executablePath: string }>;
  openExternal: (url: string) => Promise<{ ok: boolean; error?: string }>;
  getAppInfo: () => Promise<{ version: string; platform: string; arch: string; electron: string }>;
  mpvStatus: () => Promise<MpvEngineStatus>;
  mpvSetBounds: (bounds: MpvStageBounds) => Promise<{ ok: boolean; wid?: string }>;
  mpvStart: (opts: MpvStartOptions) => Promise<{ ok: boolean; state?: MpvEngineSnapshot; error?: string }>;
  mpvCommand: (args: unknown[]) => Promise<{ ok: boolean; data?: unknown; error?: string }>;
  mpvAddSubtitle: (opts?: {
    filePath?: string;
  }) => Promise<{ ok: boolean; canceled?: boolean; filePath?: string; fileName?: string; error?: string }>;
  mpvSwitchUrl: (
    opts: MpvSwitchUrlOptions
  ) => Promise<{ ok: boolean; startSeconds?: number; state?: MpvEngineSnapshot; error?: string }>;
  mpvStop: () => Promise<{ ok: boolean; lastPosition?: number }>;
  onMpvEvent: (listener: (event: MpvPlaybackEvent) => void) => () => void;
  toggleFullscreen: () => Promise<{ ok: boolean; fullScreen: boolean }>;
  isFullscreen: () => Promise<boolean>;
  setTheme: (
    theme: 'dark' | 'light',
    sourceMode?: 'dark' | 'light' | 'system',
    opts?: { temporary?: boolean }
  ) => Promise<{
    ok: boolean;
    theme: 'dark' | 'light';
    source?: 'dark' | 'light' | 'system';
    systemDark?: boolean;
  }>;
  onFullscreenChange: (listener: (isFullScreen: boolean) => void) => () => void;
}

declare global {
  interface Window {
    casDesktop?: DesktopBridge;
  }
}

export {};
