import QRCode from 'qrcode';
import { getDeviceIdentity, platformRequest } from '@/services/platform';
import { normalizeBaseUrl } from '@/services/emby';
import type {
  ByoBinding,
  ByoDriveCatalogItem,
  ByoDriveType,
  ByoQrSession,
} from '@/types/media';

export interface ByoPortalConfig {
  portalUrl: string;
  accessCode?: string;
  embyUserId?: string;
  embyUsername?: string;
}

export interface ByoStatusResult {
  connected: boolean;
  portalPageUrl: string;
  serviceTitle: string;
  drives: ByoDriveCatalogItem[];
  supportedDrives: ByoDriveType[];
  bindings: ByoBinding[];
  message: string;
}

export interface ByoCredentialBindPayload {
  driveType: ByoDriveType;
  accountName?: string;
  credential: string;
  secondaryValue?: string;
  secondaryFieldKey?: 'secret' | 'password';
}

export const BUILTIN_BYO_DRIVES: ByoDriveCatalogItem[] = [
  {
    type: '115',
    name: '115 网盘',
    shortTag: '扫码 / 凭证',
    subtitle: '打开手机 115 扫一扫一键挂盘，也支持填写账号登录凭证绑定',
    supportsQr: true,
    supportsCredential: true,
    credentialModeLabel: '凭据绑定',
    credentialInputLabel: '115 账号登录凭证',
    credentialPlaceholder: '粘贴完整的 115 网页登录凭证',
    credentialHelperTip:
      '推荐优先使用一键扫码；手动粘贴的登录凭证会加密发送至您的挂盘门户保存，仅用于播放时获取直链。',
    enabled: true,
  },
  {
    type: 'quark',
    name: '夸克网盘',
    shortTag: '扫码 / 凭证',
    subtitle: '打开手机夸克扫一扫完成挂盘，也支持粘贴登录凭证快速接入',
    supportsQr: true,
    supportsCredential: true,
    credentialModeLabel: '凭据绑定',
    credentialInputLabel: '夸克网盘登录凭证',
    credentialPlaceholder: '粘贴夸克网盘网页登录凭证',
    credentialHelperTip:
      '推荐优先使用手机夸克扫码；若扫码不便，可在网页登录夸克网盘后复制登录凭证粘贴到此处。',
    enabled: true,
  },
  {
    type: '123pan',
    name: '123 云盘',
    shortTag: '扫码 / 开放授权',
    subtitle: '支持手机扫码快捷授权，也支持填写 123 云盘开放平台授权密钥',
    supportsQr: true,
    supportsCredential: true,
    credentialModeLabel: '开放平台授权',
    credentialInputLabel: '开放平台应用编号或账号',
    credentialPlaceholder: '填写 123 云盘应用编号或登录手机号',
    secondaryFieldLabel: '应用密钥或登录密码',
    secondaryFieldPlaceholder: '填写对应的应用密钥或登录密码',
    secondaryFieldKey: 'secret',
    credentialHelperTip:
      '已开通 123 云盘开放平台时，填写应用编号与密钥最稳定；也可直接填写账号和密码验证绑定。',
    enabled: true,
  },
  {
    type: 'alipan',
    name: '阿里云盘',
    shortTag: '扫码 / 刷新令牌',
    subtitle: '打开手机阿里云盘扫一扫绑定，也支持粘贴刷新令牌直接接入',
    supportsQr: true,
    supportsCredential: true,
    credentialModeLabel: '刷新令牌绑定',
    credentialInputLabel: '阿里云盘刷新令牌',
    credentialPlaceholder: '粘贴您的阿里云盘刷新令牌',
    credentialHelperTip:
      '可扫码一键授权，或粘贴个人刷新令牌手动绑定，系统会自动续期保持连接稳定。',
    enabled: true,
  },
  {
    type: 'baidu',
    name: '百度网盘',
    shortTag: '扫码 / 凭据',
    subtitle: '打开手机百度网盘扫一扫挂盘，也支持填写账号登录凭据接入',
    supportsQr: true,
    supportsCredential: true,
    credentialModeLabel: '凭据绑定',
    credentialInputLabel: '百度网盘登录凭据',
    credentialPlaceholder: '粘贴百度网盘账号登录凭据',
    credentialHelperTip:
      '推荐优先扫码绑定；如使用网页端登录凭据，提交后将加密保存在您的自建挂盘服务中。',
    enabled: true,
  },
  {
    type: 'cloud189',
    name: '天翼云盘',
    shortTag: '扫码 / 账号凭据',
    subtitle: '打开手机天翼云盘扫一扫，或填写天翼账号与密码完成挂盘',
    supportsQr: true,
    supportsCredential: true,
    credentialModeLabel: '账号凭据绑定',
    credentialInputLabel: '天翼云盘账号（手机号）或凭据',
    credentialPlaceholder: '输入天翼云盘手机号，或粘贴登录凭据',
    secondaryFieldLabel: '登录密码（填写凭据时可留空）',
    secondaryFieldPlaceholder: '输入对应的天翼云盘登录密码',
    secondaryFieldKey: 'password',
    credentialHelperTip:
      '支持手机天翼云盘扫码绑定，也可直接输入天翼账号与密码完成安全验证。',
    enabled: true,
  },
  {
    type: 'uc',
    name: 'UC 网盘',
    shortTag: '扫码 / 凭证',
    subtitle: '打开手机 UC 浏览器扫一扫绑定，也支持填写登录凭证手动接入',
    supportsQr: true,
    supportsCredential: true,
    credentialModeLabel: '凭据绑定',
    credentialInputLabel: 'UC 网盘登录凭证',
    credentialPlaceholder: '粘贴 UC 网盘网页登录凭证',
    credentialHelperTip:
      '推荐优先使用手机 UC 扫一扫绑定；如需手动绑定，粘贴网页端登录凭证即可。',
    enabled: true,
  },
  {
    type: 'xunlei',
    name: '迅雷云盘',
    shortTag: '扫码 / 授权码',
    subtitle: '打开手机迅雷扫一扫快速挂盘，也支持填写授权码或刷新令牌',
    supportsQr: true,
    supportsCredential: true,
    credentialModeLabel: '授权码绑定',
    credentialInputLabel: '迅雷云盘授权码或令牌',
    credentialPlaceholder: '粘贴迅雷云盘授权码或刷新令牌',
    credentialHelperTip:
      '支持手机迅雷扫码完成绑定，也可粘贴授权码或刷新令牌快速接入。',
    enabled: true,
  },
  {
    type: 'cloud139',
    name: '移动云盘',
    shortTag: '令牌 / 凭据',
    subtitle: '填写移动云盘授权令牌或登录凭据，绑定后即可启用个人挂盘通道',
    supportsQr: false,
    supportsCredential: true,
    credentialModeLabel: '令牌 / 凭据绑定',
    credentialInputLabel: '移动云盘授权令牌或凭据',
    credentialPlaceholder: '粘贴移动云盘授权令牌或完整登录凭据',
    credentialHelperTip:
      '移动云盘采用令牌或凭据方式绑定，请粘贴个人授权内容，提交后仅加密保存在您的挂盘服务中。',
    enabled: true,
  },
  {
    type: 'guangya',
    name: '光鸭云盘',
    shortTag: '账号 / 令牌',
    subtitle: '填写光鸭云盘账号或授权令牌，看片时自动优先走您的个人网盘通道',
    supportsQr: false,
    supportsCredential: true,
    credentialModeLabel: '账号 / 令牌绑定',
    credentialInputLabel: '光鸭云盘账号或授权令牌',
    credentialPlaceholder: '输入光鸭云盘登录账号，或粘贴授权令牌',
    secondaryFieldLabel: '登录密码（填写令牌时可留空）',
    secondaryFieldPlaceholder: '使用账号绑定时请输入对应登录密码',
    secondaryFieldKey: 'password',
    credentialHelperTip:
      '支持直接粘贴光鸭云盘授权令牌，或填写登录账号与密码由挂盘服务验证并加密保存。',
    enabled: true,
  },
];

const DRIVE_ALIAS_MAP: Record<string, ByoDriveType> = {
  '115': '115',
  p115: '115',
  quark: 'quark',
  quarkpan: 'quark',
  '123pan': '123pan',
  '123': '123pan',
  pan123: '123pan',
  alipan: 'alipan',
  aliyun: 'alipan',
  aliyundrive: 'alipan',
  baidu: 'baidu',
  baidupan: 'baidu',
  cloud189: 'cloud189',
  '189': 'cloud189',
  tianyi: 'cloud189',
  uc: 'uc',
  ucpan: 'uc',
  xunlei: 'xunlei',
  thunder: 'xunlei',
  cloud139: 'cloud139',
  '139': 'cloud139',
  caiyun: 'cloud139',
  guangya: 'guangya',
  lightduck: 'guangya',
};

export function normalizeDriveType(raw: string): ByoDriveType | null {
  const clean = String(raw || '').trim().toLowerCase();
  return DRIVE_ALIAS_MAP[clean] || null;
}

export function getBuiltinDriveCatalog(): ByoDriveCatalogItem[] {
  return BUILTIN_BYO_DRIVES.map((item) => ({ ...item }));
}

export function labelForDrive(driveType: string): string {
  const normalized = normalizeDriveType(driveType);
  if (normalized) {
    const found = BUILTIN_BYO_DRIVES.find((d) => d.type === normalized);
    if (found) return found.name;
  }
  return driveType;
}

async function buildByoHeaders(cfg: ByoPortalConfig): Promise<Record<string, string>> {
  const id = await getDeviceIdentity();
  const headers: Record<string, string> = {
    Accept: 'application/json',
    'X-CAS-Client-Device': `${id.deviceId};fp=${id.fingerprint};platform=${id.platform}`,
  };
  if (cfg.accessCode?.trim()) {
    headers['X-BYO-Access-Code'] = cfg.accessCode.trim();
    headers['Authorization'] = `Bearer ${cfg.accessCode.trim()}`;
  }
  if (cfg.embyUserId) {
    headers['X-Emby-User-Id'] = cfg.embyUserId;
  }
  return headers;
}

function normalizeBindings(rawList: unknown): ByoBinding[] {
  if (!Array.isArray(rawList)) return [];
  const result: ByoBinding[] = [];
  rawList.forEach((entry, idx) => {
    if (!entry || typeof entry !== 'object') return;
    const obj = entry as Record<string, unknown>;
    const rawDrive = String(obj.drive_type || obj.driveType || obj.provider || obj.drive || '115');
    const normalized = normalizeDriveType(rawDrive) || rawDrive.toLowerCase();
    result.push({
      id: String(obj.id || obj.binding_id || obj.account_id || `${normalized}-${idx}`),
      driveType: normalized,
      driveLabel: labelForDrive(normalized),
      accountName: String(
        obj.account_name || obj.accountName || obj.nickname || obj.display_name || obj.label || '已绑定网盘'
      ),
      status: String(obj.status || 'active'),
      updatedAt: String(obj.updated_at || obj.updatedAt || obj.bound_at || ''),
    });
  });
  return result;
}

function mergeRemoteDrivesCatalog(rawPayload: unknown): ByoDriveCatalogItem[] {
  const baseCatalog = getBuiltinDriveCatalog();
  const list = Array.isArray(rawPayload)
    ? rawPayload
    : rawPayload && typeof rawPayload === 'object'
      ? ((rawPayload as Record<string, unknown>).drives ||
          (rawPayload as Record<string, unknown>).items ||
          (rawPayload as Record<string, unknown>).data)
      : null;

  if (!Array.isArray(list) || list.length === 0) {
    return baseCatalog;
  }

  const remoteByType = new Map<ByoDriveType, Record<string, unknown>>();
  for (const item of list) {
    if (typeof item === 'string') {
      const dt = normalizeDriveType(item);
      if (dt) remoteByType.set(dt, { type: dt, enabled: true });
      continue;
    }
    if (item && typeof item === 'object') {
      const rec = item as Record<string, unknown>;
      const rawKey = String(rec.drive_type || rec.driveType || rec.type || rec.id || rec.provider || '');
      const dt = normalizeDriveType(rawKey);
      if (dt) remoteByType.set(dt, rec);
    }
  }

  if (remoteByType.size === 0) {
    return baseCatalog;
  }

  return baseCatalog.map((entry) => {
    const remote = remoteByType.get(entry.type);
    if (!remote) {
      return { ...entry, enabled: true };
    }
    const remoteQr =
      typeof remote.supports_qr === 'boolean'
        ? remote.supports_qr
        : typeof remote.supportsQr === 'boolean'
          ? remote.supportsQr
          : Array.isArray(remote.auth_methods)
            ? remote.auth_methods.map((m) => String(m).toLowerCase()).includes('qr')
            : entry.supportsQr;
    const remoteCred =
      typeof remote.supports_credential === 'boolean'
        ? remote.supports_credential
        : typeof remote.supportsCredential === 'boolean'
          ? remote.supportsCredential
          : true;
    const remoteEnabled =
      typeof remote.enabled === 'boolean'
        ? remote.enabled
        : typeof remote.available === 'boolean'
          ? remote.available
          : true;

    return {
      ...entry,
      name: typeof remote.label === 'string' && remote.label.trim() ? remote.label.trim() : entry.name,
      subtitle:
        typeof remote.description === 'string' && remote.description.trim()
          ? remote.description.trim()
          : entry.subtitle,
      supportsQr: remoteQr,
      supportsCredential: remoteCred,
      enabled: remoteEnabled,
    };
  });
}

export async function fetchByoDrives(cfg: ByoPortalConfig): Promise<{
  ok: boolean;
  drives: ByoDriveCatalogItem[];
}> {
  const base = normalizeBaseUrl(cfg.portalUrl);
  if (!base) {
    return { ok: false, drives: getBuiltinDriveCatalog() };
  }
  const headers = await buildByoHeaders(cfg);
  const res = await platformRequest<unknown>({
    url: `${base}/api/v1/drives`,
    method: 'GET',
    headers,
    timeoutMs: 6000,
    responseType: 'json',
  });
  if (res.ok && res.data) {
    return { ok: true, drives: mergeRemoteDrivesCatalog(res.data) };
  }
  return { ok: false, drives: getBuiltinDriveCatalog() };
}

export async function probeByoPortal(cfg: ByoPortalConfig): Promise<ByoStatusResult> {
  const defaultDrives = getBuiltinDriveCatalog();
  const base = normalizeBaseUrl(cfg.portalUrl);
  if (!base) {
    return {
      connected: false,
      portalPageUrl: '',
      serviceTitle: '尚未配置网盘挂盘服务',
      drives: defaultDrives,
      supportedDrives: defaultDrives.map((d) => d.type),
      bindings: [],
      message: '请先填写自备网盘挂盘门户地址，即可在本页面绑定全部 10 大主流网盘。',
    };
  }

  const portalPageUrl = `${base}/portal`;
  const headers = await buildByoHeaders(cfg);
  const qs = cfg.embyUserId ? `?emby_user_id=${encodeURIComponent(cfg.embyUserId)}` : '';

  // 1. Dynamically fetch GET /api/v1/drives in parallel with v1/legacy status
  const [drivesRes, v1BindingsRes, legacyStatusRes] = await Promise.all([
    fetchByoDrives(cfg),
    platformRequest<Record<string, unknown> | unknown[]>({
      url: `${base}/api/v1/bindings${qs}`,
      method: 'GET',
      headers,
      timeoutMs: 6000,
      responseType: 'json',
    }),
    platformRequest<Record<string, unknown>>({
      url: `${base}/api/byo/status${qs}`,
      method: 'GET',
      headers,
      timeoutMs: 7000,
      responseType: 'json',
    }),
  ]);

  const drives = drivesRes.drives;

  if (drivesRes.ok || (v1BindingsRes.ok && v1BindingsRes.data)) {
    const rawBindings = Array.isArray(v1BindingsRes.data)
      ? v1BindingsRes.data
      : v1BindingsRes.data && typeof v1BindingsRes.data === 'object'
        ? (v1BindingsRes.data as Record<string, unknown>).bindings ||
          (v1BindingsRes.data as Record<string, unknown>).items ||
          (v1BindingsRes.data as Record<string, unknown>).accounts
        : legacyStatusRes.ok && legacyStatusRes.data && typeof legacyStatusRes.data === 'object'
          ? legacyStatusRes.data.bindings || legacyStatusRes.data.accounts
          : [];
    return {
      connected: true,
      portalPageUrl,
      serviceTitle: '自备网盘挂载门户',
      drives,
      supportedDrives: drives.map((d) => d.type),
      bindings: normalizeBindings(rawBindings),
      message: '已连通自备网盘门户，可直接选择任意网盘发起扫码或凭据绑定。',
    };
  }

  if (legacyStatusRes.ok && legacyStatusRes.data && typeof legacyStatusRes.data === 'object') {
    const d = legacyStatusRes.data;
    const bindings = normalizeBindings(d.bindings || d.accounts || d.drives);
    return {
      connected: true,
      portalPageUrl,
      serviceTitle: String(d.title || d.service_name || '自备网盘扫码门户'),
      drives,
      supportedDrives: drives.map((item) => item.type),
      bindings,
      message: '已连通网盘门户，可直接选择网盘发起扫码或凭据绑定。',
    };
  }

  // Fallback check: /api/byo/bindings
  const bindRes = await platformRequest<Record<string, unknown> | unknown[]>({
    url: `${base}/api/byo/bindings${qs}`,
    method: 'GET',
    headers,
    timeoutMs: 6000,
    responseType: 'json',
  });
  if (bindRes.ok && bindRes.data) {
    const rawList = Array.isArray(bindRes.data)
      ? bindRes.data
      : (bindRes.data as Record<string, unknown>).bindings || (bindRes.data as Record<string, unknown>).items;
    return {
      connected: true,
      portalPageUrl,
      serviceTitle: '自备网盘挂载门户',
      drives,
      supportedDrives: drives.map((d) => d.type),
      bindings: normalizeBindings(rawList),
      message: '已连通网盘挂载门户。',
    };
  }

  // Fallback check: /portal reachable as webpage
  const portalRes = await platformRequest<string>({
    url: portalPageUrl,
    method: 'GET',
    headers: { Accept: 'text/html' },
    timeoutMs: 6000,
    responseType: 'text',
  });
  if (portalRes.ok) {
    return {
      connected: true,
      portalPageUrl,
      serviceTitle: '网盘挂盘门户（网页兼容模式）',
      drives,
      supportedDrives: drives.map((d) => d.type),
      bindings: [],
      message: '门户网页已连通，可直接尝试扫码、凭据绑定，或点击右上角打开网页版门户。',
    };
  }

  return {
    connected: false,
    portalPageUrl,
    serviceTitle: '未连接到挂盘服务',
    drives,
    supportedDrives: drives.map((d) => d.type),
    bindings: [],
    message: legacyStatusRes.error || '暂时连不上该门户地址，请核对地址和端口后再试。',
  };
}

async function resolveQrImage(data: Record<string, unknown>): Promise<{ qrImageDataUrl: string; qrRawUrl?: string }> {
  const directImg = String(data.qr_data_url || data.qr_image || data.qrcode_image || data.image || '').trim();
  if (directImg) {
    if (directImg.startsWith('data:image/')) {
      return { qrImageDataUrl: directImg, qrRawUrl: String(data.qr_url || data.url || '') };
    }
    if (directImg.startsWith('http://') || directImg.startsWith('https://')) {
      return { qrImageDataUrl: directImg, qrRawUrl: directImg };
    }
    return { qrImageDataUrl: `data:image/png;base64,${directImg}`, qrRawUrl: String(data.qr_url || '') };
  }

  const qrRawUrl = String(data.qr_url || data.qrcode_url || data.scan_url || data.url || '').trim();
  if (qrRawUrl) {
    const dataUrl = await QRCode.toDataURL(qrRawUrl, {
      width: 260,
      margin: 2,
      color: {
        dark: '#0B0C10',
        light: '#FFFFFF',
      },
    });
    return { qrImageDataUrl: dataUrl, qrRawUrl };
  }

  return { qrImageDataUrl: '' };
}

export async function startByoQrScan(
  cfg: ByoPortalConfig,
  driveType: ByoDriveType
): Promise<{ ok: boolean; session?: ByoQrSession; error?: string }> {
  const base = normalizeBaseUrl(cfg.portalUrl);
  if (!base) {
    return { ok: false, error: '请先填写网盘扫码门户地址' };
  }
  const headers = await buildByoHeaders(cfg);
  const id = await getDeviceIdentity();

  const body = {
    drive_type: driveType,
    provider: driveType,
    drive: driveType,
    emby_user_id: cfg.embyUserId || '',
    emby_username: cfg.embyUsername || '',
    device_id: id.deviceId,
  };

  const endpoints: Array<{ path: string; pollMode: 'v1' | 'legacy' }> = [
    { path: '/api/v1/qrcode/create', pollMode: 'v1' },
    { path: '/api/byo/qrcode/create', pollMode: 'legacy' },
    { path: '/api/byo/qr/start', pollMode: 'legacy' },
    { path: `/api/byo/${driveType}/qrcode`, pollMode: 'legacy' },
  ];
  let lastError = '暂时无法获取二维码，请检查门户是否已启用该网盘扫码功能，或改用凭据绑定';

  for (const ep of endpoints) {
    const res = await platformRequest<Record<string, unknown>>({
      url: `${base}${ep.path}`,
      method: 'POST',
      headers: {
        ...headers,
        'Content-Type': 'application/json; charset=utf-8',
      },
      body,
      timeoutMs: 12000,
      responseType: 'json',
    });

    if (res.ok && res.data && typeof res.data === 'object') {
      const payload = (res.data.data && typeof res.data.data === 'object'
        ? res.data.data
        : res.data) as Record<string, unknown>;
      const sessionId = String(
        payload.session_id || payload.sessionId || payload.qr_session_id || payload.uid || payload.token || ''
      );
      const { qrImageDataUrl, qrRawUrl } = await resolveQrImage(payload);
      if (sessionId && qrImageDataUrl) {
        return {
          ok: true,
          session: {
            sessionId,
            driveType,
            qrImageDataUrl,
            qrRawUrl,
            pollMode: ep.pollMode,
            status: 'waiting',
            message: `请打开手机 ${labelForDrive(driveType)} 扫一扫`,
            expiresInSec: Number(payload.expires_in || payload.expires_in_sec || payload.expiresIn || 180),
          },
        };
      }
    } else if (res.status === 401 || res.status === 403) {
      return { ok: false, error: '门户访问口令不正确，请核对后再试' };
    } else if (res.error && res.status !== 404 && res.status !== 405) {
      lastError = res.error;
    }
  }

  return { ok: false, error: lastError };
}

export async function pollByoQrStatus(
  cfg: ByoPortalConfig,
  session: ByoQrSession
): Promise<ByoQrSession> {
  const base = normalizeBaseUrl(cfg.portalUrl);
  const headers = await buildByoHeaders(cfg);
  const query = `session_id=${encodeURIComponent(session.sessionId)}&drive_type=${encodeURIComponent(session.driveType)}`;
  const primaryPath =
    session.pollMode === 'v1' ? `/api/v1/qrcode/status?${query}` : `/api/byo/qrcode/status?${query}`;
  const fallbackPath =
    session.pollMode === 'v1' ? `/api/byo/qrcode/status?${query}` : `/api/v1/qrcode/status?${query}`;

  let res = await platformRequest<Record<string, unknown>>({
    url: `${base}${primaryPath}`,
    method: 'GET',
    headers,
    timeoutMs: 8000,
    responseType: 'json',
  });

  if (!res.ok && res.status === 404) {
    res = await platformRequest<Record<string, unknown>>({
      url: `${base}${fallbackPath}`,
      method: 'GET',
      headers,
      timeoutMs: 8000,
      responseType: 'json',
    });
  }

  if (!res.ok || !res.data || typeof res.data !== 'object') {
    return session;
  }

  const payload = (res.data.data && typeof res.data.data === 'object'
    ? res.data.data
    : res.data) as Record<string, unknown>;
  const rawState = String(payload.status || payload.state || 'waiting').toLowerCase();

  if (['confirmed', 'success', 'bound', 'done', 'completed'].includes(rawState)) {
    return {
      ...session,
      status: 'confirmed',
      message: '绑定成功，之后播放片源时将自动使用您绑定的个人网盘',
    };
  }
  if (['scanned', 'confirming'].includes(rawState)) {
    return {
      ...session,
      status: 'scanned',
      message: '已扫码，请在手机网盘上点击“确认登录”',
    };
  }
  if (['expired', 'timeout', 'canceled', 'cancelled'].includes(rawState)) {
    return {
      ...session,
      status: 'expired',
      message: '二维码已过期，请点击重新生成',
    };
  }
  if (['failed', 'error'].includes(rawState)) {
    return {
      ...session,
      status: 'failed',
      message: String(payload.tip_zh || payload.message || '扫码验证未通过，请重试'),
    };
  }

  return {
    ...session,
    status: 'waiting',
    message: String(payload.tip_zh || payload.message || `请打开手机 ${labelForDrive(session.driveType)} 扫一扫`),
  };
}

export async function bindByoCredential(
  cfg: ByoPortalConfig,
  payload: ByoCredentialBindPayload
): Promise<{ ok: boolean; message?: string; error?: string }> {
  const base = normalizeBaseUrl(cfg.portalUrl);
  if (!base) {
    return { ok: false, error: '请先填写并保存网盘挂盘门户地址' };
  }
  const cleanCred = payload.credential.trim();
  if (!cleanCred) {
    return { ok: false, error: '请先填写有效的网盘登录凭据或授权令牌' };
  }

  const headers = await buildByoHeaders(cfg);
  const id = await getDeviceIdentity();
  const secondary = payload.secondaryValue?.trim() || '';

  const body: Record<string, unknown> = {
    drive_type: payload.driveType,
    provider: payload.driveType,
    account_name: payload.accountName?.trim() || '',
    credential: cleanCred,
    emby_user_id: cfg.embyUserId || '',
    emby_username: cfg.embyUsername || '',
    device_id: id.deviceId,
  };
  if (secondary) {
    if (payload.secondaryFieldKey === 'password') {
      body.password = secondary;
    } else {
      body.secret = secondary;
    }
  }

  const endpoints = ['/api/v1/bindings/credential', '/api/byo/bindings/credential'];
  let lastError = '提交凭据绑定失败，请核对填写内容或检查门户是否已更新至最新版本';

  for (const ep of endpoints) {
    const res = await platformRequest<Record<string, unknown>>({
      url: `${base}${ep}`,
      method: 'POST',
      headers: {
        ...headers,
        'Content-Type': 'application/json; charset=utf-8',
      },
      body,
      timeoutMs: 15000,
      responseType: 'json',
    });

    if (res.ok) {
      const msg =
        res.data && typeof res.data === 'object' && typeof res.data.message === 'string' && res.data.message.trim()
          ? res.data.message.trim()
          : `${labelForDrive(payload.driveType)} 绑定成功`;
      return { ok: true, message: msg };
    }
    if (res.status === 401 || res.status === 403) {
      return { ok: false, error: '门户访问口令或网盘凭据验证未通过，请核对后再试' };
    }
    if (res.status !== 404 && res.status !== 405) {
      const serverMsg =
        res.data && typeof res.data === 'object'
          ? String(res.data.message || res.data.detail || '')
          : '';
      lastError = serverMsg || res.error || lastError;
      break;
    }
  }

  return { ok: false, error: lastError };
}

export async function unbindByoDrive(
  cfg: ByoPortalConfig,
  bindingId: string
): Promise<{ ok: boolean; error?: string }> {
  const base = normalizeBaseUrl(cfg.portalUrl);
  const headers = await buildByoHeaders(cfg);
  const endpoints = [
    `/api/v1/bindings/${encodeURIComponent(bindingId)}`,
    `/api/byo/bindings/${encodeURIComponent(bindingId)}`,
  ];
  let lastError = '解除绑定失败，请稍后再试';

  for (const ep of endpoints) {
    const res = await platformRequest({
      url: `${base}${ep}`,
      method: 'DELETE',
      headers,
      timeoutMs: 10000,
      responseType: 'json',
    });
    if (res.ok) return { ok: true };
    if (res.status !== 404 && res.status !== 405) {
      lastError = res.error || lastError;
      break;
    }
  }

  return { ok: false, error: lastError };
}
