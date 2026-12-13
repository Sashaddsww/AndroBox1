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

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.BufferedReader;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.TimeUnit;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Android-only integration for local metadata and the system document picker. */
public class MainActivity extends FlutterActivity {
    private static final String CHANNEL = "com.androbox.app/platform";
    private static final String PREFS = "androbox_local";
    private static final String STATE_KEY = "device_profiles_v1";
    private static final int PICK_IMAGE_REQUEST = 4107;
    private static final long MIN_FREE_BYTES = 128L * 1024L * 1024L;
    private static final long MAX_RUNTIME_BYTES = 192L * 1024L * 1024L;
    private static final int MAX_RUNTIME_ENTRIES = 1200;
    private static final String QEMU_RUNTIME_VERSION = "11.1.4";
    private static final String CUTTLEFISH_IMAGE_ARCHIVE =
            "aosp_cf_arm64_only_phone-img-14654133.zip";
    private static final String CUTTLEFISH_HOST_ARCHIVE = "cvd-host_package.tar.gz";
    private static final String QEMU_RUNTIME_ASSET =
            "flutter_assets/assets/qemu-android-arm64-runtime.zip";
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
                        case "getCuttlefishStagingInfo":
                            result.success(getCuttlefishStagingInfo());
                            break;
                        case "probeQemuRuntime":
                            MethodChannel.Result runtimeCallback = result;
                            ioExecutor.execute(() -> {
                                Map<String, Object> probe = probeQemuRuntime();
                                mainHandler.post(() -> runtimeCallback.success(probe));
                            });
                            break;
                        case "pickSystemImage":
                            openImagePicker(result);
                            break;
                        default:
                            result.notImplemented();
                    }
                });
    }

    private Map<String, Object> getCuttlefishStagingInfo() {
        Map<String, Object> info = new HashMap<>();
        try {
            File directory = getExternalFilesDir("cuttlefish");
            if (directory == null) {
                info.put("available", false);
                info.put("message", "Внешнее хранилище приложения сейчас недоступно.");
                return info;
            }
            if (!directory.isDirectory() && !directory.mkdirs()) {
                info.put("available", false);
                info.put("message", "Не удалось создать каталог для Cuttlefish-файлов.");
                return info;
            }
            File image = new File(directory, CUTTLEFISH_IMAGE_ARCHIVE);
            File host = new File(directory, CUTTLEFISH_HOST_ARCHIVE);
            info.put("available", true);
            info.put("directory", directory.getAbsolutePath());
            info.put("imageName", CUTTLEFISH_IMAGE_ARCHIVE);
            info.put("hostName", CUTTLEFISH_HOST_ARCHIVE);
            info.put("imagePresent", image.isFile());
            info.put("hostPresent", host.isFile());
            info.put("imageSizeBytes", image.isFile() ? image.length() : 0L);
            info.put("hostSizeBytes", host.isFile() ? host.length() : 0L);
            return info;
        } catch (SecurityException error) {
            info.put("available", false);
            info.put("message", "Нет доступа к папке файлов приложения.");
            return info;
        }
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

    private Map<String, Object> probeQemuRuntime() {
        Map<String, Object> status = new HashMap<>();
        try {
            boolean hasArm64 = false;
            for (String abi : Build.SUPPORTED_ABIS) {
                if ("arm64-v8a".equals(abi)) hasArm64 = true;
            }
            if (!hasArm64) {
                return runtimeUnavailable("Эта сборка QEMU предназначена только для ARM64 (arm64-v8a).");
            }

            File runtimeDirectory = new File(getFilesDir(), "qemu-runtime-" + QEMU_RUNTIME_VERSION);
            if (!runtimeDirectory.isDirectory()) installQemuRuntime(runtimeDirectory);
            // Android may deny execve() for files unpacked into app files/. Ship the
            // same PIE executable as an ABI-matched JNI library so PackageManager
            // extracts it into the app's nativeLibraryDir with executable labeling.
            File qemu = new File(getApplicationInfo().nativeLibraryDir,
                    "libqemu-system-aarch64.so");
            File libraryDirectory = new File(runtimeDirectory, "lib");
            if (!qemu.isFile() || !qemu.canExecute()) {
                return runtimeUnavailable("В APK отсутствует исполняемый QEMU в nativeLibraryDir. Установи APK из сборки с QEMU runtime.");
            }
            String expectedHash = readRuntimeBinaryHash(new File(runtimeDirectory, "manifest.txt"));
            if (expectedHash.isEmpty() || !expectedHash.equalsIgnoreCase(sha256(qemu))) {
                return runtimeUnavailable("SHA-256 QEMU в APK не совпал с runtime manifest.");
            }
            if (!isAarch64Elf(qemu)) {
                return runtimeUnavailable("Бинарный файл QEMU из APK не является ARM64 ELF.");
            }

            String output;
            String machineHelp = "";
            String acceleratorHelp = "";
            try {
                output = runQemuProbeCommand(qemu, libraryDirectory, "--version");
                if (!output.contains("QEMU")) {
                    return runtimeUnavailable("QEMU не вернул ожидаемую версию: " + shortMessage(output));
                }
            } catch (Exception error) {
                return runtimeUnavailable("QEMU не смог запуститься: " + shortMessage(error.getMessage()));
            }

            String machineError = "";
            String acceleratorError = "";
            try {
                machineHelp = runQemuProbeCommand(qemu, libraryDirectory, "-machine", "help");
            } catch (Exception error) {
                machineError = shortMessage(error.getMessage());
            }
            try {
                acceleratorHelp = runQemuProbeCommand(qemu, libraryDirectory, "-accel", "help");
            } catch (Exception error) {
                acceleratorError = shortMessage(error.getMessage());
            }

            boolean hasVirtMachine = machineHelp.matches("(?s).*(?m)^\\s*virt(?:-[^\\s]+)?(?:\\s|$).*");
            boolean hasTcg = acceleratorHelp.toLowerCase(Locale.ROOT).contains("tcg");
            boolean virtTcgInitialized = false;
            String machineSmokeError = "";
            boolean virtioNetNoRomInitialized = false;
            String virtioNetSmokeError = "";
            boolean virtioBlkInitialized = false;
            String virtioBlkSmokeError = "";
            if (hasVirtMachine && hasTcg) {
                try {
                    runQemuVirtSmoke(qemu, libraryDirectory);
                    virtTcgInitialized = true;
                } catch (Exception error) {
                    machineSmokeError = shortMessage(error.getMessage());
                }
                if (virtTcgInitialized) {
                    try {
                        runQemuVirtioNetNoRomSmoke(qemu, libraryDirectory);
                        virtioNetNoRomInitialized = true;
                    } catch (Exception error) {
                        virtioNetSmokeError = shortMessage(error.getMessage());
                    }
                    try {
                        runQemuVirtioBlkSmoke(qemu, libraryDirectory);
                        virtioBlkInitialized = true;
                    } catch (Exception error) {
                        virtioBlkSmokeError = shortMessage(error.getMessage());
                    }
                }
            }
            status.put("available", true);
            status.put("version", output.split("\\n", 2)[0]);
            status.put("virtMachine", hasVirtMachine);
            status.put("tcg", hasTcg);
            status.put("virtTcgInitialized", virtTcgInitialized);
            status.put("virtioNetNoRomInitialized", virtioNetNoRomInitialized);
            status.put("virtioBlkInitialized", virtioBlkInitialized);
            String machineStatus = machineError.isEmpty()
                    ? (hasVirtMachine ? "virt доступна" : "машина virt не найдена")
                    : "список машин: " + machineError;
            String acceleratorStatus = acceleratorError.isEmpty()
                    ? (hasTcg ? "TCG доступен" : "TCG не найден")
                    : "список ускорителей: " + acceleratorError;
            String machineSmokeStatus = virtTcgInitialized
                    ? "пустая машина virt/TCG инициализирована; QEMU штатно завершился"
                    : (!machineSmokeError.isEmpty() ? "пробный старт VM: " + machineSmokeError
                            : "пробный старт VM пропущен");
            String virtioNetSmokeStatus = virtioNetNoRomInitialized
                    ? "virtio-net с отключённой option ROM инициализирован; это не guest boot"
                    : (!virtioNetSmokeError.isEmpty() ? "проба virtio-net без ROM: " + virtioNetSmokeError
                            : "проба virtio-net пропущена");
            String virtioBlkSmokeStatus = virtioBlkInitialized
                    ? "virtio-blk PCI non-transitional инициализирован; гостевой CPU не исполнялся"
                    : (!virtioBlkSmokeError.isEmpty() ? "проба virtio-blk: " + virtioBlkSmokeError
                            : "проба virtio-blk пропущена");
            status.put("message", "QEMU запускается; " + machineStatus + "; " + acceleratorStatus
                    + "; " + machineSmokeStatus + "; " + virtioNetSmokeStatus
                    + "; " + virtioBlkSmokeStatus + ". Android guest ещё не загружен.");
            return status;
        } catch (Exception error) {
            return runtimeUnavailable(error.getMessage() == null
                    ? "Не удалось проверить Android runtime QEMU." : error.getMessage());
        }
    }

    private String runQemuProbeCommand(File qemu, File libraryDirectory, String... arguments)
            throws Exception {
        File outputFile = new File(getCacheDir(), "qemu-probe-" + UUID.randomUUID() + ".txt");
        List<String> command = new ArrayList<>();
        command.add(qemu.getAbsolutePath());
        for (String argument : arguments) command.add(argument);
        ProcessBuilder builder = new ProcessBuilder(command);
        builder.directory(getFilesDir());
        builder.redirectErrorStream(true);
        builder.redirectOutput(outputFile);
        builder.environment().put("LD_LIBRARY_PATH", libraryDirectory.getAbsolutePath());
        builder.environment().put("HOME", getFilesDir().getAbsolutePath());
        try {
            Process process = builder.start();
            if (!process.waitFor(10, TimeUnit.SECONDS)) {
                process.destroyForcibly();
                throw new IllegalStateException("QEMU probe timed out after 10 seconds.");
            }
            String output = new String(Files.readAllBytes(outputFile.toPath()), StandardCharsets.UTF_8).trim();
            if (process.exitValue() != 0) {
                throw new IllegalStateException("exit code " + process.exitValue() + ": " + shortMessage(output));
            }
            return output;
        } finally {
            outputFile.delete();
        }
    }

    private void runQemuVirtSmoke(File qemu, File libraryDirectory) throws Exception {
        runQemuMonitorSmoke(qemu, libraryDirectory, false, false);
    }

    private void runQemuVirtioNetNoRomSmoke(File qemu, File libraryDirectory) throws Exception {
        runQemuMonitorSmoke(qemu, libraryDirectory, true, false);
    }

    private void runQemuVirtioBlkSmoke(File qemu, File libraryDirectory) throws Exception {
        runQemuMonitorSmoke(qemu, libraryDirectory, false, true);
    }

    private void runQemuMonitorSmoke(File qemu, File libraryDirectory, boolean addVirtioNet,
            boolean addVirtioBlk) throws Exception {
        String smokeName = addVirtioBlk ? "virtio-blk"
                : (addVirtioNet ? "virtio-net-no-rom" : "virt");
        File outputFile = new File(getCacheDir(), "qemu-" + smokeName + "-smoke-"
                + UUID.randomUUID() + ".txt");
        File smokeDisk = addVirtioBlk
                ? new File(getCacheDir(), "qemu-virtio-blk-smoke-" + UUID.randomUUID() + ".img")
                : null;
        List<String> command = new ArrayList<>();
        command.add(qemu.getAbsolutePath());
        command.add("-machine");
        command.add("virt,gic-version=3");
        command.add("-accel");
        command.add("tcg");
        command.add("-cpu");
        command.add("cortex-a57");
        // Omit -bios for this machine-initialization probe. QEMU treats `-bios none`
        // as a literal ROM filename and fails with "Could not find ROM image 'none'".
        command.add("-m");
        command.add("128M");
        command.add("-smp");
        command.add("1");
        command.add("-no-user-config");
        command.add("-nodefaults");
        command.add("-display");
        command.add("none");
        command.add("-serial");
        command.add("null");
        if (addVirtioNet) {
            File runtimeDirectory = libraryDirectory.getParentFile();
            File qemuDataDirectory = new File(new File(runtimeDirectory, "share"), "qemu");
            if (!qemuDataDirectory.isDirectory()) {
                throw new IllegalStateException("QEMU share/qemu data directory is missing.");
            }
            command.add("-L");
            command.add(qemuDataDirectory.getAbsolutePath());
            command.add("-netdev");
            command.add("user,id=net0");
            command.add("-device");
            command.add("virtio-net-pci-non-transitional,netdev=net0,romfile=");
        }
        if (addVirtioBlk) {
            try (FileOutputStream disk = new FileOutputStream(smokeDisk)) {
                disk.write(new byte[1024 * 1024]);
            } catch (Exception error) {
                smokeDisk.delete();
                throw error;
            }
            command.add("-drive");
            command.add("file=" + smokeDisk.getAbsolutePath() + ",if=none,id=drive0,format=raw");
            command.add("-device");
            command.add("virtio-blk-pci-non-transitional,drive=drive0,id=virtio-disk0");
        }
        command.add("-monitor");
        command.add("stdio");
        command.add("-S");
        ProcessBuilder builder = new ProcessBuilder(command);
        builder.directory(getFilesDir());
        builder.redirectErrorStream(true);
        builder.redirectOutput(outputFile);
        builder.environment().put("LD_LIBRARY_PATH", libraryDirectory.getAbsolutePath());
        builder.environment().put("HOME", getFilesDir().getAbsolutePath());
        try {
            Process process = builder.start();
            if (process.waitFor(2, TimeUnit.SECONDS)) {
                String output = new String(Files.readAllBytes(outputFile.toPath()), StandardCharsets.UTF_8).trim();
                throw new IllegalStateException("QEMU exited before the " + smokeName
                        + " smoke test: " + shortMessage(output));
            }
            try (OutputStream input = process.getOutputStream()) {
                input.write("quit\n".getBytes(StandardCharsets.UTF_8));
                input.flush();
            }
            if (!process.waitFor(5, TimeUnit.SECONDS)) {
                process.destroyForcibly();
                throw new IllegalStateException("QEMU " + smokeName
                        + " smoke test did not stop after monitor quit.");
            }
            if (process.exitValue() != 0) {
                String output = new String(Files.readAllBytes(outputFile.toPath()), StandardCharsets.UTF_8).trim();
                throw new IllegalStateException("QEMU " + smokeName + " smoke test exited "
                        + process.exitValue() + ": " + shortMessage(output));
            }
        } finally {
            outputFile.delete();
            if (smokeDisk != null) smokeDisk.delete();
        }
    }

    private void installQemuRuntime(File destination) throws Exception {
        StatFs storage = new StatFs(getFilesDir().getAbsolutePath());
        if (storage.getAvailableBytes() < MIN_FREE_BYTES) {
            throw new IllegalStateException("Для установки QEMU нужно освободить место (минимум 128 MB).");
        }
        File temporary = new File(getFilesDir(), destination.getName() + ".part");
        deleteRecursively(temporary);
        if (!temporary.mkdirs()) throw new IllegalStateException("Не удалось создать каталог runtime.");
        long extractedBytes = 0;
        int entryCount = 0;
        String root = temporary.getCanonicalPath() + File.separator;
        try (InputStream asset = getAssets().open(QEMU_RUNTIME_ASSET);
             ZipInputStream zip = new ZipInputStream(new BufferedInputStream(asset))) {
            ZipEntry entry;
            byte[] buffer = new byte[64 * 1024];
            while ((entry = zip.getNextEntry()) != null) {
                if (++entryCount > MAX_RUNTIME_ENTRIES) {
                    throw new IllegalStateException("В runtime bundle слишком много файлов.");
                }
                String name = entry.getName();
                if (name.isEmpty() || name.startsWith("/") || name.contains(String.valueOf((char) 92))) {
                    throw new IllegalStateException("В runtime bundle найден небезопасный путь.");
                }
                File output = new File(temporary, name);
                String canonical = output.getCanonicalPath();
                if (!canonical.startsWith(root)) {
                    throw new IllegalStateException("Runtime bundle пытается выйти за каталог установки.");
                }
                if (entry.isDirectory()) {
                    if (!output.isDirectory() && !output.mkdirs()) {
                        throw new IllegalStateException("Не удалось создать каталог runtime bundle.");
                    }
                    zip.closeEntry();
                    continue;
                }
                File parent = output.getParentFile();
                if (parent == null || (!parent.isDirectory() && !parent.mkdirs())) {
                    throw new IllegalStateException("Не удалось создать каталог файла runtime.");
                }
                try (OutputStream stream = new BufferedOutputStream(new FileOutputStream(output))) {
                    int read;
                    while ((read = zip.read(buffer)) != -1) {
                        extractedBytes += read;
                        if (extractedBytes > MAX_RUNTIME_BYTES) {
                            throw new IllegalStateException("Runtime bundle превышает безопасный лимит 192 MB.");
                        }
                        stream.write(buffer, 0, read);
                    }
                }
                zip.closeEntry();
            }
        } catch (Exception error) {
            deleteRecursively(temporary);
            throw error;
        }

        File qemu = new File(temporary, "bin/qemu-system-aarch64");
        File manifest = new File(temporary, "manifest.txt");
        File libraries = new File(temporary, "lib");
        if (!qemu.isFile() || !manifest.isFile() || !libraries.isDirectory()) {
            deleteRecursively(temporary);
            throw new IllegalStateException("Runtime bundle неполон: отсутствует QEMU, manifest или библиотеки.");
        }
        String expectedHash = readRuntimeBinaryHash(manifest);
        if (expectedHash.isEmpty() || !expectedHash.equalsIgnoreCase(sha256(qemu))) {
            deleteRecursively(temporary);
            throw new IllegalStateException("Контрольная сумма QEMU не совпала; bundle отклонён.");
        }
        if (!isAarch64Elf(qemu)) {
            deleteRecursively(temporary);
            throw new IllegalStateException("Runtime bundle содержит не ARM64 ELF.");
        }
        if (!qemu.setReadable(true, true) || !qemu.setWritable(false, false)) {
            deleteRecursively(temporary);
            throw new IllegalStateException("Не удалось выставить безопасные права для runtime bundle.");
        }
        makeReadOnly(temporary);
        if (destination.exists()) deleteRecursively(destination);
        if (!temporary.renameTo(destination)) {
            deleteRecursively(temporary);
            throw new IllegalStateException("Не удалось завершить установку QEMU runtime.");
        }
    }

    private void makeReadOnly(File directory) {
        File[] children = directory.listFiles();
        if (children == null) return;
        for (File child : children) {
            if (child.isDirectory()) {
                makeReadOnly(child);
            } else {
                child.setReadable(true, true);
                child.setWritable(false, false);
            }
        }
    }

    private boolean isAarch64Elf(File file) throws Exception {
        byte[] header = new byte[20];
        try (InputStream input = new BufferedInputStream(new java.io.FileInputStream(file))) {
            int offset = 0;
            while (offset < header.length) {
                int read = input.read(header, offset, header.length - offset);
                if (read < 0) return false;
                offset += read;
            }
        }
        return header[0] == 0x7f && header[1] == 'E' && header[2] == 'L' && header[3] == 'F'
                && header[4] == 2 && header[5] == 1
                && (header[18] & 0xff) == 183 && header[19] == 0;
    }

    private String readRuntimeBinaryHash(File manifest) throws Exception {
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                new java.io.FileInputStream(manifest), StandardCharsets.UTF_8))) {
            String line;
            while ((line = reader.readLine()) != null) {
                if (line.startsWith("qemuBinarySha256=")) return line.substring("qemuBinarySha256=".length()).trim();
            }
        }
        return "";
    }

    private String sha256(File file) throws Exception {
        MessageDigest digest = MessageDigest.getInstance("SHA-256");
        try (InputStream input = new BufferedInputStream(new java.io.FileInputStream(file))) {
            byte[] buffer = new byte[64 * 1024];
            int read;
            while ((read = input.read(buffer)) != -1) digest.update(buffer, 0, read);
        }
        StringBuilder value = new StringBuilder();
        for (byte part : digest.digest()) value.append(String.format(Locale.ROOT, "%02x", part & 0xff));
        return value.toString();
    }

    private void deleteRecursively(File file) {
        if (file.isDirectory()) {
            File[] children = file.listFiles();
            if (children != null) for (File child : children) deleteRecursively(child);
        }
        if (file.exists()) file.delete();
    }

    private Map<String, Object> runtimeUnavailable(String message) {
        Map<String, Object> status = new HashMap<>();
        status.put("available", false);
        status.put("message", message);
        return status;
    }

    private String shortMessage(String message) {
        String singleLine = message == null ? "" : message.replaceAll("[\\r\\n]+", " ").trim();
        return singleLine.length() > 240 ? singleLine.substring(0, 240) + "…" : singleLine;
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
