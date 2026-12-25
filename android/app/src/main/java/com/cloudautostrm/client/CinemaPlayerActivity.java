package com.cloudautostrm.client;

import android.app.Activity;
import android.app.Dialog;
import android.app.UiModeManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.StateListDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.TypedValue;
import android.view.KeyEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import androidx.activity.OnBackPressedCallback;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.appcompat.app.AppCompatActivity;
import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.core.view.WindowInsetsControllerCompat;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.Player;
import androidx.media3.common.TrackSelectionParameters;
import androidx.media3.common.Tracks;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.DefaultDataSource;
import androidx.media3.datasource.DefaultHttpDataSource;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory;
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector;
import androidx.media3.extractor.DefaultExtractorsFactory;
import androidx.media3.ui.CaptionStyleCompat;
import androidx.media3.ui.PlayerView;
import androidx.media3.ui.SubtitleView;
import androidx.media3.ui.TrackSelectionDialogBuilder;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/**
 * Native Full-Format Cinema Player Activity for Android Phone and Android TV.
 *
 * Powered by AndroidX Media3 ExoPlayer + Jellyfin FFmpeg extension decoder
 * (TrueHD Atmos, DTS, AC3, E-AC3, FLAC, 4K HEVC 10-bit / HDR / DV, MKV, HLS,
 * Emby external WebVTT/SRT/ASS subtitles, and HTTP 302 cross-protocol redirects).
 */
@OptIn(markerClass = UnstableApi.class)
public class CinemaPlayerActivity extends AppCompatActivity {

    public static final String EXTRA_URL = "url";
    public static final String EXTRA_TITLE = "title";
    public static final String EXTRA_SUBTITLE = "subtitle";
    public static final String EXTRA_RESUME_MS = "resumeMs";
    public static final String EXTRA_AUTH_TOKEN = "authToken";
    public static final String EXTRA_USER_AGENT = "userAgent";
    public static final String EXTRA_SUBTITLES_JSON = "subtitlesJson";
    public static final String EXTRA_HAS_PREV = "hasPrev";
    public static final String EXTRA_HAS_NEXT = "hasNext";

    public static final String RESULT_COMPLETED = "completed";
    public static final String RESULT_POSITION_MS = "positionMs";
    public static final String RESULT_DURATION_MS = "durationMs";
    public static final String RESULT_ACTION = "action";
    public static final String RESULT_ERROR = "error";

    public static final String ACTION_CLOSE = "close";
    public static final String ACTION_ENDED = "ended";
    public static final String ACTION_NEXT = "next";
    public static final String ACTION_PREV = "prev";
    public static final String ACTION_SWITCH_LINE = "switch_line";

    private static final String STATE_POSITION_MS = "state_position_ms";
    private static final String STATE_DURATION_MS = "state_duration_ms";
    private static final String STATE_PLAY_WHEN_READY = "state_play_when_ready";
    private static final String STATE_SPEED_INDEX = "state_speed_index";

    private static final String DEFAULT_USER_AGENT = "CloudAutoStrm/1.0 (Linux; Android)";
    private static final long SEEK_STEP_MS = 10_000L;
    private static final long HUD_AUTO_HIDE_MS = 1_600L;
    private static final float[] SPEED_STEPS = new float[] { 1.0f, 1.25f, 1.5f, 2.0f };
    private static final String[] SPEED_LABELS = new String[] { "1x", "1.25x", "1.5x", "2x" };

    private PlayerView playerView;
    private LinearLayout topBar;
    private TextView btnBack;
    private TextView tvTitle;
    private TextView tvSubtitleBadge;
    private TextView btnPrevEpisode;
    private TextView btnNextEpisode;
    private TextView btnAudioTrack;
    private TextView btnSubtitleTrack;
    private TextView btnSpeed;
    private TextView btnSwitchLine;
    private TextView tvCenterHud;
    private LinearLayout errorOverlay;
    private TextView tvErrorDetail;
    private TextView btnErrorRetry;
    private TextView btnErrorSwitchLine;
    private TextView btnErrorClose;

    @Nullable
    private ExoPlayer player;
    @Nullable
    private Dialog activeTrackDialog;

    private String mediaUrl = "";
    private String mediaTitle = "CloudAutoStrm";
    private String lineSubtitle = "";
    private String authToken = "";
    private String userAgent = DEFAULT_USER_AGENT;
    private String subtitlesJson = "";
    private boolean hasPrev = false;
    private boolean hasNext = false;

    private long lastKnownPositionMs = 0L;
    private long lastKnownDurationMs = 0L;
    private boolean playWhenReady = true;
    private int speedIndex = 0;
    private boolean resultDispatched = false;
    @Nullable
    private String lastErrorMessage = null;

    private final Handler hudHandler = new Handler(Looper.getMainLooper());
    private final Runnable hideHudRunnable = () -> {
        if (tvCenterHud != null) {
            tvCenterHud.animate()
                .alpha(0f)
                .setDuration(180L)
                .withEndAction(() -> tvCenterHud.setVisibility(View.GONE))
                .start();
        }
    };

    private final Player.Listener playerListener = new Player.Listener() {
        @Override
        public void onPlaybackStateChanged(int playbackState) {
            snapshotProgress();
            if (playbackState == Player.STATE_READY) {
                hideErrorOverlay();
            } else if (playbackState == Player.STATE_ENDED) {
                if (lastKnownDurationMs > 0L) {
                    lastKnownPositionMs = lastKnownDurationMs;
                }
                finishWithAction(ACTION_ENDED, true);
            }
        }

        @Override
        public void onPlayerError(@NonNull PlaybackException error) {
            snapshotProgress();
            lastErrorMessage = buildFriendlyErrorMessage(error);
            showErrorOverlay(lastErrorMessage);
        }
    };

    @Override
    protected void onCreate(@Nullable Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        configureWindow();
        setContentView(R.layout.activity_cinema_player);

        readIntentParams(savedInstanceState);
        bindViews();
        applyObsidianGoldStyling();
        configureCutoutInsets();
        bindClickHandlers();
        configureBackHandler();

        if (mediaUrl.isEmpty()) {
            lastErrorMessage = "播放地址无效，无法打开播放器";
            finishWithAction(ACTION_CLOSE, false);
        }
    }

    private void configureWindow() {
        Window window = getWindow();
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        window.setBackgroundDrawableResource(android.R.color.black);

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            WindowManager.LayoutParams lp = window.getAttributes();
            lp.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
            window.setAttributes(lp);
        }

        if (!isTelevisionDevice()) {
            setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE);
        }

        WindowCompat.setDecorFitsSystemWindows(window, false);
        enterImmersiveMode();
    }

    private boolean isTelevisionDevice() {
        UiModeManager uiModeManager = (UiModeManager) getSystemService(Context.UI_MODE_SERVICE);
        if (uiModeManager != null
            && uiModeManager.getCurrentModeType() == Configuration.UI_MODE_TYPE_TELEVISION) {
            return true;
        }
        return getPackageManager().hasSystemFeature(PackageManager.FEATURE_LEANBACK);
    }

    private void enterImmersiveMode() {
        Window window = getWindow();
        if (window == null) {
            return;
        }
        WindowInsetsControllerCompat controller =
            WindowCompat.getInsetsController(window, window.getDecorView());
        if (controller != null) {
            controller.setSystemBarsBehavior(
                WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            );
            controller.hide(WindowInsetsCompat.Type.systemBars());
        }
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) {
            enterImmersiveMode();
        }
    }

    private void readIntentParams(@Nullable Bundle savedInstanceState) {
        Intent intent = getIntent();
        if (intent != null) {
            mediaUrl = safeTrim(intent.getStringExtra(EXTRA_URL));
            String title = safeTrim(intent.getStringExtra(EXTRA_TITLE));
            if (!title.isEmpty()) {
                mediaTitle = title;
            }
            lineSubtitle = safeTrim(intent.getStringExtra(EXTRA_SUBTITLE));
            authToken = safeTrim(intent.getStringExtra(EXTRA_AUTH_TOKEN));
            String ua = safeTrim(intent.getStringExtra(EXTRA_USER_AGENT));
            if (!ua.isEmpty()) {
                userAgent = ua;
            }
            subtitlesJson = safeTrim(intent.getStringExtra(EXTRA_SUBTITLES_JSON));
            hasPrev = intent.getBooleanExtra(EXTRA_HAS_PREV, false);
            hasNext = intent.getBooleanExtra(EXTRA_HAS_NEXT, false);
            lastKnownPositionMs = Math.max(0L, intent.getLongExtra(EXTRA_RESUME_MS, 0L));
        }

        if (savedInstanceState != null) {
            lastKnownPositionMs = Math.max(
                0L,
                savedInstanceState.getLong(STATE_POSITION_MS, lastKnownPositionMs)
            );
            lastKnownDurationMs = Math.max(
                0L,
                savedInstanceState.getLong(STATE_DURATION_MS, lastKnownDurationMs)
            );
            playWhenReady = savedInstanceState.getBoolean(STATE_PLAY_WHEN_READY, true);
            int savedSpeedIdx = savedInstanceState.getInt(STATE_SPEED_INDEX, 0);
            if (savedSpeedIdx >= 0 && savedSpeedIdx < SPEED_STEPS.length) {
                speedIndex = savedSpeedIdx;
            }
        }
    }

    private void bindViews() {
        playerView = findViewById(R.id.player_view);
        topBar = findViewById(R.id.cinema_top_bar);
        btnBack = findViewById(R.id.btn_back);
        tvTitle = findViewById(R.id.tv_title);
        tvSubtitleBadge = findViewById(R.id.tv_subtitle_badge);
        btnPrevEpisode = findViewById(R.id.btn_prev_episode);
        btnNextEpisode = findViewById(R.id.btn_next_episode);
        btnAudioTrack = findViewById(R.id.btn_audio_track);
        btnSubtitleTrack = findViewById(R.id.btn_subtitle_track);
        btnSpeed = findViewById(R.id.btn_speed);
        btnSwitchLine = findViewById(R.id.btn_switch_line);
        tvCenterHud = findViewById(R.id.tv_center_hud);
        errorOverlay = findViewById(R.id.error_overlay);
        tvErrorDetail = findViewById(R.id.tv_error_detail);
        btnErrorRetry = findViewById(R.id.btn_error_retry);
        btnErrorSwitchLine = findViewById(R.id.btn_error_switch_line);
        btnErrorClose = findViewById(R.id.btn_error_close);

        tvTitle.setText(mediaTitle);
        if (!lineSubtitle.isEmpty()) {
            tvSubtitleBadge.setText(lineSubtitle);
            tvSubtitleBadge.setVisibility(View.VISIBLE);
        } else {
            tvSubtitleBadge.setVisibility(View.GONE);
        }

        btnPrevEpisode.setVisibility(hasPrev ? View.VISIBLE : View.GONE);
        btnNextEpisode.setVisibility(hasNext ? View.VISIBLE : View.GONE);
        btnSpeed.setText(SPEED_LABELS[speedIndex]);

        SubtitleView subtitleView = playerView.getSubtitleView();
        if (subtitleView != null) {
            CaptionStyleCompat cinemaStyle = new CaptionStyleCompat(
                Color.parseColor("#F5F7FA"),
                Color.TRANSPARENT,
                Color.TRANSPARENT,
                CaptionStyleCompat.EDGE_TYPE_DROP_SHADOW,
                Color.parseColor("#CC000000"),
                Typeface.SANS_SERIF
            );
            subtitleView.setStyle(cinemaStyle);
            subtitleView.setApplyEmbeddedStyles(true);
            subtitleView.setApplyEmbeddedFontSizes(true);
            subtitleView.setFractionalTextSize(SubtitleView.DEFAULT_TEXT_SIZE_FRACTION * 1.05f);
        }

        playerView.setControllerVisibilityListener(
            (PlayerView.ControllerVisibilityListener) visibility -> {
                if (errorOverlay.getVisibility() == View.VISIBLE) {
                    topBar.setVisibility(View.VISIBLE);
                    topBar.setAlpha(1f);
                    return;
                }
                if (visibility == View.VISIBLE) {
                    topBar.animate().cancel();
                    topBar.setVisibility(View.VISIBLE);
                    topBar.animate().alpha(1f).setDuration(160L).start();
                } else {
                    topBar.animate().cancel();
                    topBar.animate()
                        .alpha(0f)
                        .setDuration(180L)
                        .withEndAction(() -> topBar.setVisibility(View.GONE))
                        .start();
                }
            }
        );
    }

    private void applyObsidianGoldStyling() {
        GradientDrawable topScrim = new GradientDrawable(
            GradientDrawable.Orientation.TOP_BOTTOM,
            new int[] {
                Color.parseColor("#E6050608"),
                Color.parseColor("#99050608"),
                Color.TRANSPARENT
            }
        );
        topBar.setBackground(topScrim);

        GradientDrawable badgeBg = new GradientDrawable();
        badgeBg.setCornerRadius(dpToPx(6));
        badgeBg.setColor(Color.parseColor("#29E5B869"));
        badgeBg.setStroke(dpToPx(1), Color.parseColor("#59E5B869"));
        tvSubtitleBadge.setBackground(badgeBg);

        btnBack.setBackground(createPillSelector(false));
        btnPrevEpisode.setBackground(createPillSelector(false));
        btnNextEpisode.setBackground(createPillSelector(false));
        btnAudioTrack.setBackground(createPillSelector(false));
        btnSubtitleTrack.setBackground(createPillSelector(false));
        btnSpeed.setBackground(createPillSelector(false));
        btnSwitchLine.setBackground(createPillSelector(true));

        GradientDrawable hudBg = new GradientDrawable();
        hudBg.setCornerRadius(dpToPx(14));
        hudBg.setColor(Color.parseColor("#D90A0C10"));
        hudBg.setStroke(dpToPx(1), Color.parseColor("#66E5B869"));
        tvCenterHud.setBackground(hudBg);

        GradientDrawable cardBg = new GradientDrawable();
        cardBg.setCornerRadius(dpToPx(18));
        cardBg.setColor(Color.parseColor("#F00A0C10"));
        cardBg.setStroke(dpToPx(1), Color.parseColor("#4DE5B869"));
        errorOverlay.setBackground(cardBg);

        btnErrorRetry.setBackground(createPillSelector(true));
        btnErrorSwitchLine.setBackground(createPillSelector(false));
        btnErrorClose.setBackground(createPillSelector(false));
    }

    private Drawable createPillSelector(boolean goldAccent) {
        int radius = dpToPx(10);

        GradientDrawable focused = new GradientDrawable();
        focused.setCornerRadius(radius);
        focused.setColor(Color.parseColor("#3DE5B869"));
        focused.setStroke(dpToPx(2), Color.parseColor("#E5B869"));

        GradientDrawable pressed = new GradientDrawable();
        pressed.setCornerRadius(radius);
        pressed.setColor(Color.parseColor("#55E5B869"));
        pressed.setStroke(dpToPx(2), Color.parseColor("#F3D396"));

        GradientDrawable normal = new GradientDrawable();
        normal.setCornerRadius(radius);
        if (goldAccent) {
            normal.setColor(Color.parseColor("#24E5B869"));
            normal.setStroke(dpToPx(1), Color.parseColor("#73E5B869"));
        } else {
            normal.setColor(Color.parseColor("#9912151C"));
            normal.setStroke(dpToPx(1), Color.parseColor("#2EFFFFFF"));
        }

        StateListDrawable states = new StateListDrawable();
        states.addState(new int[] { android.R.attr.state_pressed }, pressed);
        states.addState(new int[] { android.R.attr.state_focused }, focused);
        states.addState(new int[] {}, normal);
        return states;
    }

    private int dpToPx(int dp) {
        return Math.round(
            TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_DIP,
                dp,
                getResources().getDisplayMetrics()
            )
        );
    }

    private void configureCutoutInsets() {
        final int baseStart = topBar.getPaddingStart();
        final int baseTop = topBar.getPaddingTop();
        final int baseEnd = topBar.getPaddingEnd();
        final int baseBottom = topBar.getPaddingBottom();

        ViewCompat.setOnApplyWindowInsetsListener(topBar, (v, insets) -> {
            Insets cutout = insets.getInsets(WindowInsetsCompat.Type.displayCutout());
            v.setPaddingRelative(
                baseStart + cutout.left,
                baseTop + cutout.top,
                baseEnd + cutout.right,
                baseBottom
            );
            return insets;
        });
        ViewCompat.requestApplyInsets(topBar);
    }

    private void bindClickHandlers() {
        btnBack.setOnClickListener(v -> finishWithAction(ACTION_CLOSE, false));
        btnPrevEpisode.setOnClickListener(v -> finishWithAction(ACTION_PREV, false));
        btnNextEpisode.setOnClickListener(v -> finishWithAction(ACTION_NEXT, false));
        btnAudioTrack.setOnClickListener(v -> showTrackPicker(C.TRACK_TYPE_AUDIO, "选择音轨", false));
        btnSubtitleTrack.setOnClickListener(v -> showTrackPicker(C.TRACK_TYPE_TEXT, "选择字幕", true));
        btnSpeed.setOnClickListener(v -> cyclePlaybackSpeed());
        btnSwitchLine.setOnClickListener(v -> finishWithAction(ACTION_SWITCH_LINE, false));

        btnErrorRetry.setOnClickListener(v -> retryPlayback());
        btnErrorSwitchLine.setOnClickListener(v -> finishWithAction(ACTION_SWITCH_LINE, false));
        btnErrorClose.setOnClickListener(v -> finishWithAction(ACTION_CLOSE, false));
    }

    private void configureBackHandler() {
        getOnBackPressedDispatcher().addCallback(this, new OnBackPressedCallback(true) {
            @Override
            public void handleOnBackPressed() {
                finishWithAction(ACTION_CLOSE, false);
            }
        });
    }

    @Override
    protected void onStart() {
        super.onStart();
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N || player == null) {
            initializePlayer();
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        enterImmersiveMode();
        if (player == null) {
            initializePlayer();
        }
        if (playerView != null) {
            playerView.onResume();
        }
    }

    @Override
    protected void onPause() {
        super.onPause();
        snapshotProgress();
        if (playerView != null) {
            playerView.onPause();
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
            releasePlayer();
        } else if (player != null) {
            playWhenReady = player.getPlayWhenReady();
            player.pause();
        }
    }

    @Override
    protected void onStop() {
        super.onStop();
        snapshotProgress();
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            releasePlayer();
        }
    }

    @Override
    protected void onDestroy() {
        hudHandler.removeCallbacksAndMessages(null);
        dismissTrackDialog();
        releasePlayer();
        super.onDestroy();
    }

    @Override
    protected void onSaveInstanceState(@NonNull Bundle outState) {
        super.onSaveInstanceState(outState);
        snapshotProgress();
        outState.putLong(STATE_POSITION_MS, lastKnownPositionMs);
        outState.putLong(STATE_DURATION_MS, lastKnownDurationMs);
        outState.putBoolean(STATE_PLAY_WHEN_READY, playWhenReady);
        outState.putInt(STATE_SPEED_INDEX, speedIndex);
    }

    private void initializePlayer() {
        if (player != null || mediaUrl.isEmpty()) {
            return;
        }

        DefaultRenderersFactory renderersFactory = new DefaultRenderersFactory(this)
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_PREFER)
            .setEnableDecoderFallback(true);

        DefaultHttpDataSource.Factory httpDataSourceFactory = new DefaultHttpDataSource.Factory()
            .setUserAgent(userAgent)
            .setConnectTimeoutMs(15_000)
            .setReadTimeoutMs(30_000)
            .setAllowCrossProtocolRedirects(true);

        if (!authToken.isEmpty()) {
            Map<String, String> headers = new HashMap<>();
            headers.put("X-Emby-Token", authToken);
            httpDataSourceFactory.setDefaultRequestProperties(headers);
        }

        DefaultDataSource.Factory dataSourceFactory =
            new DefaultDataSource.Factory(this, httpDataSourceFactory);
        DefaultMediaSourceFactory mediaSourceFactory =
            new DefaultMediaSourceFactory(dataSourceFactory, new DefaultExtractorsFactory());

        DefaultTrackSelector trackSelector = new DefaultTrackSelector(this);

        AudioAttributes audioAttributes = new AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
            .build();

        player = new ExoPlayer.Builder(this, renderersFactory)
            .setMediaSourceFactory(mediaSourceFactory)
            .setTrackSelector(trackSelector)
            .setAudioAttributes(audioAttributes, true)
            .setHandleAudioBecomingNoisy(true)
            .setSeekBackIncrementMs(SEEK_STEP_MS)
            .setSeekForwardIncrementMs(SEEK_STEP_MS)
            .build();

        player.addListener(playerListener);
        playerView.setPlayer(player);

        MediaItem mediaItem = buildMediaItem();
        player.setMediaItem(mediaItem);
        player.setPlaybackParameters(new PlaybackParameters(SPEED_STEPS[speedIndex]));
        if (lastKnownPositionMs > 0L) {
            player.seekTo(lastKnownPositionMs);
        }
        player.setPlayWhenReady(playWhenReady);
        player.prepare();
    }

    private MediaItem buildMediaItem() {
        MediaItem.Builder itemBuilder = new MediaItem.Builder()
            .setUri(Uri.parse(mediaUrl));

        List<MediaItem.SubtitleConfiguration> subtitleConfigs = parseSubtitlesJson(subtitlesJson);
        if (!subtitleConfigs.isEmpty()) {
            itemBuilder.setSubtitleConfigurations(subtitleConfigs);
        }

        return itemBuilder.build();
    }

    private List<MediaItem.SubtitleConfiguration> parseSubtitlesJson(String rawJson) {
        List<MediaItem.SubtitleConfiguration> list = new ArrayList<>();
        if (rawJson == null || rawJson.isEmpty()) {
            return list;
        }
        try {
            JSONArray array = new JSONArray(rawJson);
            for (int i = 0; i < array.length(); i++) {
                JSONObject item = array.optJSONObject(i);
                if (item == null) {
                    continue;
                }
                String subUrl = safeTrim(item.optString("url", ""));
                if (subUrl.isEmpty()) {
                    continue;
                }
                String label = safeTrim(item.optString("label", ""));
                String language = safeTrim(item.optString("language", ""));
                String mimeType = resolveSubtitleMimeType(
                    safeTrim(item.optString("mimeType", "")),
                    subUrl
                );
                boolean isDefault = item.optBoolean("isDefault", false)
                    || item.optBoolean("default", false);

                MediaItem.SubtitleConfiguration.Builder subBuilder =
                    new MediaItem.SubtitleConfiguration.Builder(Uri.parse(subUrl))
                        .setMimeType(mimeType);
                if (!language.isEmpty()) {
                    subBuilder.setLanguage(language);
                }
                if (!label.isEmpty()) {
                    subBuilder.setLabel(label);
                }
                if (isDefault) {
                    subBuilder.setSelectionFlags(C.SELECTION_FLAG_DEFAULT);
                }
                list.add(subBuilder.build());
            }
        } catch (Exception ignored) {
            // Malformed subtitle JSON should never block video playback
        }
        return list;
    }

    private String resolveSubtitleMimeType(String explicitMime, String url) {
        if (!explicitMime.isEmpty()) {
            String normalized = explicitMime.toLowerCase(Locale.ROOT);
            if ("vtt".equals(normalized) || "webvtt".equals(normalized)) {
                return MimeTypes.TEXT_VTT;
            }
            if ("srt".equals(normalized) || "subrip".equals(normalized)) {
                return MimeTypes.APPLICATION_SUBRIP;
            }
            if ("ass".equals(normalized) || "ssa".equals(normalized)) {
                return MimeTypes.TEXT_SSA;
            }
            if ("ttml".equals(normalized) || "dfxp".equals(normalized)) {
                return MimeTypes.APPLICATION_TTML;
            }
            return explicitMime;
        }

        String path = url.toLowerCase(Locale.ROOT);
        int queryIdx = path.indexOf('?');
        if (queryIdx >= 0) {
            path = path.substring(0, queryIdx);
        }
        if (path.endsWith(".srt")) {
            return MimeTypes.APPLICATION_SUBRIP;
        }
        if (path.endsWith(".ass") || path.endsWith(".ssa")) {
            return MimeTypes.TEXT_SSA;
        }
        if (path.endsWith(".ttml") || path.endsWith(".dfxp") || path.endsWith(".xml")) {
            return MimeTypes.APPLICATION_TTML;
        }
        return MimeTypes.TEXT_VTT;
    }

    private void releasePlayer() {
        if (player != null) {
            snapshotProgress();
            playWhenReady = player.getPlayWhenReady();
            player.removeListener(playerListener);
            playerView.setPlayer(null);
            player.release();
            player = null;
        }
    }

    private void snapshotProgress() {
        if (player == null) {
            return;
        }
        long pos = player.getCurrentPosition();
        if (pos >= 0L) {
            lastKnownPositionMs = pos;
        }
        long dur = player.getDuration();
        if (dur != C.TIME_UNSET && dur > 0L) {
            lastKnownDurationMs = dur;
        }
    }

    private void showTrackPicker(@C.TrackType int trackType, String dialogTitle, boolean allowDisable) {
        if (player == null) {
            return;
        }

        Tracks tracks = player.getCurrentTracks();
        boolean hasAnyTracks = false;
        for (Tracks.Group group : tracks.getGroups()) {
            if (group.getType() == trackType && group.length > 0) {
                hasAnyTracks = true;
                break;
            }
        }
        if (!hasAnyTracks) {
            String emptyMsg = trackType == C.TRACK_TYPE_TEXT
                ? "当前影片暂无可选字幕"
                : "当前影片暂无可切换的音轨";
            Toast.makeText(this, emptyMsg, Toast.LENGTH_SHORT).show();
            return;
        }

        dismissTrackDialog();
        TrackSelectionParameters params = player.getTrackSelectionParameters();
        boolean currentlyDisabled = params.disabledTrackTypes.contains(trackType);

        TrackSelectionDialogBuilder builder =
            new TrackSelectionDialogBuilder(this, dialogTitle, player, trackType)
                .setTheme(androidx.appcompat.R.style.Theme_AppCompat_Dialog_Alert)
                .setAllowAdaptiveSelections(false)
                .setAllowMultipleOverrides(false)
                .setShowDisableOption(allowDisable)
                .setIsDisabled(currentlyDisabled);

        activeTrackDialog = builder.build();
        activeTrackDialog.setOnDismissListener(dialog -> enterImmersiveMode());
        activeTrackDialog.show();
    }

    private void dismissTrackDialog() {
        if (activeTrackDialog != null) {
            try {
                if (activeTrackDialog.isShowing()) {
                    activeTrackDialog.dismiss();
                }
            } catch (Exception ignored) {
                // Ignore window detach race
            }
            activeTrackDialog = null;
        }
    }

    private void cyclePlaybackSpeed() {
        speedIndex = (speedIndex + 1) % SPEED_STEPS.length;
        float speed = SPEED_STEPS[speedIndex];
        String label = SPEED_LABELS[speedIndex];
        btnSpeed.setText(label);
        if (player != null) {
            player.setPlaybackParameters(new PlaybackParameters(speed));
        }
        showCenterHud("倍速 " + label);
    }

    private void togglePlayPause() {
        if (player == null) {
            return;
        }
        if (player.isPlaying()) {
            player.pause();
            showCenterHud("已暂停");
        } else {
            player.play();
            showCenterHud("继续播放");
        }
    }

    private void seekBy(long deltaMs) {
        if (player == null) {
            return;
        }
        long current = Math.max(0L, player.getCurrentPosition());
        long duration = player.getDuration();
        long target = current + deltaMs;
        if (target < 0L) {
            target = 0L;
        }
        if (duration != C.TIME_UNSET && duration > 0L && target > duration) {
            target = duration;
        }
        player.seekTo(target);
        lastKnownPositionMs = target;

        String prefix = deltaMs >= 0L ? "+10 秒" : "-10 秒";
        if (duration != C.TIME_UNSET && duration > 0L) {
            showCenterHud(prefix + "   " + formatTimeMs(target) + " / " + formatTimeMs(duration));
        } else {
            showCenterHud(prefix + "   " + formatTimeMs(target));
        }
    }

    private void showCenterHud(String text) {
        hudHandler.removeCallbacks(hideHudRunnable);
        tvCenterHud.animate().cancel();
        tvCenterHud.setText(text);
        tvCenterHud.setAlpha(1f);
        tvCenterHud.setVisibility(View.VISIBLE);
        hudHandler.postDelayed(hideHudRunnable, HUD_AUTO_HIDE_MS);
    }

    private void retryPlayback() {
        hideErrorOverlay();
        lastErrorMessage = null;
        if (player != null) {
            if (lastKnownPositionMs > 0L) {
                player.seekTo(lastKnownPositionMs);
            }
            player.prepare();
            player.play();
        } else {
            playWhenReady = true;
            initializePlayer();
        }
    }

    private void showErrorOverlay(String message) {
        tvErrorDetail.setText(message);
        errorOverlay.setVisibility(View.VISIBLE);
        topBar.setVisibility(View.VISIBLE);
        topBar.setAlpha(1f);
        btnErrorRetry.requestFocus();
    }

    private void hideErrorOverlay() {
        if (errorOverlay.getVisibility() != View.GONE) {
            errorOverlay.setVisibility(View.GONE);
        }
    }

    private String buildFriendlyErrorMessage(PlaybackException error) {
        int code = error.errorCode;
        if (code == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED
            || code == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT) {
            return "当前线路连接超时或网络波动，建议重试播放或切换其他线路。";
        }
        if (code == PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS
            || code == PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND) {
            return "影片地址暂时无法访问或播放链接已失效，请尝试切换线路重新加载。";
        }
        if (code == PlaybackException.ERROR_CODE_DECODER_INIT_FAILED
            || code == PlaybackException.ERROR_CODE_DECODING_FAILED
            || code == PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED) {
            return "当前设备硬件解码器暂不支持此视频规格，可重试或切换其他线路。";
        }
        return "影片加载失败，可能是网络波动或片源响应超时，可尝试重试播放或切换线路。";
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        int keyCode = event.getKeyCode();
        int action = event.getAction();

        // Global media remote keys (works on both Phone headsets and Android TV remotes)
        if (keyCode == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE) {
            if (action == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
                togglePlayPause();
                playerView.showController();
            }
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_MEDIA_PLAY) {
            if (action == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0 && player != null) {
                player.play();
                showCenterHud("继续播放");
                playerView.showController();
            }
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_MEDIA_PAUSE) {
            if (action == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0 && player != null) {
                player.pause();
                showCenterHud("已暂停");
                playerView.showController();
            }
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_MEDIA_NEXT) {
            if (action == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
                if (hasNext) {
                    finishWithAction(ACTION_NEXT, false);
                } else {
                    showCenterHud("已是最后一集");
                }
            }
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_MEDIA_PREVIOUS) {
            if (action == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
                if (hasPrev) {
                    finishWithAction(ACTION_PREV, false);
                } else {
                    showCenterHud("已是第一集");
                }
            }
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_MEDIA_REWIND) {
            if (action == KeyEvent.ACTION_DOWN) {
                seekBy(-SEEK_STEP_MS);
            }
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_MEDIA_FAST_FORWARD) {
            if (action == KeyEvent.ACTION_DOWN) {
                seekBy(SEEK_STEP_MS);
            }
            return true;
        }

        // Let standard focus navigation operate the error overlay
        if (errorOverlay.getVisibility() == View.VISIBLE) {
            return super.dispatchKeyEvent(event);
        }

        boolean controllerVisible = playerView != null && playerView.isControllerFullyVisible();

        if (!controllerVisible) {
            if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT) {
                if (action == KeyEvent.ACTION_DOWN) {
                    seekBy(-SEEK_STEP_MS);
                }
                return true;
            }
            if (keyCode == KeyEvent.KEYCODE_DPAD_RIGHT) {
                if (action == KeyEvent.ACTION_DOWN) {
                    seekBy(SEEK_STEP_MS);
                }
                return true;
            }
            if (keyCode == KeyEvent.KEYCODE_DPAD_CENTER
                || keyCode == KeyEvent.KEYCODE_ENTER
                || keyCode == KeyEvent.KEYCODE_SPACE) {
                if (action == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
                    togglePlayPause();
                    playerView.showController();
                }
                return true;
            }
            if (keyCode == KeyEvent.KEYCODE_DPAD_UP) {
                if (action == KeyEvent.ACTION_DOWN) {
                    playerView.showController();
                    focusTopBar();
                }
                return true;
            }
            if (keyCode == KeyEvent.KEYCODE_DPAD_DOWN) {
                if (action == KeyEvent.ACTION_DOWN) {
                    playerView.showController();
                }
                return true;
            }
        } else {
            // Controller is visible: keep auto-hide alive while navigating top bar with D-Pad
            if (action == KeyEvent.ACTION_DOWN && topBar.hasFocus()) {
                playerView.showController();
            }
            if (keyCode == KeyEvent.KEYCODE_DPAD_UP && !topBar.hasFocus()) {
                if (action == KeyEvent.ACTION_DOWN) {
                    focusTopBar();
                }
                return true;
            }
            if (keyCode == KeyEvent.KEYCODE_DPAD_DOWN && topBar.hasFocus()) {
                if (action == KeyEvent.ACTION_DOWN) {
                    playerView.requestFocus();
                }
                return true;
            }
            if (keyCode == KeyEvent.KEYCODE_SPACE && !topBar.hasFocus()) {
                if (action == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
                    togglePlayPause();
                }
                return true;
            }
        }

        return super.dispatchKeyEvent(event);
    }

    private void focusTopBar() {
        topBar.setVisibility(View.VISIBLE);
        topBar.setAlpha(1f);
        if (btnSwitchLine.getVisibility() == View.VISIBLE) {
            btnSwitchLine.requestFocus();
        } else {
            btnBack.requestFocus();
        }
    }

    private void finishWithAction(String action, boolean completed) {
        if (resultDispatched) {
            return;
        }
        resultDispatched = true;
        snapshotProgress();

        Intent data = new Intent();
        data.putExtra(RESULT_COMPLETED, completed);
        data.putExtra(RESULT_POSITION_MS, Math.max(0L, lastKnownPositionMs));
        data.putExtra(RESULT_DURATION_MS, Math.max(0L, lastKnownDurationMs));
        data.putExtra(RESULT_ACTION, action);
        if (lastErrorMessage != null && !lastErrorMessage.isEmpty()) {
            data.putExtra(RESULT_ERROR, lastErrorMessage);
        }
        setResult(Activity.RESULT_OK, data);
        finish();
    }

    @Override
    public void finish() {
        if (!resultDispatched) {
            resultDispatched = true;
            snapshotProgress();
            Intent data = new Intent();
            data.putExtra(RESULT_COMPLETED, false);
            data.putExtra(RESULT_POSITION_MS, Math.max(0L, lastKnownPositionMs));
            data.putExtra(RESULT_DURATION_MS, Math.max(0L, lastKnownDurationMs));
            data.putExtra(RESULT_ACTION, ACTION_CLOSE);
            setResult(Activity.RESULT_OK, data);
        }
        super.finish();
    }

    private static String formatTimeMs(long timeMs) {
        long totalSeconds = Math.max(0L, timeMs / 1000L);
        long hours = totalSeconds / 3600L;
        long minutes = (totalSeconds % 3600L) / 60L;
        long seconds = totalSeconds % 60L;
        if (hours > 0L) {
            return String.format(Locale.US, "%d:%02d:%02d", hours, minutes, seconds);
        }
        return String.format(Locale.US, "%02d:%02d", minutes, seconds);
    }

    private static String safeTrim(@Nullable String value) {
        return value == null ? "" : value.trim();
    }
}
