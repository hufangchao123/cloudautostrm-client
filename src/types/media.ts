export type PlatformKind = 'windows' | 'android' | 'ios' | 'web';

export interface DeviceIdentity {
  deviceId: string;
  deviceName: string;
  publicKey: string;
  fingerprint: string;
  algorithm: string;
  platform: PlatformKind;
}

export interface EdgeLine {
  id: string;
  name: string;
  url: string;
  tag?: string;
}

export interface ServerProfile {
  id: string;
  name: string;
  username: string;
  userId: string;
  accessToken: string;
  serverId: string;
  serverName?: string;
  lines: EdgeLine[];
  activeLineId: string;
  byoPortalUrl?: string;
  byoAccessCode?: string;
  lastLoginAt: number;
}

export interface LineLatency {
  lineId: string;
  ok: boolean;
  ms: number | null;
  checkedAt: number;
  serverName?: string;
  error?: string;
}

export interface EmbyUserData {
  PlaybackPositionTicks?: number;
  PlayedPercentage?: number;
  Played?: boolean;
  IsFavorite?: boolean;
  UnplayedItemCount?: number;
}

export interface EmbyMediaStream {
  Index: number;
  Type: 'Video' | 'Audio' | 'Subtitle' | string;
  Codec?: string;
  Profile?: string;
  Language?: string;
  DisplayTitle?: string;
  Title?: string;
  Width?: number;
  Height?: number;
  BitRate?: number;
  BitDepth?: number;
  VideoRange?: string;
  VideoRangeType?: string;
  ColorTransfer?: string;
  Channels?: number;
  IsDefault?: boolean;
  IsExternal?: boolean;
  DeliveryUrl?: string;
}

export interface EmbyMediaSource {
  Id: string;
  Name?: string;
  Path?: string;
  Container?: string;
  Size?: number;
  Bitrate?: number;
  RunTimeTicks?: number;
  DirectStreamUrl?: string;
  TranscodingUrl?: string;
  SupportsDirectPlay?: boolean;
  SupportsDirectStream?: boolean;
  SupportsTranscoding?: boolean;
  MediaStreams?: EmbyMediaStream[];
}

export interface EmbyPerson {
  Name: string;
  Role?: string;
  Type?: string;
}

export interface EmbyItem {
  Id: string;
  Name: string;
  OriginalTitle?: string;
  Type: string;
  CollectionType?: string;
  Overview?: string;
  ProductionYear?: number;
  CommunityRating?: number;
  OfficialRating?: string;
  RunTimeTicks?: number;
  Genres?: string[];
  Taglines?: string[];
  Studios?: Array<{ Name: string }>;
  People?: EmbyPerson[];
  SeriesId?: string;
  SeriesName?: string;
  SeasonId?: string;
  SeasonName?: string;
  ParentIndexNumber?: number;
  IndexNumber?: number;
  ChildCount?: number;
  PrimaryImageAspectRatio?: number;
  ImageTags?: Record<string, string>;
  BackdropImageTags?: string[];
  ParentBackdropImageTags?: string[];
  ParentBackdropItemId?: string;
  SeriesPrimaryImageTag?: string;
  UserData?: EmbyUserData;
  MediaSources?: EmbyMediaSource[];
}

export interface PlaybackResolution {
  item: EmbyItem;
  mediaSource: EmbyMediaSource;
  playSessionId: string;
  directUrl: string;
  hlsUrl: string;
  resumeSeconds: number;
  displayTitle: string;
}

export interface DetectedPlayer {
  id: string;
  name: string;
  installed: boolean;
  executablePath?: string;
  packageName?: string;
  description: string;
}

export type AppTab = 'home' | 'library' | 'search' | 'byo' | 'account';

export interface ToastMessage {
  id: number;
  kind: 'success' | 'error' | 'info';
  text: string;
}

export type PlayModePreference = 'auto' | 'mpv' | 'direct' | 'compat';

export type ThemeMode = 'dark' | 'light' | 'system';

export type ResolvedTheme = 'dark' | 'light';

export interface MpvTrackInfo {
  id: number;
  type: 'video' | 'audio' | 'sub' | string;
  title?: string;
  lang?: string;
  codec?: string;
  selected?: boolean;
  external?: boolean;
  default?: boolean;
}

export interface MpvEngineSnapshot {
  running: boolean;
  connected: boolean;
  pid: number;
  executablePath: string;
  source: 'bundled' | 'vendor' | 'system' | 'none';
  url: string;
  title: string;
  timePos: number;
  duration: number;
  paused: boolean;
  eofReached: boolean;
  buffering: boolean;
  volume: number;
  speed: number;
  sid: number | string | boolean;
  aid: number | string | boolean;
  subDelay: number;
  trackList: MpvTrackInfo[];
}

export interface MpvEngineStatus {
  available: boolean;
  executablePath: string;
  source: 'bundled' | 'vendor' | 'system' | 'none';
  state?: MpvEngineSnapshot;
}

export interface MpvPlaybackEvent {
  type: 'started' | 'property' | 'lifecycle' | 'exit' | 'error';
  name?: string;
  data?: unknown;
  event?: string;
  reason?: string;
  code?: number;
  signal?: string;
  eofReached?: boolean;
  lastPosition?: number;
  error?: string;
  state?: MpvEngineSnapshot;
}

export interface ActiveMpvSession {
  playback: PlaybackResolution;
  lineId: string;
  lineName: string;
  running: boolean;
  connected: boolean;
  buffering: boolean;
  paused: boolean;
  timePos: number;
  duration: number;
  volume: number;
  speed: number;
  sid: number | string | boolean;
  aid: number | string | boolean;
  subDelay: number;
  tracks: MpvTrackInfo[];
  eofReached: boolean;
  minimized: boolean;
  startedAt: number;
  lastError: string;
  episodes: EmbyItem[];
  episodesLoading: boolean;
}

export type ByoDriveType =
  | '115'
  | 'quark'
  | '123pan'
  | 'alipan'
  | 'baidu'
  | 'cloud189'
  | 'uc'
  | 'xunlei'
  | 'cloud139'
  | 'guangya';

export interface ByoDriveCatalogItem {
  type: ByoDriveType;
  name: string;
  shortTag: string;
  subtitle: string;
  supportsQr: boolean;
  supportsCredential: boolean;
  credentialModeLabel: string;
  credentialInputLabel: string;
  credentialPlaceholder: string;
  credentialHelperTip: string;
  secondaryFieldLabel?: string;
  secondaryFieldPlaceholder?: string;
  secondaryFieldKey?: 'secret' | 'password';
  enabled?: boolean;
}

export interface ByoBinding {
  id: string;
  driveType: ByoDriveType | string;
  driveLabel: string;
  accountName: string;
  status: string;
  updatedAt?: string;
}

export interface ByoQrSession {
  sessionId: string;
  driveType: ByoDriveType;
  qrImageDataUrl: string;
  qrRawUrl?: string;
  pollMode?: 'v1' | 'legacy';
  status: 'waiting' | 'scanned' | 'confirmed' | 'expired' | 'failed';
  message: string;
  expiresInSec?: number;
}
