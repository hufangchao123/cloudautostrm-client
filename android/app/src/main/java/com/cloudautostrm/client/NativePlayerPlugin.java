package com.cloudautostrm.client;

import android.app.Activity;
import android.content.Intent;

import androidx.activity.result.ActivityResult;

import com.getcapacitor.JSArray;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.ActivityCallback;
import com.getcapacitor.annotation.CapacitorPlugin;

/**
 * Capacitor 6 bridge plugin launching the native Android / Android TV
 * Media3 + Jellyfin FFmpeg CinemaPlayerActivity and returning playback state
 * ({ completed, positionMs, durationMs, action }) back to the Vue frontend.
 */
@CapacitorPlugin(name = "NativePlayer")
public class NativePlayerPlugin extends Plugin {

    @PluginMethod
    public void play(PluginCall call) {
        String url = safeTrim(call.getString("url", ""));
        if (!url.startsWith("http://") && !url.startsWith("https://")) {
            call.reject("播放地址无效，无法启动原生播放器");
            return;
        }

        Activity hostActivity = getActivity();
        if (hostActivity == null) {
            call.reject("当前页面尚未就绪，无法启动原生播放器");
            return;
        }

        String title = safeTrim(call.getString("title", "CloudAutoStrm"));
        String subtitle = safeTrim(call.getString("subtitle", ""));
        String authToken = safeTrim(call.getString("authToken", ""));
        String userAgent = safeTrim(call.getString("userAgent", ""));
        long resumeMs = Math.max(0L, readLongParam(call, "resumeMs", 0L));
        boolean hasPrev = Boolean.TRUE.equals(call.getBoolean("hasPrev", false));
        boolean hasNext = Boolean.TRUE.equals(call.getBoolean("hasNext", false));

        // Accept either serialized `subtitlesJson` string or structured `subtitles` JS array
        String subtitlesJson = safeTrim(call.getString("subtitlesJson", ""));
        if (subtitlesJson.isEmpty()) {
            JSArray subtitlesArray = call.getArray("subtitles");
            if (subtitlesArray != null && subtitlesArray.length() > 0) {
                subtitlesJson = subtitlesArray.toString();
            }
        }

        Intent intent = new Intent(hostActivity, CinemaPlayerActivity.class);
        intent.putExtra(CinemaPlayerActivity.EXTRA_URL, url);
        intent.putExtra(CinemaPlayerActivity.EXTRA_TITLE, title.isEmpty() ? "CloudAutoStrm" : title);
        intent.putExtra(CinemaPlayerActivity.EXTRA_SUBTITLE, subtitle);
        intent.putExtra(CinemaPlayerActivity.EXTRA_RESUME_MS, resumeMs);
        intent.putExtra(CinemaPlayerActivity.EXTRA_AUTH_TOKEN, authToken);
        intent.putExtra(CinemaPlayerActivity.EXTRA_USER_AGENT, userAgent);
        intent.putExtra(CinemaPlayerActivity.EXTRA_SUBTITLES_JSON, subtitlesJson);
        intent.putExtra(CinemaPlayerActivity.EXTRA_HAS_PREV, hasPrev);
        intent.putExtra(CinemaPlayerActivity.EXTRA_HAS_NEXT, hasNext);

        startActivityForResult(call, intent, "handleCinemaPlayerResult");
    }

    @ActivityCallback
    private void handleCinemaPlayerResult(PluginCall call, ActivityResult result) {
        if (call == null) {
            return;
        }

        Intent data = result != null ? result.getData() : null;
        boolean completed = false;
        long positionMs = 0L;
        long durationMs = 0L;
        String action = CinemaPlayerActivity.ACTION_CLOSE;
        String error = null;

        if (data != null) {
            completed = data.getBooleanExtra(CinemaPlayerActivity.RESULT_COMPLETED, false);
            positionMs = Math.max(0L, data.getLongExtra(CinemaPlayerActivity.RESULT_POSITION_MS, 0L));
            durationMs = Math.max(0L, data.getLongExtra(CinemaPlayerActivity.RESULT_DURATION_MS, 0L));
            String returnedAction = data.getStringExtra(CinemaPlayerActivity.RESULT_ACTION);
            if (returnedAction != null && !returnedAction.trim().isEmpty()) {
                action = returnedAction.trim();
            }
            error = data.getStringExtra(CinemaPlayerActivity.RESULT_ERROR);
        }

        JSObject ret = new JSObject();
        ret.put("completed", completed);
        ret.put("positionMs", positionMs);
        ret.put("durationMs", durationMs);
        ret.put("action", action);
        if (error != null && !error.isEmpty()) {
            ret.put("error", error);
        }
        call.resolve(ret);
    }

    /**
     * Reads a numeric JS parameter safely as long.
     * Note: Capacitor PluginCall.getLong() only matches boxed Long and returns defaultValue
     * for JSON integers (boxed Integer) or floats (Double), so we normalize via Number here.
     */
    private static long readLongParam(PluginCall call, String key, long defaultValue) {
        Object raw = call.getData().opt(key);
        if (raw instanceof Number) {
            return ((Number) raw).longValue();
        }
        if (raw instanceof String) {
            try {
                return Long.parseLong(((String) raw).trim());
            } catch (NumberFormatException ignored) {
                return defaultValue;
            }
        }
        return defaultValue;
    }

    private static String safeTrim(String value) {
        return value == null ? "" : value.trim();
    }
}
