'use strict';

const { app, BrowserWindow, ipcMain, session, shell, dialog, Menu, nativeTheme, screen } = require('electron');
const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');
const http = require('node:http');
const https = require('node:https');
const crypto = require('node:crypto');
const { spawn, execFileSync } = require('node:child_process');
const mpvEngine = require('./mpvEngine.cjs');

const APP_VERSION = '0.4.0';
const IS_SMOKE_TEST = process.argv.includes('--smoke-test');

/** @type {BrowserWindow | null} */
let mainWindow = null;

/** @type {BrowserWindow | null} */
let mpvHostWin = null;

/** @type {'dark' | 'light' | 'system'} */
let currentThemeSource = 'dark';

/** @type {'dark' | 'light'} */
let currentChromeTheme = 'dark';

const THEME_COLORS = {
  dark: {
    background: '#080A0F',
    overlayColor: '#080A0F',
    symbolColor: '#9CA3AF',
  },
  light: {
    background: '#F4F2EC',
    overlayColor: '#F7F5F0',
    symbolColor: '#4B5563',
  },
};

function getThemeFilePath() {
  return path.join(app.getPath('userData'), 'cas-theme.json');
}

function loadSavedThemePref() {
  try {
    const filePath = getThemeFilePath();
    if (fs.existsSync(filePath)) {
      const parsed = JSON.parse(fs.readFileSync(filePath, 'utf8'));
      const source =
        parsed && (parsed.source === 'dark' || parsed.source === 'light' || parsed.source === 'system')
          ? parsed.source
          : 'dark';
      const resolved = parsed && parsed.resolved === 'light' ? 'light' : 'dark';
      return { source, resolved };
    }
  } catch {
    // ignore corrupted theme preference file
  }
  return { source: 'dark', resolved: 'dark' };
}

function saveThemePref(source, resolved) {
  try {
    const filePath = getThemeFilePath();
    fs.mkdirSync(path.dirname(filePath), { recursive: true });
    fs.writeFileSync(
      filePath,
      JSON.stringify({ source, resolved, updatedAt: new Date().toISOString() }, null, 2),
      'utf8'
    );
  } catch {
    // non-fatal in portable / read-only locations
  }
}

function applyWindowChrome(resolved) {
  const effective = resolved === 'light' ? 'light' : 'dark';
  currentChromeTheme = effective;
  const palette = THEME_COLORS[effective];
  if (mainWindow && !mainWindow.isDestroyed()) {
    try {
      mainWindow.setBackgroundColor(palette.background);
    } catch {
      // ignore
    }
    if (process.platform === 'win32' && typeof mainWindow.setTitleBarOverlay === 'function') {
      try {
        mainWindow.setTitleBarOverlay({
          color: palette.overlayColor,
          symbolColor: palette.symbolColor,
          height: 38,
        });
      } catch {
        // ignore if overlay is unavailable
      }
    }
  }
}

function setWindowTheme(theme, sourceMode, temporary = false) {
  const normalizedSource =
    sourceMode === 'system' || sourceMode === 'light' || sourceMode === 'dark'
      ? sourceMode
      : theme === 'light'
        ? 'light'
        : 'dark';

  if (!temporary) {
    currentThemeSource = normalizedSource;
    nativeTheme.themeSource = normalizedSource;
  }

  const resolved =
    !temporary && normalizedSource === 'system'
      ? nativeTheme.shouldUseDarkColors
        ? 'dark'
        : 'light'
      : theme === 'light'
        ? 'light'
        : 'dark';

  applyWindowChrome(resolved);

  if (!temporary && !IS_SMOKE_TEST) {
    saveThemePref(normalizedSource, resolved);
  }

  return {
    ok: true,
    theme: resolved,
    source: currentThemeSource,
    systemDark: Boolean(nativeTheme.shouldUseDarkColors),
  };
}

/** @type {{ x: number, y: number, width: number, height: number, visible: boolean }} */
let lastMpvBounds = { x: 0, y: 0, width: 0, height: 0, visible: false };

function getWindowWid(win) {
  if (!win || win.isDestroyed()) return '';
  try {
    const buf = win.getNativeWindowHandle();
    if (!buf || buf.length < 4) return '';
    if (process.arch === 'x64' || buf.length >= 8) {
      return buf.readBigInt64LE(0).toString();
    }
    return String(buf.readInt32LE(0));
  } catch {
    return '';
  }
}

function ensureMpvHostWindow() {
  if (mpvHostWin && !mpvHostWin.isDestroyed()) return mpvHostWin;
  if (!mainWindow || mainWindow.isDestroyed()) return null;

  mpvHostWin = new BrowserWindow({
    parent: mainWindow,
    frame: false,
    transparent: true,
    backgroundColor: '#00000000',
    resizable: false,
    movable: false,
    minimizable: false,
    maximizable: false,
    skipTaskbar: true,
    focusable: false,
    hasShadow: false,
    show: false,
    useContentSize: true,
    width: 640,
    height: 360,
    webPreferences: {
      nodeIntegration: false,
      contextIsolation: true,
      sandbox: true,
    },
  });

  // CRITICAL: Do NOT load an opaque #000 HTML body here!
  // On Windows DWM/DirectComposition, an opaque Chromium BrowserWindow paints a solid black
  // compositor layer directly on top of mpv's D3D11 --wid swapchain, hiding the video frames.
  // Keeping mpvHostWin transparent without an opaque HTML background exposes mpv's live frames 100%.

  mpvHostWin.on('closed', () => {
    mpvHostWin = null;
  });

  return mpvHostWin;
}

function applyMpvHostBounds() {
  if (!mpvHostWin || mpvHostWin.isDestroyed()) return;
  if (
    !mainWindow ||
    mainWindow.isDestroyed() ||
    mainWindow.isMinimized() ||
    !mainWindow.isVisible() ||
    !lastMpvBounds.visible ||
    lastMpvBounds.width <= 10 ||
    lastMpvBounds.height <= 10
  ) {
    if (mpvHostWin.isVisible()) {
      mpvHostWin.hide();
    }
    return;
  }

  const content = mainWindow.getContentBounds();
  const relX = Math.max(0, Math.round(lastMpvBounds.x));
  const relY = Math.max(0, Math.round(lastMpvBounds.y));
  const maxW = Math.max(1, content.width - relX);
  const maxH = Math.max(1, content.height - relY);
  const width = Math.min(maxW, Math.max(1, Math.round(lastMpvBounds.width)));
  const height = Math.min(maxH, Math.max(1, Math.round(lastMpvBounds.height)));

  if (width <= 10 || height <= 10) {
    if (mpvHostWin.isVisible()) {
      mpvHostWin.hide();
    }
    return;
  }

  mpvHostWin.setBounds({
    x: Math.round(content.x + relX),
    y: Math.round(content.y + relY),
    width,
    height,
  });

  if (!mpvHostWin.isVisible()) {
    mpvHostWin.showInactive();
  }
}

function hideMpvHostWindow() {
  lastMpvBounds = { ...lastMpvBounds, visible: false };
  if (mpvHostWin && !mpvHostWin.isDestroyed() && mpvHostWin.isVisible()) {
    mpvHostWin.hide();
  }
}

function destroyMpvHostWindow() {
  lastMpvBounds = { x: 0, y: 0, width: 0, height: 0, visible: false };
  if (mpvHostWin && !mpvHostWin.isDestroyed()) {
    try {
      mpvHostWin.destroy();
    } catch {
      // ignore
    }
  }
  mpvHostWin = null;
}

/** @type {{ deviceId: string, deviceName: string, publicKey: string, fingerprint: string, algorithm: string, platform: string } | null} */
let cachedIdentity = null;

function isSafeHttpUrl(raw) {
  if (typeof raw !== 'string') return false;
  try {
    const u = new URL(raw);
    return u.protocol === 'http:' || u.protocol === 'https:';
  } catch {
    return false;
  }
}

function getIdentityFilePath() {
  return path.join(app.getPath('userData'), 'cas-device-identity.json');
}

function loadOrCreateDeviceIdentity() {
  if (cachedIdentity) return cachedIdentity;
  const filePath = getIdentityFilePath();
  try {
    if (fs.existsSync(filePath)) {
      const parsed = JSON.parse(fs.readFileSync(filePath, 'utf8'));
      if (parsed && parsed.deviceId && parsed.publicKey && parsed.fingerprint) {
        cachedIdentity = {
          deviceId: String(parsed.deviceId),
          deviceName: String(parsed.deviceName || os.hostname() || 'Windows 电脑'),
          publicKey: String(parsed.publicKey),
          fingerprint: String(parsed.fingerprint),
          algorithm: String(parsed.algorithm || 'ed25519'),
          platform: 'windows',
        };
        return cachedIdentity;
      }
    }
  } catch {
    // Recreate identity below if corrupted
  }

  const deviceId = crypto.randomUUID();
  const deviceName = os.hostname() || 'Windows 电脑';
  let algorithm = 'ed25519';
  let pubDer;
  let privDer;

  try {
    const pair = crypto.generateKeyPairSync('ed25519', {
      publicKeyEncoding: { type: 'spki', format: 'der' },
      privateKeyEncoding: { type: 'pkcs8', format: 'der' },
    });
    pubDer = pair.publicKey;
    privDer = pair.privateKey;
  } catch {
    algorithm = 'ec-p256';
    const pair = crypto.generateKeyPairSync('ec', {
      namedCurve: 'prime256v1',
      publicKeyEncoding: { type: 'spki', format: 'der' },
      privateKeyEncoding: { type: 'pkcs8', format: 'der' },
    });
    pubDer = pair.publicKey;
    privDer = pair.privateKey;
  }

  const publicKey = Buffer.from(pubDer).toString('base64');
  const privateKey = Buffer.from(privDer).toString('base64');
  const fingerprint = crypto.createHash('sha256').update(pubDer).digest('hex').slice(0, 16);

  const record = {
    deviceId,
    deviceName,
    algorithm,
    publicKey,
    privateKey,
    fingerprint,
    createdAt: new Date().toISOString(),
  };

  try {
    fs.mkdirSync(path.dirname(filePath), { recursive: true });
    fs.writeFileSync(filePath, JSON.stringify(record, null, 2), { encoding: 'utf8', mode: 0o600 });
  } catch {
    // Non-fatal in read-only portable locations
  }

  cachedIdentity = {
    deviceId,
    deviceName,
    publicKey,
    fingerprint,
    algorithm,
    platform: 'windows',
  };
  return cachedIdentity;
}

/**
 * Native Node HTTP/HTTPS proxy bypassing browser CORS.
 */
function performNativeRequest(opts, redirectCount = 0) {
  return new Promise((resolve) => {
    const startedAt = Date.now();
    const rawUrl = opts && typeof opts.url === 'string' ? opts.url.trim() : '';
    if (!isSafeHttpUrl(rawUrl)) {
      resolve({
        ok: false,
        status: 0,
        statusText: 'INVALID_URL',
        headers: {},
        data: null,
        finalUrl: rawUrl,
        elapsedMs: 0,
        error: '服务地址格式不正确，请使用 http:// 或 https:// 开头',
      });
      return;
    }

    const parsedUrl = new URL(rawUrl);
    const transport = parsedUrl.protocol === 'https:' ? https : http;
    const method = String((opts && opts.method) || 'GET').toUpperCase();
    const timeoutMs = Math.min(Math.max(Number((opts && opts.timeoutMs) || 15000), 1500), 60000);
    const responseType = (opts && opts.responseType) || 'json';

    const headers = {};
    if (opts && opts.headers && typeof opts.headers === 'object') {
      for (const [k, v] of Object.entries(opts.headers)) {
        if (v !== undefined && v !== null) {
          headers[String(k)] = String(v);
        }
      }
    }

    let bodyBuffer = null;
    if (opts && opts.body !== undefined && opts.body !== null && method !== 'GET' && method !== 'HEAD') {
      if (typeof opts.body === 'string') {
        bodyBuffer = Buffer.from(opts.body, 'utf8');
      } else {
        bodyBuffer = Buffer.from(JSON.stringify(opts.body), 'utf8');
        if (!Object.keys(headers).some((k) => k.toLowerCase() === 'content-type')) {
          headers['Content-Type'] = 'application/json; charset=utf-8';
        }
      }
      headers['Content-Length'] = String(bodyBuffer.byteLength);
    }

    const req = transport.request(
      {
        protocol: parsedUrl.protocol,
        hostname: parsedUrl.hostname,
        port: parsedUrl.port || undefined,
        path: parsedUrl.pathname + parsedUrl.search,
        method,
        headers,
      },
      (res) => {
        const status = res.statusCode || 0;
        const location = res.headers.location;
        if (
          location &&
          [301, 302, 303, 307, 308].includes(status) &&
          redirectCount < 5
        ) {
          res.resume();
          let nextUrl = '';
          try {
            nextUrl = new URL(location, rawUrl).toString();
          } catch {
            resolve({
              ok: false,
              status,
              statusText: res.statusMessage || '',
              headers: res.headers,
              data: null,
              finalUrl: rawUrl,
              elapsedMs: Date.now() - startedAt,
              error: '跳转地址无效',
            });
            return;
          }

          const nextParsed = new URL(nextUrl);
          const nextHeaders = { ...headers };
          if (nextParsed.origin !== parsedUrl.origin) {
            for (const key of Object.keys(nextHeaders)) {
              const lower = key.toLowerCase();
              if (
                lower === 'authorization' ||
                lower === 'x-emby-authorization' ||
                lower === 'x-emby-token' ||
                lower === 'cookie'
              ) {
                delete nextHeaders[key];
              }
            }
          }
          const nextMethod = status === 303 ? 'GET' : method;
          const nextBody = status === 303 ? undefined : opts.body;
          performNativeRequest(
            { ...opts, url: nextUrl, method: nextMethod, headers: nextHeaders, body: nextBody },
            redirectCount + 1
          ).then(resolve);
          return;
        }

        const chunks = [];
        let totalBytes = 0;
        const maxBytes = 16 * 1024 * 1024;
        let overflowed = false;

        res.on('data', (chunk) => {
          totalBytes += chunk.length;
          if (totalBytes <= maxBytes) {
            chunks.push(chunk);
          } else if (!overflowed) {
            overflowed = true;
            req.destroy();
          }
        });

        res.on('end', () => {
          if (overflowed) {
            resolve({
              ok: false,
              status,
              statusText: 'BODY_TOO_LARGE',
              headers: res.headers,
              data: null,
              finalUrl: rawUrl,
              elapsedMs: Date.now() - startedAt,
              error: '返回数据过大，已保护性中止',
            });
            return;
          }

          const rawBuf = Buffer.concat(chunks);
          let data = null;
          if (responseType === 'base64') {
            data = rawBuf.toString('base64');
          } else {
            const text = rawBuf.toString('utf8');
            if (responseType === 'text') {
              data = text;
            } else {
              if (!text.trim()) {
                data = null;
              } else {
                try {
                  data = JSON.parse(text);
                } catch {
                  data = text;
                }
              }
            }
          }

          const normalizedHeaders = {};
          for (const [k, v] of Object.entries(res.headers)) {
            normalizedHeaders[k.toLowerCase()] = Array.isArray(v) ? v.join(', ') : String(v ?? '');
          }

          resolve({
            ok: status >= 200 && status < 300,
            status,
            statusText: res.statusMessage || '',
            headers: normalizedHeaders,
            data,
            finalUrl: rawUrl,
            elapsedMs: Date.now() - startedAt,
            error: status >= 200 && status < 300 ? null : `服务返回状态 ${status}`,
          });
        });
      }
    );

    req.setTimeout(timeoutMs, () => {
      req.destroy(new Error('ETIMEDOUT'));
    });

    req.on('error', (err) => {
      const code = err && err.code ? String(err.code) : String(err && err.message ? err.message : 'NETWORK_ERROR');
      let friendly = '暂时无法连接到该地址，请检查网络或切换其他线路';
      if (code.includes('ETIMEDOUT')) friendly = '连接超时，该线路可能暂时不可达';
      else if (code.includes('ECONNREFUSED')) friendly = '目标地址拒绝连接，请核对地址和端口是否正确';
      else if (code.includes('ENOTFOUND')) friendly = '找不到该服务器地址，请检查域名是否填写正确';
      resolve({
        ok: false,
        status: 0,
        statusText: code,
        headers: {},
        data: null,
        finalUrl: rawUrl,
        elapsedMs: Date.now() - startedAt,
        error: friendly,
      });
    });

    if (bodyBuffer) {
      req.write(bodyBuffer);
    }
    req.end();
  });
}

function queryRegistryValue(keyPath, valueName) {
  if (process.platform !== 'win32') return null;
  try {
    const args = ['query', keyPath];
    if (valueName) args.push('/v', valueName);
    else args.push('/ve');
    const out = execFileSync('reg.exe', args, {
      encoding: 'utf8',
      timeout: 1500,
      windowsHide: true,
      stdio: ['ignore', 'pipe', 'ignore'],
    });
    const match = out.match(/REG_(?:SZ|EXPAND_SZ)\s+(.+)\r?$/m);
    if (!match) return null;
    return match[1].trim().replace(/^"(.*)"$/, '$1');
  } catch {
    return null;
  }
}

function findInPath(exeName) {
  if (process.platform !== 'win32') return null;
  try {
    const out = execFileSync('where.exe', [exeName], {
      encoding: 'utf8',
      timeout: 1500,
      windowsHide: true,
      stdio: ['ignore', 'pipe', 'ignore'],
    });
    const first = out
      .split(/\r?\n/)
      .map((s) => s.trim())
      .find((s) => s && fs.existsSync(s));
    return first || null;
  } catch {
    return null;
  }
}

function firstExistingPath(candidates) {
  for (const candidate of candidates) {
    if (!candidate) continue;
    try {
      if (fs.existsSync(candidate) && fs.statSync(candidate).isFile()) {
        return candidate;
      }
    } catch {
      // ignore
    }
  }
  return null;
}

function detectWindowsPlayers() {
  const localAppData = process.env.LOCALAPPDATA || '';
  const userProfile = process.env.USERPROFILE || '';
  const programData = process.env.ProgramData || 'C:\\ProgramData';
  const drives = ['C:', 'D:', 'E:', 'F:'];

  // 1. PotPlayer
  const potCandidates = [];
  const potReg64 = queryRegistryValue('HKCU\\SOFTWARE\\DAUM\\PotPlayer64', 'ProgramPath');
  const potReg32 = queryRegistryValue('HKCU\\SOFTWARE\\DAUM\\PotPlayer', 'ProgramPath');
  const potAppPath = queryRegistryValue(
    'HKLM\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\App Paths\\PotPlayerMini64.exe',
    ''
  );
  if (potReg64) potCandidates.push(potReg64);
  if (potReg32) potCandidates.push(potReg32);
  if (potAppPath) potCandidates.push(potAppPath);
  for (const d of drives) {
    potCandidates.push(
      `${d}\\Program Files\\DAUM\\PotPlayer\\PotPlayerMini64.exe`,
      `${d}\\Program Files\\DAUM\\PotPlayer\\PotPlayer64.exe`,
      `${d}\\Program Files (x86)\\DAUM\\PotPlayer\\PotPlayerMini.exe`,
      `${d}\\Program Files (x86)\\DAUM\\PotPlayer\\PotPlayer.exe`,
      `${d}\\PotPlayer\\PotPlayerMini64.exe`,
      `${d}\\Software\\PotPlayer\\PotPlayerMini64.exe`,
      `${d}\\Tools\\PotPlayer\\PotPlayerMini64.exe`
    );
  }
  if (localAppData) {
    potCandidates.push(
      path.join(localAppData, 'Programs', 'PotPlayer', 'PotPlayerMini64.exe'),
      path.join(localAppData, 'Programs', 'DAUM', 'PotPlayer', 'PotPlayerMini64.exe')
    );
  }
  if (userProfile) {
    potCandidates.push(
      path.join(userProfile, 'scoop', 'apps', 'potplayer', 'current', 'PotPlayerMini64.exe'),
      path.join(userProfile, 'scoop', 'shims', 'PotPlayerMini64.exe')
    );
  }
  for (const bin of ['PotPlayerMini64.exe', 'PotPlayer64.exe', 'PotPlayerMini.exe', 'PotPlayer.exe']) {
    const found = findInPath(bin);
    if (found) potCandidates.push(found);
  }
  const potPath = firstExistingPath(potCandidates);

  // 2. mpv
  const mpvCandidates = [];
  const mpvInPath = findInPath('mpv.exe');
  if (mpvInPath) mpvCandidates.push(mpvInPath);
  for (const d of drives) {
    mpvCandidates.push(
      `${d}\\Program Files\\mpv\\mpv.exe`,
      `${d}\\Program Files\\mpv.net\\mpvnet.exe`,
      `${d}\\mpv\\mpv.exe`,
      `${d}\\Tools\\mpv\\mpv.exe`
    );
  }
  if (localAppData) {
    mpvCandidates.push(
      path.join(localAppData, 'Programs', 'mpv', 'mpv.exe'),
      path.join(localAppData, 'Programs', 'mpv.net', 'mpvnet.exe')
    );
  }
  if (userProfile) {
    mpvCandidates.push(
      path.join(userProfile, 'scoop', 'apps', 'mpv', 'current', 'mpv.exe'),
      path.join(userProfile, 'scoop', 'shims', 'mpv.exe')
    );
  }
  mpvCandidates.push(path.join(programData, 'chocolatey', 'bin', 'mpv.exe'));
  const mpvPath = firstExistingPath(mpvCandidates);

  // 3. VLC
  const vlcCandidates = [];
  const vlcRegDir =
    queryRegistryValue('HKLM\\SOFTWARE\\VideoLAN\\VLC', 'InstallDir') ||
    queryRegistryValue('HKLM\\SOFTWARE\\WOW6432Node\\VideoLAN\\VLC', 'InstallDir');
  if (vlcRegDir) vlcCandidates.push(path.join(vlcRegDir, 'vlc.exe'));
  const vlcInPath = findInPath('vlc.exe');
  if (vlcInPath) vlcCandidates.push(vlcInPath);
  for (const d of drives) {
    vlcCandidates.push(
      `${d}\\Program Files\\VideoLAN\\VLC\\vlc.exe`,
      `${d}\\Program Files (x86)\\VideoLAN\\VLC\\vlc.exe`,
      `${d}\\VLC\\vlc.exe`
    );
  }
  if (userProfile) {
    vlcCandidates.push(
      path.join(userProfile, 'scoop', 'apps', 'vlc', 'current', 'vlc.exe'),
      path.join(userProfile, 'scoop', 'shims', 'vlc.exe')
    );
  }
  const vlcPath = firstExistingPath(vlcCandidates);

  return [
    {
      id: 'potplayer',
      name: 'PotPlayer',
      installed: Boolean(potPath),
      executablePath: potPath || '',
      description: 'Windows 常用全能本地播放器，画质与字幕支持出色',
    },
    {
      id: 'mpv',
      name: 'mpv 播放器',
      installed: Boolean(mpvPath),
      executablePath: mpvPath || '',
      description: '轻量极速播放器，高码率与 HDR 表现稳定',
    },
    {
      id: 'vlc',
      name: 'VLC 播放器',
      installed: Boolean(vlcPath),
      executablePath: vlcPath || '',
      description: '经典跨平台播放器，兼容各类封装与音轨',
    },
  ];
}

function launchExternalPlayer(opts) {
  const playerId = String((opts && opts.playerId) || '');
  const streamUrl = String((opts && opts.url) || '').trim();
  const rawTitle = String((opts && opts.title) || 'CloudAutoStrm 正在播放');
  const safeTitle = rawTitle.replace(/[\r\n]+/g, ' ').trim().slice(0, 140) || 'CloudAutoStrm';
  let executablePath = String((opts && opts.executablePath) || '').trim();

  if (!isSafeHttpUrl(streamUrl)) {
    return { ok: false, error: '播放地址无效，无法拉起播放器' };
  }

  if (!executablePath || !fs.existsSync(executablePath)) {
    const detected = detectWindowsPlayers();
    const match = detected.find((p) => p.id === playerId && p.installed) || detected.find((p) => p.installed);
    if (!match) {
      return {
        ok: false,
        error: '未在电脑上检测到 PotPlayer、mpv 或 VLC，您也可以在“我的”页面手动指定播放器程序位置',
      };
    }
    executablePath = match.executablePath;
  }

  const lowerExe = path.basename(executablePath).toLowerCase();
  /** @type {string[]} */
  let args = [streamUrl];

  if (lowerExe.includes('mpv')) {
    args = [`--force-media-title=${safeTitle}`, streamUrl];
  } else if (lowerExe.includes('vlc')) {
    args = [`--meta-title=${safeTitle}`, streamUrl];
  } else if (lowerExe.includes('potplayer')) {
    // Write a tiny UTF-8 BOM M3U playlist so PotPlayer displays Chinese titles cleanly
    // while streaming directly from the real HTTP URL.
    try {
      const m3uPath = path.join(app.getPath('temp'), 'cloudautostrm-now-playing.m3u');
      const m3uContent = `\uFEFF#EXTM3U\r\n#EXTINF:-1,${safeTitle}\r\n${streamUrl}\r\n`;
      fs.writeFileSync(m3uPath, m3uContent, 'utf8');
      args = [m3uPath];
    } catch {
      args = [streamUrl];
    }
  }

  try {
    const child = spawn(executablePath, args, {
      detached: true,
      stdio: 'ignore',
      shell: false,
      windowsHide: false,
    });
    child.unref();
    return {
      ok: true,
      executablePath,
      playerId: playerId || lowerExe,
      title: safeTitle,
    };
  } catch (err) {
    return {
      ok: false,
      error: `拉起播放器失败：${err && err.message ? err.message : '请检查程序路径是否正确'}`,
    };
  }
}

function setupMediaCorsBridge() {
  session.defaultSession.webRequest.onHeadersReceived((details, callback) => {
    const responseHeaders = { ...(details.responseHeaders || {}) };
    for (const key of Object.keys(responseHeaders)) {
      const lower = key.toLowerCase();
      if (
        lower === 'access-control-allow-origin' ||
        lower === 'access-control-allow-headers' ||
        lower === 'access-control-allow-methods'
      ) {
        delete responseHeaders[key];
      }
    }
    responseHeaders['Access-Control-Allow-Origin'] = ['*'];
    responseHeaders['Access-Control-Allow-Headers'] = ['*'];
    responseHeaders['Access-Control-Allow-Methods'] = ['GET, POST, PUT, DELETE, HEAD, OPTIONS'];
    callback({ responseHeaders });
  });
}

function registerIpcHandlers() {
  ipcMain.handle('device:getIdentity', () => loadOrCreateDeviceIdentity());

  ipcMain.handle('api:request', async (_event, opts) => {
    return performNativeRequest(opts || {});
  });

  ipcMain.handle('players:detect', () => {
    return detectWindowsPlayers();
  });

  ipcMain.handle('players:launch', (_event, opts) => {
    return launchExternalPlayer(opts || {});
  });

  ipcMain.handle('players:pickCustom', async () => {
    const result = await dialog.showOpenDialog(mainWindow || undefined, {
      title: '选择本机视频播放器程序',
      properties: ['openFile'],
      filters: [{ name: '可执行程序', extensions: ['exe'] }],
    });
    if (result.canceled || !result.filePaths || result.filePaths.length === 0) {
      return { canceled: true, executablePath: '' };
    }
    return { canceled: false, executablePath: result.filePaths[0] };
  });

  ipcMain.handle('app:openExternal', async (_event, url) => {
    if (!isSafeHttpUrl(url)) {
      return { ok: false, error: '仅支持打开 http 或 https 网页地址' };
    }
    await shell.openExternal(url);
    return { ok: true };
  });

  ipcMain.handle('app:getInfo', () => ({
    version: APP_VERSION,
    platform: process.platform,
    arch: process.arch,
    electron: process.versions.electron,
  }));

  // Native built-in mpv full-format engine IPC
  ipcMain.handle('mpv:status', () => {
    const bin = mpvEngine.getBinaryInfo();
    return {
      available: bin.available,
      executablePath: bin.executablePath,
      source: bin.source,
      state: mpvEngine.getState(),
    };
  });

  ipcMain.handle('mpv:set-bounds', (_event, bounds) => {
    const b = bounds && typeof bounds === 'object' ? bounds : {};
    const x = Number.isFinite(Number(b.x)) ? Number(b.x) : 0;
    const y = Number.isFinite(Number(b.y)) ? Number(b.y) : 0;
    const width = Number.isFinite(Number(b.width)) ? Number(b.width) : 0;
    const height = Number.isFinite(Number(b.height)) ? Number(b.height) : 0;
    const visible = Boolean(b.visible);

    lastMpvBounds = { x, y, width, height, visible };

    if (visible && width > 10 && height > 10) {
      ensureMpvHostWindow();
      applyMpvHostBounds();
    } else if (mpvHostWin && !mpvHostWin.isDestroyed() && mpvHostWin.isVisible()) {
      mpvHostWin.hide();
    }

    return {
      ok: true,
      wid: getWindowWid(mpvHostWin),
    };
  });

  ipcMain.handle('mpv:start', async (_event, opts) => {
    const safeOpts = opts && typeof opts === 'object' ? { ...opts } : {};
    if (!safeOpts.wid && !safeOpts.noEmbed) {
      const host = ensureMpvHostWindow();
      const wid = getWindowWid(host);
      if (wid) {
        safeOpts.wid = wid;
      }
      if (lastMpvBounds.visible && lastMpvBounds.width > 10 && lastMpvBounds.height > 10) {
        applyMpvHostBounds();
      }
    }

    const res = await mpvEngine.start(safeOpts, (payload) => {
      if (payload && payload.type === 'exit') {
        hideMpvHostWindow();
      }
      if (mainWindow && !mainWindow.isDestroyed()) {
        mainWindow.webContents.send('mpv:event', payload);
      }
    });

    if (!res || !res.ok) {
      hideMpvHostWindow();
    } else if (lastMpvBounds.visible) {
      applyMpvHostBounds();
    }

    return res;
  });

  ipcMain.handle('mpv:command', async (_event, args) => {
    return mpvEngine.command(args);
  });

  ipcMain.handle('mpv:add-subtitle', async (_event, opts) => {
    const explicitPath = opts && typeof opts.filePath === 'string' ? opts.filePath.trim() : '';
    if (explicitPath) {
      return mpvEngine.addSubtitle(explicitPath);
    }
    const result = await dialog.showOpenDialog(mainWindow || undefined, {
      title: '选择本地字幕文件',
      properties: ['openFile'],
      filters: [
        { name: '字幕文件', extensions: ['srt', 'ass', 'ssa', 'vtt', 'sub', 'sup', 'idx'] },
        { name: '所有文件', extensions: ['*'] },
      ],
    });
    if (result.canceled || !result.filePaths || result.filePaths.length === 0) {
      return { ok: false, canceled: true };
    }
    return mpvEngine.addSubtitle(result.filePaths[0]);
  });

  ipcMain.handle('mpv:switch-url', async (_event, opts) => {
    const targetUrl = opts && typeof opts.url === 'string' ? opts.url : '';
    const startSeconds = opts && typeof opts.startSeconds === 'number' ? opts.startSeconds : undefined;
    return mpvEngine.switchUrl(targetUrl, startSeconds, opts || {});
  });

  ipcMain.handle('mpv:stop', async () => {
    hideMpvHostWindow();
    return mpvEngine.stop();
  });

  ipcMain.handle('window:toggle-fullscreen', () => {
    if (!mainWindow || mainWindow.isDestroyed()) {
      return { ok: false, fullScreen: false };
    }
    const next = !mainWindow.isFullScreen();
    mainWindow.setFullScreen(next);
    return { ok: true, fullScreen: mainWindow.isFullScreen() };
  });

  ipcMain.handle('window:is-fullscreen', () => {
    return Boolean(mainWindow && !mainWindow.isDestroyed() && mainWindow.isFullScreen());
  });

  ipcMain.handle('window:set-theme', (_event, theme, sourceMode, opts) => {
    const temporary = Boolean(opts && typeof opts === 'object' && opts.temporary);
    return setWindowTheme(theme, sourceMode, temporary);
  });
}

function getWindowBoundsFilePath() {
  return path.join(app.getPath('userData'), 'cas-window-bounds.json');
}

function loadSavedWindowBounds() {
  try {
    const filePath = getWindowBoundsFilePath();
    if (!fs.existsSync(filePath)) return null;
    const raw = JSON.parse(fs.readFileSync(filePath, 'utf8'));
    if (!raw || typeof raw !== 'object') return null;
    const width = Math.max(940, Math.min(3840, Number(raw.width) || 1320));
    const height = Math.max(620, Math.min(2160, Number(raw.height) || 840));
    const isMaximized = Boolean(raw.isMaximized);
    const hasCoords = Number.isFinite(Number(raw.x)) && Number.isFinite(Number(raw.y));
    if (!hasCoords) return { width, height, isMaximized };
    const x = Math.round(Number(raw.x));
    const y = Math.round(Number(raw.y));
    const displays = screen.getAllDisplays();
    const visibleOnAny = displays.some((d) => {
      const wa = d.workArea;
      return x + 120 >= wa.x && x <= wa.x + wa.width - 120 && y >= wa.y - 20 && y <= wa.y + wa.height - 80;
    });
    return visibleOnAny ? { x, y, width, height, isMaximized } : { width, height, isMaximized };
  } catch {
    return null;
  }
}

let boundsSaveTimer = null;
function scheduleSaveWindowBounds() {
  if (IS_SMOKE_TEST || !mainWindow || mainWindow.isDestroyed()) return;
  if (boundsSaveTimer) clearTimeout(boundsSaveTimer);
  boundsSaveTimer = setTimeout(() => {
    boundsSaveTimer = null;
    if (!mainWindow || mainWindow.isDestroyed() || mainWindow.isMinimized() || mainWindow.isFullScreen()) return;
    try {
      const isMaximized = mainWindow.isMaximized();
      const b = isMaximized ? mainWindow.getNormalBounds() : mainWindow.getBounds();
      const payload = { x: b.x, y: b.y, width: b.width, height: b.height, isMaximized };
      const fp = getWindowBoundsFilePath();
      fs.mkdirSync(path.dirname(fp), { recursive: true });
      fs.writeFileSync(fp, JSON.stringify(payload, null, 2), 'utf8');
    } catch {
      // ignore read-only disk errors
    }
  }, 350);
}

function createMainWindow() {
  const iconPath = path.join(__dirname, '..', 'build', 'icon.png');
  const isWin = process.platform === 'win32';
  const isMac = process.platform === 'darwin';
  const initialPalette = THEME_COLORS[currentChromeTheme] || THEME_COLORS.dark;
  const savedBounds = IS_SMOKE_TEST ? null : loadSavedWindowBounds();

  mainWindow = new BrowserWindow({
    width: savedBounds ? savedBounds.width : 1320,
    height: savedBounds ? savedBounds.height : 840,
    ...(savedBounds && typeof savedBounds.x === 'number' && typeof savedBounds.y === 'number'
      ? { x: savedBounds.x, y: savedBounds.y }
      : {}),
    minWidth: 940,
    minHeight: 620,
    show: !IS_SMOKE_TEST,
    backgroundColor: initialPalette.background,
    title: 'CloudAutoStrm 影院',
    icon: fs.existsSync(iconPath) ? iconPath : undefined,
    autoHideMenuBar: true,
    titleBarStyle: isMac ? 'hiddenInset' : 'hidden',
    ...(isWin
      ? {
          titleBarOverlay: {
            color: initialPalette.overlayColor,
            symbolColor: initialPalette.symbolColor,
            height: 38,
          },
        }
      : {}),
    webPreferences: {
      preload: path.join(__dirname, 'preload.cjs'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false,
      webSecurity: true,
    },
  });

  if (savedBounds && savedBounds.isMaximized && !IS_SMOKE_TEST) {
    mainWindow.maximize();
  }
  mainWindow.on('resize', scheduleSaveWindowBounds);
  mainWindow.on('move', scheduleSaveWindowBounds);
  mainWindow.on('maximize', scheduleSaveWindowBounds);
  mainWindow.on('unmaximize', scheduleSaveWindowBounds);

  Menu.setApplicationMenu(null);

  mainWindow.webContents.setWindowOpenHandler(({ url }) => {
    if (isSafeHttpUrl(url)) {
      shell.openExternal(url);
    }
    return { action: 'deny' };
  });

  const devUrl = process.env.CAS_DEV_URL;
  if (devUrl && isSafeHttpUrl(devUrl)) {
    mainWindow.loadURL(devUrl);
  } else {
    mainWindow.loadFile(path.join(__dirname, '..', 'dist', 'index.html'));
  }

  if (IS_SMOKE_TEST) {
    const errors = [];
    mainWindow.webContents.on('console-message', (_e, level, message) => {
      if (level >= 3) errors.push(message);
    });
    mainWindow.webContents.on('render-process-gone', (_e, details) => {
      console.error('SMOKE_TEST_FAIL: render-process-gone', details);
      app.exit(1);
    });
    mainWindow.webContents.once('did-finish-load', async () => {
      try {
        await new Promise((r) => setTimeout(r, 900));
        const info = await mainWindow.webContents.executeJavaScript(`
          (async () => {
            const appEl = document.getElementById('app');
            const hasMpvBridge = Boolean(
              window.casDesktop &&
              typeof window.casDesktop.mpvStatus === 'function' &&
              typeof window.casDesktop.mpvStart === 'function' &&
              typeof window.casDesktop.mpvSetBounds === 'function' &&
              typeof window.casDesktop.toggleFullscreen === 'function' &&
              typeof window.casDesktop.setTheme === 'function' &&
              typeof window.casDesktop.onMpvEvent === 'function'
            );
            const mpvStatus = hasMpvBridge ? await window.casDesktop.mpvStatus() : null;
            const lightRes = hasMpvBridge ? await window.casDesktop.setTheme('light') : null;
            const darkRes = hasMpvBridge ? await window.casDesktop.setTheme('dark') : null;
            return {
              hasApp: Boolean(appEl && appEl.innerHTML.trim().length > 50),
              hasDesktopBridge: Boolean(window.casDesktop && typeof window.casDesktop.request === 'function'),
              hasMpvBridge,
              themeBridgeOk: Boolean(lightRes && lightRes.ok && lightRes.theme === 'light' && darkRes && darkRes.ok && darkRes.theme === 'dark'),
              mpvAvailable: Boolean(mpvStatus && mpvStatus.available),
              mpvSource: mpvStatus ? mpvStatus.source : 'none',
              mpvPath: mpvStatus ? mpvStatus.executablePath : '',
              title: document.title,
              textSample: (document.body.innerText || '').slice(0, 120)
            };
          })()
        `);
        const identity = loadOrCreateDeviceIdentity();
        const mpvBin = mpvEngine.getBinaryInfo();
        const hostWin = ensureMpvHostWindow();
        const hostWid = getWindowWid(hostWin);
        destroyMpvHostWindow();
        if (
          !info.hasApp ||
          !info.hasDesktopBridge ||
          !info.hasMpvBridge ||
          !info.themeBridgeOk ||
          !info.mpvAvailable ||
          !hostWid ||
          errors.length > 0
        ) {
          console.error('SMOKE_TEST_FAIL', JSON.stringify({ info, mpvBin, hostWid, errors }));
          app.exit(1);
          return;
        }
        console.log(
          'SMOKE_TEST_OK',
          JSON.stringify({
            title: info.title,
            deviceId: identity.deviceId,
            fingerprint: identity.fingerprint,
            hasDesktopBridge: info.hasDesktopBridge,
            hasMpvBridge: info.hasMpvBridge,
            mpvAvailable: info.mpvAvailable,
            mpvSource: info.mpvSource,
            mpvPath: info.mpvPath,
            hostWidOk: Boolean(hostWid),
          })
        );
        app.exit(0);
      } catch (err) {
        console.error('SMOKE_TEST_FAIL', err);
        app.exit(1);
      }
    });
  }

  const syncHostBoundsSoon = () => {
    applyMpvHostBounds();
    setTimeout(applyMpvHostBounds, 60);
  };

  mainWindow.on('move', applyMpvHostBounds);
  mainWindow.on('moved', applyMpvHostBounds);
  mainWindow.on('resize', applyMpvHostBounds);
  mainWindow.on('resized', applyMpvHostBounds);
  mainWindow.on('maximize', syncHostBoundsSoon);
  mainWindow.on('unmaximize', syncHostBoundsSoon);
  mainWindow.on('restore', syncHostBoundsSoon);
  mainWindow.on('show', syncHostBoundsSoon);
  mainWindow.on('enter-full-screen', () => {
    syncHostBoundsSoon();
    if (mainWindow && !mainWindow.isDestroyed()) {
      mainWindow.webContents.send('window:fullscreen-changed', true);
    }
  });
  mainWindow.on('leave-full-screen', () => {
    syncHostBoundsSoon();
    if (mainWindow && !mainWindow.isDestroyed()) {
      mainWindow.webContents.send('window:fullscreen-changed', false);
    }
  });
  mainWindow.on('minimize', () => {
    if (mpvHostWin && !mpvHostWin.isDestroyed() && mpvHostWin.isVisible()) {
      mpvHostWin.hide();
    }
  });
  mainWindow.on('hide', () => {
    if (mpvHostWin && !mpvHostWin.isDestroyed() && mpvHostWin.isVisible()) {
      mpvHostWin.hide();
    }
  });
  mainWindow.on('close', () => {
    mpvEngine.stopSync();
    destroyMpvHostWindow();
  });
  mainWindow.on('closed', () => {
    destroyMpvHostWindow();
    mainWindow = null;
  });
}

const gotSingleLock = IS_SMOKE_TEST ? true : app.requestSingleInstanceLock();
if (!gotSingleLock) {
  app.quit();
} else {
  app.setAppUserModelId('com.cloudautostrm.client');

  app.on('second-instance', () => {
    if (mainWindow) {
      if (mainWindow.isMinimized()) mainWindow.restore();
      mainWindow.focus();
    }
  });

  app.whenReady().then(() => {
    const savedTheme = IS_SMOKE_TEST ? { source: 'dark', resolved: 'dark' } : loadSavedThemePref();
    currentThemeSource = savedTheme.source;
    nativeTheme.themeSource = savedTheme.source;
    currentChromeTheme =
      savedTheme.source === 'system'
        ? nativeTheme.shouldUseDarkColors
          ? 'dark'
          : 'light'
        : savedTheme.resolved;

    nativeTheme.on('updated', () => {
      if (currentThemeSource === 'system') {
        const nextResolved = nativeTheme.shouldUseDarkColors ? 'dark' : 'light';
        applyWindowChrome(nextResolved);
      }
    });

    setupMediaCorsBridge();
    registerIpcHandlers();
    createMainWindow();

    app.on('activate', () => {
      if (BrowserWindow.getAllWindows().length === 0) {
        createMainWindow();
      }
    });
  });

  app.on('before-quit', () => {
    mpvEngine.stopSync();
    destroyMpvHostWindow();
  });

  app.on('window-all-closed', () => {
    mpvEngine.stopSync();
    destroyMpvHostWindow();
    if (process.platform !== 'darwin') {
      app.quit();
    }
  });

  process.on('exit', () => {
    mpvEngine.stopSync();
  });
}
