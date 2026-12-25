'use strict';

/**
 * macOS External Player Detection & Launch Helper (IINA / Infuse / mpv / VLC)
 * Drop-in companion module for electron/main.cjs when process.platform === 'darwin'.
 */

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn } = require('node:child_process');

function expandHome(targetPath) {
  if (!targetPath) return '';
  if (targetPath.startsWith('~/')) {
    return path.join(os.homedir(), targetPath.slice(2));
  }
  return targetPath;
}

function firstExisting(paths) {
  for (const raw of paths) {
    const resolved = expandHome(raw);
    if (!resolved) continue;
    try {
      if (fs.existsSync(resolved)) {
        return resolved;
      }
    } catch {
      // ignore permission errors
    }
  }
  return '';
}

function encodeRfc3986(value) {
  return encodeURIComponent(value).replace(/[!'()*]/g, (c) =>
    `%${c.charCodeAt(0).toString(16).toUpperCase()}`
  );
}

function detectMacPlayers() {
  const iinaCli = firstExisting([
    '/Applications/IINA.app/Contents/MacOS/iina-cli',
    '~/Applications/IINA.app/Contents/MacOS/iina-cli',
    '/opt/homebrew/bin/iina',
    '/usr/local/bin/iina',
  ]);
  const iinaApp = firstExisting(['/Applications/IINA.app', '~/Applications/IINA.app']);

  const infuseApp = firstExisting(['/Applications/Infuse.app', '~/Applications/Infuse.app']);

  const mpvBin = firstExisting([
    '/opt/homebrew/bin/mpv',
    '/usr/local/bin/mpv',
    '/Applications/mpv.app/Contents/MacOS/mpv',
    '~/Applications/mpv.app/Contents/MacOS/mpv',
  ]);

  const vlcBin = firstExisting([
    '/Applications/VLC.app/Contents/MacOS/VLC',
    '~/Applications/VLC.app/Contents/MacOS/VLC',
    '/opt/homebrew/bin/vlc',
    '/usr/local/bin/vlc',
  ]);

  return [
    {
      id: 'iina',
      name: 'IINA',
      installed: Boolean(iinaCli || iinaApp),
      executablePath: iinaCli || iinaApp,
      description: '专为 macOS 设计的原生影院播放器，画质与手势体验极佳',
    },
    {
      id: 'infuse',
      name: 'Infuse',
      installed: Boolean(infuseApp),
      executablePath: infuseApp,
      description: '苹果生态全能影院播放器，支持杜比视界与高码率直连',
    },
    {
      id: 'mpv',
      name: 'mpv 播放器',
      installed: Boolean(mpvBin),
      executablePath: mpvBin,
      description: '轻量极速播放器，高码率与复杂字幕表现稳定',
    },
    {
      id: 'vlc',
      name: 'VLC 播放器',
      installed: Boolean(vlcBin),
      executablePath: vlcBin,
      description: '经典跨平台播放器，兼容各类封装与音轨',
    },
  ];
}

function launchMacExternalPlayer(opts, openExternalUrlFn) {
  const playerId = String((opts && opts.playerId) || '').toLowerCase();
  const streamUrl = String((opts && opts.url) || '').trim();
  const safeTitle =
    String((opts && opts.title) || 'CloudAutoStrm')
      .replace(/[\r\n]+/g, ' ')
      .trim()
      .slice(0, 140) || 'CloudAutoStrm';

  if (!/^https?:\/\//i.test(streamUrl)) {
    return { ok: false, error: '播放地址无效，无法拉起外部播放器' };
  }

  const detected = detectMacPlayers();
  const match =
    detected.find((p) => p.id === playerId && p.installed) ||
    detected.find((p) => p.installed);

  const customPath = String((opts && opts.executablePath) || '').trim();
  const targetPath = customPath && fs.existsSync(customPath) ? customPath : match?.executablePath || '';
  const targetId = match ? match.id : playerId;

  if (!targetPath) {
    return {
      ok: false,
      error: '未在 Mac 上检测到 IINA、Infuse、mpv 或 VLC，建议先安装 IINA 或 Infuse',
    };
  }

  try {
    if (targetId === 'infuse' || targetPath.endsWith('Infuse.app')) {
      const deepLink = `infuse://x-callback-url/play?url=${encodeRfc3986(streamUrl)}`;
      if (typeof openExternalUrlFn === 'function') {
        openExternalUrlFn(deepLink);
      } else {
        const child = spawn('/usr/bin/open', [deepLink], { detached: true, stdio: 'ignore' });
        child.unref();
      }
      return { ok: true, playerId: 'infuse', executablePath: targetPath, title: safeTitle };
    }

    if (targetId === 'iina' && targetPath.endsWith('.app')) {
      const deepLink = `iina://weblink?url=${encodeRfc3986(streamUrl)}`;
      const child = spawn('/usr/bin/open', [deepLink], { detached: true, stdio: 'ignore' });
      child.unref();
      return { ok: true, playerId: 'iina', executablePath: targetPath, title: safeTitle };
    }

    if (targetId === 'iina') {
      const child = spawn(targetPath, ['--no-stdin', `--mpv-force-media-title=${safeTitle}`, streamUrl], {
        detached: true,
        stdio: 'ignore',
      });
      child.unref();
      return { ok: true, playerId: 'iina', executablePath: targetPath, title: safeTitle };
    }

    if (targetId === 'mpv' || path.basename(targetPath).toLowerCase().includes('mpv')) {
      const child = spawn(targetPath, [`--force-media-title=${safeTitle}`, streamUrl], {
        detached: true,
        stdio: 'ignore',
      });
      child.unref();
      return { ok: true, playerId: 'mpv', executablePath: targetPath, title: safeTitle };
    }

    if (targetId === 'vlc' || path.basename(targetPath).toLowerCase().includes('vlc')) {
      const child = spawn(targetPath, [`--meta-title=${safeTitle}`, streamUrl], {
        detached: true,
        stdio: 'ignore',
      });
      child.unref();
      return { ok: true, playerId: 'vlc', executablePath: targetPath, title: safeTitle };
    }

    const args = targetPath.endsWith('.app') ? ['-a', targetPath, streamUrl] : [streamUrl];
    const bin = targetPath.endsWith('.app') ? '/usr/bin/open' : targetPath;
    const child = spawn(bin, args, { detached: true, stdio: 'ignore' });
    child.unref();
    return { ok: true, playerId: targetId || 'custom', executablePath: targetPath, title: safeTitle };
  } catch (err) {
    return {
      ok: false,
      error: `拉起播放器失败：${err && err.message ? err.message : '请检查播放器是否安装完整'}`,
    };
  }
}

module.exports = {
  detectMacPlayers,
  launchMacExternalPlayer,
};
