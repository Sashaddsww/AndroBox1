package com.androbox.app;

import java.io.File;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.regex.Pattern;

/**
 * Reads the guest console incrementally and keeps the first occurrence of lines
 * that explain a failed boot, so they survive hours of later output.
 */
final class BootDiagnostics {
    private static final int LIMIT = 80;
    private static final int LOOP_STARTS = 3;
    private static final Pattern NOTABLE = Pattern.compile(
            "reboot: Restarting|Got shutdown_command|init: Reboot start|reboot_on_failure"
            + "|Kernel panic|SIGABRT|Failed to mount|failed to mount|mount_all|fs_mgr"
            + "|F2FS-fs|EXT4-fs|set_policy|vold.*[Ff]ail|apexd.*(Failed|failed|rror)"
            + "|[Bb]ootconfig|enablefilecrypto|wipe_data|slot_suffix|slotselect|avb.*[Ff]ail");

    private final Map<String, String> notes = new LinkedHashMap<>();
    private long offset;
    private int recoveryStarts;
    private String partial = "";

    synchronized void scan(File console) {
        try (RandomAccessFile in = new RandomAccessFile(console, "r")) {
            byte[] buffer = new byte[65536];
            in.seek(offset);
            int read;
            while ((read = in.read(buffer)) > 0) {
                offset += read;
                // Latin-1 keeps one char per byte; the matched text is ASCII.
                String[] lines = (partial + new String(buffer, 0, read,
                        StandardCharsets.ISO_8859_1)).split("\n", -1);
                partial = lines[lines.length - 1];
                for (int i = 0; i < lines.length - 1; i++) add(lines[i].trim());
            }
        } catch (IOException missing) {
            // The console file appears once QEMU starts.
        }
    }

    private void add(String line) {
        if (line.contains("starting service 'recovery'")) recoveryStarts++;
        if (notes.size() >= LIMIT || !NOTABLE.matcher(line).find()) return;
        // Ignore timestamps and process ids when looking for repeats.
        notes.putIfAbsent(line.replaceAll("\\[[^\\]]*\\]|\\d+", ""), line);
    }

    synchronized boolean recoveryLoop() { return recoveryStarts >= LOOP_STARTS; }

    synchronized String report() { return String.join("\n", notes.values()); }
}
