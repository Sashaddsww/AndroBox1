package com.androbox.app;

import android.app.ActivityManager;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.StatFs;
import android.provider.OpenableColumns;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Android-only integration for local metadata and the system document picker. */
public class MainActivity extends FlutterActivity {
    private static final String CHANNEL = "com.androbox.app/platform";
    private static final String PREFS = "androbox_local";
    private static final String STATE_KEY = "device_profiles_v1";
    private static final int PICK_IMAGE_REQUEST = 4107;
    private static final long MIN_FREE_BYTES = 128L * 1024L * 1024L;
    private final ExecutorService ioExecutor = Executors.newSingleThreadExecutor();
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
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
                        case "deleteStoredImage":
                            String imagePath = call.arguments instanceof String ? (String) call.arguments : "";
                            result.success(deleteStoredImage(imagePath));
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
        ioExecutor.execute(() -> copySystemImage(uri, callback));
    }

    private void copySystemImage(Uri sourceUri, MethodChannel.Result callback) {
        File tempFile = null;
        try {
            String name = sourceUri.getLastPathSegment() == null ? "system-image" : sourceUri.getLastPathSegment();
            long reportedSize = 0;
            try (Cursor cursor = getContentResolver().query(sourceUri, null, null, null, null)) {
                if (cursor != null && cursor.moveToFirst()) {
                    int nameColumn = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                    int sizeColumn = cursor.getColumnIndex(OpenableColumns.SIZE);
                    if (nameColumn >= 0) name = cursor.getString(nameColumn);
                    if (sizeColumn >= 0 && !cursor.isNull(sizeColumn)) reportedSize = cursor.getLong(sizeColumn);
                }
            }

            File imageDirectory = new File(getFilesDir(), "system-images");
            if (!imageDirectory.exists() && !imageDirectory.mkdirs()) {
                throw new IllegalStateException("Не удалось создать хранилище образов.");
            }
            StatFs storage = new StatFs(getFilesDir().getAbsolutePath());
            long available = storage.getAvailableBytes();
            if (reportedSize > 0 && reportedSize + MIN_FREE_BYTES > available) {
                throw new IllegalStateException("Недостаточно места: оставь минимум 128 MB свободными.");
            }

            String extension = safeExtension(name);
            String storedName = UUID.randomUUID().toString() + extension;
            tempFile = new File(imageDirectory, storedName + ".part");
            File destination = new File(imageDirectory, storedName);
            long copied = 0;
            byte[] buffer = new byte[1024 * 1024];
            try (InputStream input = getContentResolver().openInputStream(sourceUri);
                 OutputStream output = new FileOutputStream(tempFile)) {
                if (input == null) throw new IllegalStateException("Поставщик файлов не открыл выбранный файл.");
                int read;
                while ((read = input.read(buffer)) != -1) {
                    output.write(buffer, 0, read);
                    copied += read;
                    if ((copied & ((64L * 1024L * 1024L) - 1L)) < buffer.length) {
                        StatFs current = new StatFs(getFilesDir().getAbsolutePath());
                        if (current.getAvailableBytes() < MIN_FREE_BYTES) {
                            throw new IllegalStateException("Импорт остановлен: на телефоне нужно оставить 128 MB свободными.");
                        }
                    }
                }
                output.flush();
            }
            if (reportedSize > 0 && copied != reportedSize) {
                throw new IllegalStateException("Файл скопирован не полностью. Попробуй выбрать его ещё раз.");
            }
            if (!tempFile.renameTo(destination)) {
                throw new IllegalStateException("Не удалось сохранить копию образа.");
            }
            tempFile = null;

            String mime = getContentResolver().getType(sourceUri);
            Map<String, Object> picked = new HashMap<>();
            picked.put("name", name);
            picked.put("uri", Uri.fromFile(destination).toString());
            picked.put("localPath", destination.getAbsolutePath());
            picked.put("mimeType", mime == null ? "application/octet-stream" : mime);
            picked.put("sizeBytes", copied);
            picked.put("format", classifyImage(name));
            mainHandler.post(() -> callback.success(picked));
        } catch (Exception error) {
            if (tempFile != null && tempFile.exists()) tempFile.delete();
            String message = error.getMessage() == null ? "Не удалось импортировать файл." : error.getMessage();
            mainHandler.post(() -> callback.error("image_import_failed", message, null));
        }
    }

    private String safeExtension(String name) {
        String lower = name.toLowerCase(Locale.ROOT);
        int dot = lower.lastIndexOf('.');
        if (dot < 0 || dot == lower.length() - 1) return ".bin";
        String extension = lower.substring(dot).replaceAll("[^a-z0-9.]", "");
        return extension.length() > 12 ? ".bin" : extension;
    }

    private String classifyImage(String name) {
        String lower = name.toLowerCase(Locale.ROOT);
        if (lower.matches("rom_.*\\.zip")) return "vendor_rom_archive";
        if (lower.endsWith(".apk")) return "android_package";
        if (lower.endsWith(".qcow2") || lower.endsWith(".qcow") || lower.endsWith(".img")
                || lower.endsWith(".raw") || lower.endsWith(".iso") || lower.endsWith(".vmdk")
                || lower.endsWith(".vdi") || lower.endsWith(".vhdx")) return "qemu_disk_candidate";
        if (lower.endsWith(".zip")) return "archive";
        if (lower.contains("overlay") || lower.contains("bootanimation")) return "overlay_asset";
        return "unknown";
    }

    private boolean deleteStoredImage(String path) {
        if (path == null || path.isEmpty()) return false;
        try {
            File directory = new File(getFilesDir(), "system-images").getCanonicalFile();
            File candidate = new File(path).getCanonicalFile();
            if (candidate.getParentFile() == null || !candidate.getParentFile().equals(directory)) return false;
            return !candidate.exists() || candidate.delete();
        } catch (Exception ignored) {
            return false;
        }
    }
}
