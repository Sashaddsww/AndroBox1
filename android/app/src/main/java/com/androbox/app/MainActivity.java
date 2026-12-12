package com.androbox.app;

import android.app.ActivityManager;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.OpenableColumns;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

import java.util.HashMap;
import java.util.Map;

/** Android-only integration for local metadata and the system document picker. */
public class MainActivity extends FlutterActivity {
    private static final String CHANNEL = "com.androbox.app/platform";
    private static final String PREFS = "androbox_local";
    private static final String STATE_KEY = "device_profiles_v1";
    private static final int PICK_IMAGE_REQUEST = 4107;
    private MethodChannel.Result pendingImageResult;

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);
        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), CHANNEL)
                .setMethodCallHandler((call, result) -> {
                    switch (call.method) {
                        case "loadState":
                            result.success(getSharedPreferences(PREFS, MODE_PRIVATE)
                                    .getString(STATE_KEY, null));
                            break;
                        case "saveState":
                            String value = call.arguments instanceof String
                                    ? (String) call.arguments : "[]";
                            getSharedPreferences(PREFS, MODE_PRIVATE).edit()
                                    .putString(STATE_KEY, value).apply();
                            result.success(null);
                            break;
                        case "releaseImageAccess":
                            String uriValue = call.arguments instanceof String ? (String) call.arguments : "";
                            if (!uriValue.isEmpty()) {
                                try {
                                    getContentResolver().releasePersistableUriPermission(
                                            Uri.parse(uriValue), Intent.FLAG_GRANT_READ_URI_PERMISSION);
                                } catch (SecurityException ignored) {
                                    // The provider may already have revoked the grant.
                                }
                            }
                            result.success(null);
                            break;
                        case "getHostCapabilities":
                            result.success(getHostCapabilities());
                            break;
                        case "pickSystemImage":
                            openImagePicker(result);
                            break;
                        default:
                            result.notImplemented();
                    }
                });
    }

    private Map<String, Object> getHostCapabilities() {
        Map<String, Object> values = new HashMap<>();
        values.put("device", Build.MANUFACTURER + " " + Build.MODEL);
        values.put("androidVersion", Build.VERSION.RELEASE == null ? "Android" : Build.VERSION.RELEASE);
        values.put("apiLevel", Build.VERSION.SDK_INT);
        values.put("architecture", Build.SUPPORTED_ABIS.length == 0 ? "unknown" : Build.SUPPORTED_ABIS[0]);
        ActivityManager.MemoryInfo memoryInfo = new ActivityManager.MemoryInfo();
        ActivityManager manager = (ActivityManager) getSystemService(ACTIVITY_SERVICE);
        if (manager != null) manager.getMemoryInfo(memoryInfo);
        values.put("totalMemoryMb", (int) Math.max(0, Math.round(memoryInfo.totalMem / (1024.0 * 1024))));
        values.put("availableMemoryMb", (int) Math.max(0, Math.round(memoryInfo.availMem / (1024.0 * 1024))));
        // This is an OS feature flag only. Its presence does not mean this app
        // can create arbitrary guests or boot a user-supplied Android image.
        values.put("virtualizationFramework",
                getPackageManager().hasSystemFeature("android.software.virtualization_framework"));
        return values;
    }

    private void openImagePicker(MethodChannel.Result result) {
        if (pendingImageResult != null) {
            result.error("picker_busy", "Выбор файла уже открыт.", null);
            return;
        }
        pendingImageResult = result;
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType("*/*");
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
        try {
            startActivityForResult(intent, PICK_IMAGE_REQUEST);
        } catch (Exception exception) {
            pendingImageResult = null;
            result.error("picker_unavailable", "Системный выбор файлов недоступен.", null);
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, @Nullable Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode != PICK_IMAGE_REQUEST || pendingImageResult == null) return;
        MethodChannel.Result callback = pendingImageResult;
        pendingImageResult = null;
        if (resultCode != RESULT_OK || data == null || data.getData() == null) {
            callback.success(null);
            return;
        }
        Uri uri = data.getData();
        try {
            getContentResolver().takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION);
        } catch (SecurityException ignored) {
            // Some document providers do not offer persistable grants.
        }
        String name = uri.getLastPathSegment() == null ? "system-image" : uri.getLastPathSegment();
        long size = 0;
        try (Cursor cursor = getContentResolver().query(uri, null, null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) {
                int nameColumn = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                int sizeColumn = cursor.getColumnIndex(OpenableColumns.SIZE);
                if (nameColumn >= 0) name = cursor.getString(nameColumn);
                if (sizeColumn >= 0 && !cursor.isNull(sizeColumn)) size = cursor.getLong(sizeColumn);
            }
        } catch (Exception ignored) {
            // Name and unknown size remain useful if a provider omits metadata.
        }
        Map<String, Object> picked = new HashMap<>();
        picked.put("name", name);
        picked.put("uri", uri.toString());
        picked.put("mimeType", getContentResolver().getType(uri) == null
                ? "application/octet-stream" : getContentResolver().getType(uri));
        picked.put("sizeBytes", size);
        callback.success(picked);
    }
}
