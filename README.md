# CloudAutoStrm 跨端观影客户端

基于 **Vue 3 + TypeScript + Tailwind CSS** 构建的统一观影核心，一套界面同时打包 **Windows 桌面端（Electron `.exe`）** 与 **Android 移动端（Capacitor `.apk`）**，原生直连 Emby / Jellyfin 及加速代理节点（如 `:8097`）。

## 核心功能

- **多线路管理与秒级切换**：支持为一个影库配置多条线路（例如 `家里直连`、`阿里云边缘`、`美西边缘`），一键全线路测速，播放过程中也可无缝切换线路，无需重新登录。
- **影院海报墙与实时搜索**：首页集成「继续观看」「最新入库」「高分精选榜」与媒体片库快捷入口；支持防抖全局搜索、电影/剧集详情、分季分集进度与多版本/音轨/字幕展示。
- **双模式播放体验**：
  - **内置影院播放器**：优先原画直连播放，遇格式不兼容自动无缝回退至兼容流畅模式，支持倍速调节、播放进度自动回传服务端以及播放中一键换线。
  - **一键拉起本机播放器**：Windows 自动识别并一键调用 `PotPlayer`、`mpv`、`VLC`（也支持手动指定播放器程序）；Android 原生调用系统视频播放器（支持 `VidHub`、`mpv-android`、`MX Player`、`VLC`、`Nova`），并提供一键复制播放直链。
- **自备网盘扫码挂盘**：内置 115 网盘、夸克网盘、123 云盘扫码挂盘面板，兼容挂盘伴侣的 `/portal` 与 `/api/byo/*` 服务，未接入时提供清晰配置指引。
- **持久化设备标识**：每台设备自动生成并本地持久化设备编号与安全指纹，方便服务端识别与记忆播放记录。

## 开发与打包命令

```bash
# 安装依赖
npm install

# 类型检查与前端构建
npm run build

# 打包 Windows 便携版 .exe（输出到 release/）
npm run electron:build:win

# 同步前端构建产物到 Android 工程
npm run android:sync
```

## Android APK 编译说明

本仓库已包含配置完成的 `android/` Capacitor 工程（已启用局域网明文 HTTP 放行及原生外部视频播放器调用插件 `ExternalPlayerPlugin`）。在安装有 JDK 17+ 与 Android SDK 的 Linux / Windows 环境中运行：

```bash
cd android
./gradlew assembleDebug
# 输出路径: android/app/build/outputs/apk/debug/app-debug.apk
```
