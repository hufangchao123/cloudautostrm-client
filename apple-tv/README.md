# CloudAutoStrm Apple TV 原生客户端（tvOS 16+ · 内置 TVVLCKit 全格式内核）

面向 Apple TV 客厅大屏打造的原生 SwiftUI + **VideoLAN `TVVLCKit` (`3.7.4`)** + `AVKit` 双内核观影客户端，深度适配 Siri Remote 遥控器交互，采用黑曜石底色（`#050608` / `#090A0D`）与香槟金高亮（`#E5B869`），无需第三方播放器即可原画直解 4K HDR / 杜比视界 / MKV / TrueHD 全景声 / DTS 与 ASS·PGS 特效字幕。

## 核心特性

- **双内核智能切换**：遇到 MKV / 4K HEVC 10bit / HDR / 杜比视界 / TrueHD Atmos / DTS / AC3 / EAC3 / FLAC / ASS / PGS 自动启用内置 **全格式原生内核 (`TVVLCKit`)**，播放途中随时可一键保进度切换 `全格式原生内核 (VLCKit)` 与 `系统精简内核 (AVPlayer)`。
- **遥控器友好体验**：Siri Remote 左右方向键即时快退/快进 10 秒、播放键暂停/继续、轻点确定或上下滑动呼出影院控制栏、返回键逐层关闭并自动同步观影进度到影库。
- **播放途中保进度秒切线路**：在播放界面即可一键切换家里局域网直连或外网云端加速节点，自动记住当前播放秒数无缝续播。
- **完整音轨字幕控制**：支持影片内嵌多声道音轨、内嵌 ASS/PGS/SRT 与外挂字幕切换，以及 ±0.5 秒字幕时间同步微调、0.75x–2.0x 倍速与上一集/下一集连播。
- **开箱支持局域网明文连接**：已内置本地网络放行配置，局域网 `:8097` 无需繁琐证书即可直连播放。

---

## 本地使用 Xcode 生成并运行（macOS）

### 1. 安装依赖工具

请确保 Mac 已安装 **Xcode 15 及以上版本**（并勾选安装 tvOS 平台组件），然后安装 `XcodeGen` 与 `CocoaPods`：

```bash
brew install xcodegen cocoapods
```

### 2. 生成工程并安装 `TVVLCKit`

在仓库的 `apple-tv` 目录下执行：

```bash
cd apple-tv
xcodegen generate
pod install
```

执行完成后请打开 **`CloudAutoStrmTV.xcworkspace`**（不要直接打开 `.xcodeproj`）。

### 3. 在模拟器或真机运行

- **图形界面方式**：双击打开 `CloudAutoStrmTV.xcworkspace`，在顶部选择 Apple TV 模拟器或局域网已配对的 Apple TV，在 `Signing & Capabilities` 中选择你的 Apple 账号团队，按 `Command + R` 运行。
- **命令行构建未签名 `.ipa`**：

```bash
xcodebuild \
  -workspace CloudAutoStrmTV.xcworkspace \
  -scheme CloudAutoStrmTV \
  -sdk appletvos \
  -configuration Release \
  -derivedDataPath build/tvos-derived \
  ENABLE_BITCODE=NO \
  ENABLE_USER_SCRIPT_SANDBOXING=NO \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

mkdir -p build/tvos-ipa/Payload
cp -R build/tvos-derived/Build/Products/Release-appletvos/CloudAutoStrmTV.app build/tvos-ipa/Payload/
(cd build/tvos-ipa && zip -qry "../CloudAutoStrm-tvOS-VLCKit-unsigned.ipa" Payload)
```

---

## 通过 GitHub Actions 云端构建未签名安装包

本仓库已内置多端自动化构建流水线 `.github/workflows/build-all-clients.yml`。推送代码或在 GitHub 仓库的 **Actions** 页面手动触发后，云端 `macos-latest` 节点会自动执行 `xcodegen generate && pod install` 并打包出 **`CloudAutoStrm-tvOS-VLCKit-unsigned.ipa`**，在构建产物列表中下载即可。

---

## 将未签名 `.ipa` 侧载安装到 Apple TV

### 方式 A：使用 Sideloadly（Windows / macOS 均适用）

1. 让电脑与 Apple TV 处于同一局域网。
2. 在 Apple TV 上打开 **设置 → 遥控器与设备 → 远程 App 与设备**，或在 Mac 的 Xcode **Window → Devices and Simulators** 中完成首次无线配对。
3. 打开 **Sideloadly**，将下载好的 `CloudAutoStrm-tvOS-VLCKit-unsigned.ipa` 拖入窗口，目标设备选择你的 Apple TV，填写 Apple 账号完成签名安装即可。

### 方式 B：使用 Xcode 直接安装到客厅 Apple TV

1. 在 Mac 上打开 `CloudAutoStrmTV.xcworkspace`，配置好个人 Apple 账号签名团队。
2. 在 Xcode 的 **Devices and Simulators** 中配对同一局域网内的 Apple TV。
3. 顶部设备栏选择客厅 Apple TV，点击运行即可直接安装至电视桌面。
