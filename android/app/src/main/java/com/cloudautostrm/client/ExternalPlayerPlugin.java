package com.cloudautostrm.client;

import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;

import com.getcapacitor.JSArray;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;

@CapacitorPlugin(name = "ExternalPlayer")
public class ExternalPlayerPlugin extends Plugin {

    private static final String[][] KNOWN_PLAYERS = new String[][] {
        {"vidhub", "VidHub", "com.okaapps.vidhub", "高颜值影院级移动端播放器"},
        {"mpv-android", "mpv-android", "is.xyz.mpv", "强悍解码，兼容高码率与特效字幕"},
        {"mxplayer-pro", "MX Player Pro", "com.mxtech.videoplayer.pro", "专业手势视频播放器"},
        {"mxplayer", "MX Player", "com.mxtech.videoplayer.ad", "经典安卓视频播放器"},
        {"vlc-android", "VLC", "org.videolan.vlc", "全能跨平台视频播放器"},
        {"nova", "Nova Video Player", "org.courville.nova", "简洁易用的本地与网络视频播放器"}
    };

    private boolean isPackageInstalled(Context ctx, String packageName) {
        if (packageName == null || packageName.isEmpty()) {
            return false;
        }
        try {
            ctx.getPackageManager().getPackageInfo(packageName, 0);
            return true;
        } catch (PackageManager.NameNotFoundException ignored) {
            return false;
        } catch (Exception ignored) {
            return false;
        }
    }

    @PluginMethod
    public void listPlayers(PluginCall call) {
        Context ctx = getContext();
        JSArray list = new JSArray();

        JSObject chooser = new JSObject();
        chooser.put("id", "android-chooser");
        chooser.put("name", "系统视频播放器选择");
        chooser.put("packageName", "");
        chooser.put("installed", true);
        chooser.put("description", "弹出手机已安装的播放器列表自由选择");
        list.put(chooser);

        for (String[] entry : KNOWN_PLAYERS) {
            JSObject obj = new JSObject();
            obj.put("id", entry[0]);
            obj.put("name", entry[1]);
            obj.put("packageName", entry[2]);
            obj.put("installed", isPackageInstalled(ctx, entry[2]));
            obj.put("description", entry[3]);
            list.put(obj);
        }

        JSObject ret = new JSObject();
        ret.put("players", list);
        call.resolve(ret);
    }

    @PluginMethod
    public void openVideo(PluginCall call) {
        String url = call.getString("url", "").trim();
        String title = call.getString("title", "CloudAutoStrm").trim();
        String packageName = call.getString("packageName", "").trim();

        if (!url.startsWith("http://") && !url.startsWith("https://")) {
            JSObject ret = new JSObject();
            ret.put("ok", false);
            ret.put("message", "播放地址无效，无法拉起外部播放器");
            call.resolve(ret);
            return;
        }

        Intent intent = new Intent(Intent.ACTION_VIEW);
        intent.setDataAndType(Uri.parse(url), "video/*");
        intent.putExtra("title", title);
        intent.putExtra(Intent.EXTRA_TITLE, title);
        intent.putExtra("name", title);
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);

        Context ctx = getContext();
        boolean useSpecific = !packageName.isEmpty() && isPackageInstalled(ctx, packageName);

        try {
            if (useSpecific) {
                intent.setPackage(packageName);
                getActivity().startActivity(intent);
            } else {
                Intent chooser = Intent.createChooser(intent, "选择视频播放器");
                chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                getActivity().startActivity(chooser);
            }
            JSObject ret = new JSObject();
            ret.put("ok", true);
            ret.put("launchedPackage", useSpecific ? packageName : "chooser");
            call.resolve(ret);
        } catch (ActivityNotFoundException e) {
            JSObject ret = new JSObject();
            ret.put("ok", false);
            ret.put("message", "未在手机上找到可播放网络视频的应用，建议安装 VidHub、mpv 或 VLC");
            call.resolve(ret);
        } catch (Exception e) {
            JSObject ret = new JSObject();
            ret.put("ok", false);
            ret.put("message", "拉起外部播放器失败，可尝试复制播放直链手动打开");
            call.resolve(ret);
        }
    }
}
