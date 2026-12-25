'use strict';

const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('casDesktop', {
  isElectron: true,
  request: (opts) => ipcRenderer.invoke('api:request', opts),
  getDeviceIdentity: () => ipcRenderer.invoke('device:getIdentity'),
  detectPlayers: () => ipcRenderer.invoke('players:detect'),
  launchPlayer: (opts) => ipcRenderer.invoke('players:launch', opts),
  pickCustomPlayer: () => ipcRenderer.invoke('players:pickCustom'),
  openExternal: (url) => ipcRenderer.invoke('app:openExternal', url),
  getAppInfo: () => ipcRenderer.invoke('app:getInfo'),
  mpvStatus: () => ipcRenderer.invoke('mpv:status'),
  mpvSetBounds: (bounds) => ipcRenderer.invoke('mpv:set-bounds', bounds),
  mpvStart: (opts) => ipcRenderer.invoke('mpv:start', opts),
  mpvCommand: (args) => ipcRenderer.invoke('mpv:command', args),
  mpvAddSubtitle: (opts) => ipcRenderer.invoke('mpv:add-subtitle', opts),
  mpvSwitchUrl: (opts) => ipcRenderer.invoke('mpv:switch-url', opts),
  mpvStop: () => ipcRenderer.invoke('mpv:stop'),
  onMpvEvent: (listener) => {
    if (typeof listener !== 'function') return () => {};
    const handler = (_event, payload) => listener(payload);
    ipcRenderer.on('mpv:event', handler);
    return () => ipcRenderer.removeListener('mpv:event', handler);
  },
  toggleFullscreen: () => ipcRenderer.invoke('window:toggle-fullscreen'),
  isFullscreen: () => ipcRenderer.invoke('window:is-fullscreen'),
  setTheme: (theme, sourceMode, opts) => ipcRenderer.invoke('window:set-theme', theme, sourceMode, opts),
  onFullscreenChange: (listener) => {
    if (typeof listener !== 'function') return () => {};
    const handler = (_event, isFull) => listener(Boolean(isFull));
    ipcRenderer.on('window:fullscreen-changed', handler);
    return () => ipcRenderer.removeListener('window:fullscreen-changed', handler);
  },
});
