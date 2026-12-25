# Android Media3 + Jellyfin FFmpeg Native Cinema Player Integration Notes

This folder (`android-media3-player/`) contains the standalone, drop-in Native Android & Android TV full-format player module for **CloudAutoStrm** (4K HEVC 10-bit / HDR / Dolby Vision, MKV / MP4 / HLS, Dolby AC3 / E-AC3 / TrueHD Atmos / DTS / FLAC via Jellyfin FFmpeg, external Emby WebVTT/SRT/ASS subtitles, HTTP 302 cross-protocol redirects, and Android TV D-Pad + Media Key controls).

## 1. Copy Source & Layout Files into `android/app/src/main/`

Copy the three files preserving paths:

| Source (`android-media3-player/`) | Target (`android/app/src/main/`) |
|---|---|
| `java/com/cloudautostrm/client/CinemaPlayerActivity.java` | `java/com/cloudautostrm/client/CinemaPlayerActivity.java` |
| `java/com/cloudautostrm/client/NativePlayerPlugin.java` | `java/com/cloudautostrm/client/NativePlayerPlugin.java` |
| `res/layout/activity_cinema_player.xml` | `res/layout/activity_cinema_player.xml` |

> `activity_cinema_player.xml` is completely self-contained (zero external `@drawable`/`@color`/`@string` dependencies), so AAPT links cleanly without extra resource files.

## 2. Update `android/app/build.gradle`

Inside `android { ... }`, enable `coreLibraryDesugaringEnabled true` (required by `org.jellyfin.media3:media3-ffmpeg-decoder:1.3.1+2`'s `aar-metadata.properties` on AGP 8.2.1):

```groovy
android {
    // ... existing namespace / compileSdk / defaultConfig ...

    compileOptions {
        coreLibraryDesugaringEnabled true
        sourceCompatibility JavaVersion.VERSION_17
        targetCompatibility JavaVersion.VERSION_17
    }
}
```

Inside `dependencies { ... }`, add the verified Google Maven + Maven Central coordinates (see `gradle-deps.txt` for full verification log):

```groovy
dependencies {
    // ... existing Capacitor & AndroidX dependencies ...

    def media3Version = "1.3.1"
    implementation "androidx.media3:media3-exoplayer:${media3Version}"
    implementation "androidx.media3:media3-exoplayer-hls:${media3Version}"
    implementation "androidx.media3:media3-ui:${media3Version}"
    implementation "androidx.media3:media3-common:${media3Version}"
    implementation "org.jellyfin.media3:media3-ffmpeg-decoder:1.3.1+2"
    coreLibraryDesugaring "com.android.tools:desugar_jdk_libs:2.0.4"
}
```

> **Why `1.3.1` + `1.3.1+2`?**
> - `org.jellyfin.media3:media3-ffmpeg-decoder:1.4.1+1` does **not** exist on Maven Central.
> - `1.5.0` / `1.5.0+1` requires `minCompileSdk=35`, which fails on `compileSdkVersion = 34` + AGP `8.2.1`.
> - `1.3.1` + `1.3.1+2` targets `minCompileSdk=34`, `minSdkVersion=21`, and bundles native `libffmpegJNI.so` for `arm64-v8a`, `armeabi-v7a`, `x86`, and `x86_64`.

## 3. Update `android/app/src/main/AndroidManifest.xml`

Add `<activity android:name=".CinemaPlayerActivity" ... />` inside `<application>`:

```xml
<activity
    android:name=".CinemaPlayerActivity"
    android:configChanges="orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|screenLayout|uiMode"
    android:exported="false"
    android:hardwareAccelerated="true"
    android:launchMode="singleTop"
    android:theme="@style/Theme.AppCompat.NoActionBar" />
```

Notes:
- Using `@style/Theme.AppCompat.NoActionBar` (dark AppCompat theme) guarantees dark Obsidian-Gold chrome and legible white-on-dark track selection dialogs on both Phone and Android TV, without needing custom theme XML edits.
- `android:configChanges` prevents activity teardown on orientation/TV-UI transitions.
- `android:exported="false"` ensures only the host Capacitor app can launch the player.

## 4. Register Plugin in `android/app/src/main/java/com/cloudautostrm/client/MainActivity.java`

Register `NativePlayerPlugin.class` alongside `ExternalPlayerPlugin.class` **before** `super.onCreate(savedInstanceState)`:

```java
package com.cloudautostrm.client;

import android.os.Bundle;
import com.getcapacitor.BridgeActivity;

public class MainActivity extends BridgeActivity {
    @Override
    public void onCreate(Bundle savedInstanceState) {
        registerPlugin(ExternalPlayerPlugin.class);
        registerPlugin(NativePlayerPlugin.class);
        super.onCreate(savedInstanceState);
    }
}
```

## 5. TypeScript / Vue Usage Example (`src/services/platform.ts`)

```ts
import { registerPlugin } from '@capacitor/core';

export interface NativeSubtitleTrack {
  label: string;
  language?: string;
  url: string;
  mimeType?: string; // e.g. "text/vtt", "application/x-subrip", "text/x-ssa", or omitted to auto-detect
  isDefault?: boolean;
}

export interface NativePlayerPlayOptions {
  url: string;
  title: string;
  subtitle?: string;        // Current edge line badge, e.g. "电信直连线路"
  resumeMs?: number;        // Resume offset in milliseconds
  authToken?: string;       // Sent as X-Emby-Token header
  userAgent?: string;       // Optional custom UA (useful for UA-bound 115 302 streams)
  subtitles?: NativeSubtitleTrack[]; // Or pass pre-serialized `subtitlesJson?: string`
  subtitlesJson?: string;
  hasPrev?: boolean;
  hasNext?: boolean;
}

export interface NativePlayerPlayResult {
  completed: boolean;
  positionMs: number;
  durationMs: number;
  action: 'close' | 'ended' | 'next' | 'prev' | 'switch_line';
  error?: string;
}

export const NativePlayer = registerPlugin<{
  play(options: NativePlayerPlayOptions): Promise<NativePlayerPlayResult>;
}>('NativePlayer');
```

## 6. Android TV Remote & Media Key Mapping

| Remote / Keyboard Key | Controls Hidden | Controls Visible |
|---|---|---|
| `DPAD_LEFT` / `MEDIA_REWIND` | Seek `-10s` + center HUD | Navigate focused control / seek bar |
| `DPAD_RIGHT` / `MEDIA_FAST_FORWARD` | Seek `+10s` + center HUD | Navigate focused control / seek bar |
| `DPAD_CENTER` / `ENTER` / `MEDIA_PLAY_PAUSE` | Toggle Play / Pause + HUD | Activate focused control (`MEDIA_PLAY_PAUSE` always toggles) |
| `DPAD_UP` | Show overlay & focus top bar | Move focus up to top bar (`音轨` / `字幕` / `倍速` / `换线` / `上/下一集`) |
| `DPAD_DOWN` | Show playback controller | Move focus from top bar back to bottom playback bar |
| `MEDIA_NEXT` / `MEDIA_PREVIOUS` | Finish with `action: "next"` / `"prev"` (when `hasNext` / `hasPrev`) | Same |
| `BACK` | Finish cleanly with `action: "close"` & exact `positionMs` / `durationMs` | Same |
