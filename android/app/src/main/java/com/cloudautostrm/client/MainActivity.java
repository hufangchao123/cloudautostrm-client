package com.cloudautostrm.client;

import android.app.UiModeManager;
import android.content.Context;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.os.Bundle;
import android.view.KeyEvent;
import android.view.WindowManager;
import android.view.inputmethod.InputMethodManager;
import android.webkit.JavascriptInterface;
import android.webkit.WebSettings;
import android.webkit.WebView;

import androidx.activity.OnBackPressedCallback;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.core.view.WindowInsetsControllerCompat;

import com.getcapacitor.BridgeActivity;
import com.getcapacitor.WebViewListener;

/**
 * Unified Phone + Android TV Capacitor MainActivity.
 * - Registers ExternalPlayerPlugin for VidHub / mpv / VLC / MX / Nova / Kodi playback.
 * - Auto-detects Android TV / Leanback hardware and enables immersive fullscreen + keep-screen-on.
 * - Routes hardware D-Pad, Media, Menu, and Back remote keys cleanly to the WebView remote engine.
 */
public class MainActivity extends BridgeActivity {

    private boolean tvDevice = false;

    @Override
    public void onCreate(Bundle savedInstanceState) {
        tvDevice = detectAndroidTvDevice();

        // Register custom Capacitor plugins & page-load listener BEFORE super.onCreate()
        registerPlugin(ExternalPlayerPlugin.class);
        registerPlugin(NativePlayerPlugin.class);
        bridgeBuilder.addWebViewListener(new WebViewListener() {
            @Override
            public void onPageLoaded(WebView webView) {
                if (tvDevice) {
                    injectTvEnvironmentFlag(webView);
                }
            }
        });

        super.onCreate(savedInstanceState);

        configureWebViewForRemote();
        configureBackDispatcher();

        if (tvDevice) {
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            enableImmersiveTvFullscreen();
        }
    }

    @Override
    public void onResume() {
        super.onResume();
        if (tvDevice) {
            enableImmersiveTvFullscreen();
            WebView webView = getActiveWebView();
            if (webView != null) {
                webView.requestFocus();
                injectTvEnvironmentFlag(webView);
            }
        }
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus && tvDevice) {
            enableImmersiveTvFullscreen();
        }
    }

    /**
     * Maps Android TV / Bluetooth remote hardware keys cleanly into the WebView JS remote navigator.
     * Supports Xiaomi MiBox/MiTV, Sony Bravia, TCL, Nvidia Shield, Dangbei, Fire TV, and generic AOSP boxes.
     */
    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        String mappedKey = mapHardwareKeyToJs(event.getKeyCode());
        if (mappedKey != null) {
            int action = event.getAction();
            if (action == KeyEvent.ACTION_DOWN) {
                // Avoid double-firing long-hold repeat for OK/Media/Menu, allow smooth repeat for D-Pad arrows
                boolean isDirectionKey = mappedKey.startsWith("Arrow");
                if (event.getRepeatCount() == 0 || isDirectionKey) {
                    dispatchKeyToWebView(mappedKey);
                }
            }
            // Consume both ACTION_DOWN and ACTION_UP so Android native view focus doesn't escape WebView
            return true;
        }

        return super.dispatchKeyEvent(event);
    }

    private boolean detectAndroidTvDevice() {
        UiModeManager uiModeManager = (UiModeManager) getSystemService(Context.UI_MODE_SERVICE);
        if (uiModeManager != null && uiModeManager.getCurrentModeType() == Configuration.UI_MODE_TYPE_TELEVISION) {
            return true;
        }
        PackageManager pm = getPackageManager();
        if (pm != null) {
            if (pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK)) {
                return true;
            }
            if (pm.hasSystemFeature("android.hardware.type.television")) {
                return true;
            }
        }
        return false;
    }

    private WebView getActiveWebView() {
        if (getBridge() == null) {
            return null;
        }
        return getBridge().getWebView();
    }

    private void configureWebViewForRemote() {
        WebView webView = getActiveWebView();
        if (webView == null) {
            return;
        }

        WebSettings settings = webView.getSettings();
        settings.setMediaPlaybackRequiresUserGesture(false);

        if (tvDevice) {
            String currentUa = settings.getUserAgentString();
            if (currentUa != null && !currentUa.contains("CloudAutoStrmTV")) {
                settings.setUserAgentString(currentUa + " CloudAutoStrmTV AndroidTV");
            }
        }

        webView.setFocusable(true);
        webView.setFocusableInTouchMode(true);
        webView.requestFocus();
        webView.addJavascriptInterface(new TvHostJsBridge(), "CasTvHost");

        if (tvDevice) {
            webView.post(() -> injectTvEnvironmentFlag(webView));
        }
    }

    private void configureBackDispatcher() {
        getOnBackPressedDispatcher().addCallback(this, new OnBackPressedCallback(true) {
            @Override
            public void handleOnBackPressed() {
                WebView webView = getActiveWebView();
                if (webView == null) {
                    finish();
                    return;
                }
                webView.post(() -> webView.evaluateJavascript(
                    "(function(){"
                        + "if(typeof window.__casOnNativeTvKey==='function'){"
                        + "return window.__casOnNativeTvKey('GoBack')?'1':'0';"
                        + "}"
                        + "return '0';"
                        + "})()",
                    value -> {
                        if (!"\"1\"".equals(value) && !"1".equals(value)) {
                            runOnUiThread(MainActivity.this::finish);
                        }
                    }
                ));
            }
        });
    }

    private void enableImmersiveTvFullscreen() {
        WindowCompat.setDecorFitsSystemWindows(getWindow(), false);
        WindowInsetsControllerCompat controller =
            WindowCompat.getInsetsController(getWindow(), getWindow().getDecorView());
        if (controller != null) {
            controller.hide(WindowInsetsCompat.Type.systemBars());
            controller.setSystemBarsBehavior(
                WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            );
        }
    }

    private String mapHardwareKeyToJs(int keyCode) {
        switch (keyCode) {
            // Directional Pad (all Android TV / Bluetooth remotes)
            case KeyEvent.KEYCODE_DPAD_UP:
                return "ArrowUp";
            case KeyEvent.KEYCODE_DPAD_DOWN:
                return "ArrowDown";
            case KeyEvent.KEYCODE_DPAD_LEFT:
                return "ArrowLeft";
            case KeyEvent.KEYCODE_DPAD_RIGHT:
                return "ArrowRight";
            case KeyEvent.KEYCODE_DPAD_CENTER:
                return "Enter";

            // On TV hardware, Enter / Numpad Enter acts as remote OK when IME is not capturing it
            case KeyEvent.KEYCODE_ENTER:
            case KeyEvent.KEYCODE_NUMPAD_ENTER:
                return tvDevice ? "Enter" : null;

            // Dedicated TV Media Transport Keys
            case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE:
                return "MediaPlayPause";
            case KeyEvent.KEYCODE_MEDIA_PLAY:
                return "MediaPlay";
            case KeyEvent.KEYCODE_MEDIA_PAUSE:
                return "MediaPause";
            case KeyEvent.KEYCODE_MEDIA_STOP:
                return "MediaStop";
            case KeyEvent.KEYCODE_MEDIA_FAST_FORWARD:
                return "MediaFastForward";
            case KeyEvent.KEYCODE_MEDIA_REWIND:
                return "MediaRewind";
            case KeyEvent.KEYCODE_MEDIA_NEXT:
            case KeyEvent.KEYCODE_CHANNEL_UP:
                return "MediaTrackNext";
            case KeyEvent.KEYCODE_MEDIA_PREVIOUS:
            case KeyEvent.KEYCODE_CHANNEL_DOWN:
                return "MediaTrackPrevious";

            // TV Menu key -> quick Line Switcher toggle; Esc on Bluetooth/air-mouse remotes -> GoBack
            case KeyEvent.KEYCODE_MENU:
                return tvDevice ? "ContextMenu" : null;
            case KeyEvent.KEYCODE_ESCAPE:
                return tvDevice ? "GoBack" : null;

            default:
                return null;
        }
    }

    private void injectTvEnvironmentFlag(WebView webView) {
        if (webView == null) {
            return;
        }
        String script =
            "window.__CAS_ANDROID_TV__ = true;"
                + "document.documentElement.classList.add('tv-mode');"
                + "window.dispatchEvent(new CustomEvent('cas:tv-detected'));";
        webView.evaluateJavascript(script, null);
    }

    private void dispatchKeyToWebView(String keyName) {
        WebView webView = getActiveWebView();
        if (webView == null) {
            return;
        }
        String safeKey = keyName.replace("'", "");
        String script =
            "(function(){"
                + "if(typeof window.__casOnNativeTvKey==='function'){"
                + "window.__casOnNativeTvKey('" + safeKey + "');"
                + "}else{"
                + "var ev=new KeyboardEvent('keydown',{key:'" + safeKey + "',bubbles:true,cancelable:true});"
                + "(document.activeElement||window).dispatchEvent(ev);"
                + "}"
                + "})();";
        webView.post(() -> webView.evaluateJavascript(script, null));
    }

    /**
     * Minimal JS-to-Native bridge for Android TV keyboard popup and double-back clean app exit.
     */
    private final class TvHostJsBridge {
        @JavascriptInterface
        public boolean isTvDevice() {
            return tvDevice;
        }

        @JavascriptInterface
        public void showKeyboard() {
            runOnUiThread(() -> {
                WebView webView = getActiveWebView();
                if (webView == null) {
                    return;
                }
                webView.requestFocus();
                InputMethodManager imm =
                    (InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE);
                if (imm != null) {
                    imm.showSoftInput(webView, InputMethodManager.SHOW_IMPLICIT);
                }
            });
        }

        @JavascriptInterface
        public void exitApp() {
            runOnUiThread(MainActivity.this::finish);
        }
    }
}
