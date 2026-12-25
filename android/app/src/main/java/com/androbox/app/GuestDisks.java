package com.androbox.app;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.EOFException;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.math.BigInteger;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.MessageDigest;
import java.security.Signature;
import java.security.interfaces.RSAPrivateCrtKey;
import java.security.spec.PKCS8EncodedKeySpec;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.List;
import java.util.UUID;
import java.util.zip.CRC32;
import java.util.zip.GZIPInputStream;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * Builds the two disks that the Cuttlefish U-Boot expects (OS disk and
 * persistent environment disk) from the official image ZIP, without host tools.
 * Layout follows google/android-cuttlefish and slp/cvd2img. No Android APIs.
 */
final class GuestDisks {
    private static final int SECTOR = 512;
    private static final long ALIGN = 1024 * 1024;
    private static final int SPARSE_MAGIC = 0xed26ff3a;
    private static final int VBMETA_SIZE = 64 * 1024;
    private static final long PERSISTENT_PART = 73728;
    private static final long MIN_USERDATA = 4L * 1024 * 1024 * 1024;

    interface Progress { void update(String message); }

    private static final class Part {
        final String name; final String entry; final long size;
        final byte[] data; long offset;
        Part(String name, String entry, byte[] data, long size) {
            this.name = name; this.entry = entry; this.data = data; this.size = size;
        }
    }

    private GuestDisks() { }

    // ---------------------------------------------------------------- host package

    /** Streams selected entries out of tar.gz. Targets are matched by path suffix. */
    static void extractFromTarGz(File archive, String[] suffixes, File[] targets)
            throws IOException {
        boolean[] found = new boolean[suffixes.length];
        int remaining = suffixes.length;
        try (DataInputStream in = new DataInputStream(new BufferedInputStream(
                new GZIPInputStream(new FileInputStream(archive), 65536), 65536))) {
            byte[] header = new byte[512];
            byte[] buffer = new byte[65536];
            while (remaining > 0) {
                try { in.readFully(header); } catch (EOFException end) { break; }
                if (header[0] == 0) break;
                String name = tarText(header, 0, 100);
                String prefix = tarText(header, 345, 155);
                if (!prefix.isEmpty()) name = prefix + "/" + name;
                String sizeText = tarText(header, 124, 12).trim();
                long size = sizeText.isEmpty() ? 0 : Long.parseLong(sizeText, 8);
                int match = -1;
                char type = (char) header[156];
                if (type == 0 || type == '0') {
                    for (int i = 0; i < suffixes.length; i++) {
                        if (!found[i] && (name.equals(suffixes[i]) || name.endsWith("/" + suffixes[i]))) {
                            match = i;
                        }
                    }
                }
                RandomAccessFile out = match < 0 ? null : new RandomAccessFile(targets[match], "rw");
                try {
                    if (out != null) out.setLength(0);
                    long left = size;
                    while (left > 0) {
                        int count = (int) Math.min(left, buffer.length);
                        in.readFully(buffer, 0, count);
                        if (out != null) out.write(buffer, 0, count);
                        left -= count;
                    }
                } finally {
                    if (out != null) out.close();
                }
                in.readFully(buffer, 0, (int) ((512 - size % 512) % 512));
                if (match >= 0) { found[match] = true; remaining--; }
            }
        }
        for (int i = 0; i < suffixes.length; i++) {
            if (!found[i]) throw new IOException("В host package нет " + suffixes[i]);
        }
    }

    private static String tarText(byte[] data, int offset, int length) {
        int end = offset;
        while (end < offset + length && data[end] != 0) end++;
        return new String(data, offset, end - offset, StandardCharsets.UTF_8);
    }

    // ---------------------------------------------------------------- OS disk

    static void buildOsDisk(File imageZip, File disk, Progress progress) throws IOException {
        try (ZipFile zip = new ZipFile(imageZip)) {
            List<Part> parts = new ArrayList<>();
            parts.add(new Part("misc", null, null, ALIGN));
            for (String base : new String[] {"boot", "init_boot", "vendor_boot", "vbmeta",
                    "vbmeta_system", "vbmeta_vendor_dlkm", "vbmeta_system_dlkm"}) {
                if (zip.getEntry(base + ".img") == null) {
                    if (base.startsWith("vbmeta_")) continue;
                    throw new IOException("В image ZIP нет " + base + ".img");
                }
                long size = expandedSize(zip, base + ".img");
                if (base.startsWith("vbmeta")) size = Math.max(size, VBMETA_SIZE);
                parts.add(new Part(base + "_a", base + ".img", null, size));
                parts.add(new Part(base + "_b", base + ".img", null, size));
            }
            parts.add(new Part("super", "super.img", null, expandedSize(zip, "super.img")));
            parts.add(new Part("userdata", "userdata.img", null,
                    Math.max(MIN_USERDATA, expandedSize(zip, "userdata.img"))));
            parts.add(new Part("metadata", null, null, 64 * ALIGN));
            writeDisk(zip, disk, parts, progress);
        }
    }

    private static long expandedSize(ZipFile zip, String name) throws IOException {
        ZipEntry entry = zip.getEntry(name);
        if (entry == null) throw new IOException("В image ZIP нет " + name);
        byte[] head = new byte[28];
        try (DataInputStream in = new DataInputStream(zip.getInputStream(entry))) {
            if (entry.getSize() < head.length) return entry.getSize();
            in.readFully(head);
        }
        ByteBuffer b = ByteBuffer.wrap(head).order(ByteOrder.LITTLE_ENDIAN);
        if (b.getInt(0) != SPARSE_MAGIC) return entry.getSize();
        return (b.getInt(12) & 0xffffffffL) * (b.getInt(16) & 0xffffffffL);
    }

    /** Copies a raw or Android-sparse image to the disk, leaving zero blocks as holes. */
    static void copyImage(InputStream source, RandomAccessFile disk, long offset, long limit)
            throws IOException {
        DataInputStream in = new DataInputStream(new BufferedInputStream(source, 65536));
        in.mark(64);
        byte[] head = new byte[28];
        int got = 0;
        while (got < head.length) {
            int read = in.read(head, got, head.length - got);
            if (read < 0) break;
            got += read;
        }
        ByteBuffer b = ByteBuffer.wrap(head).order(ByteOrder.LITTLE_ENDIAN);
        byte[] buffer = new byte[65536];
        if (got < head.length || b.getInt(0) != SPARSE_MAGIC) {
            in.reset();
            long position = 0;
            int read;
            while ((read = in.read(buffer)) >= 0) {
                if (position + read > limit) throw new IOException("Образ больше раздела");
                writeSparse(disk, offset + position, buffer, read);
                position += read;
            }
            return;
        }
        int fileHeader = b.getShort(8) & 0xffff;
        int chunkHeader = b.getShort(10) & 0xffff;
        long blockSize = b.getInt(12) & 0xffffffffL;
        long chunks = b.getInt(20) & 0xffffffffL;
        in.readFully(buffer, 0, fileHeader - head.length);
        long position = 0;
        byte[] chunk = new byte[12];
        for (long i = 0; i < chunks; i++) {
            in.readFully(chunk);
            ByteBuffer c = ByteBuffer.wrap(chunk).order(ByteOrder.LITTLE_ENDIAN);
            int type = c.getShort(0) & 0xffff;
            long length = (c.getInt(4) & 0xffffffffL) * blockSize;
            in.readFully(buffer, 0, chunkHeader - chunk.length);
            if (position + length > limit) throw new IOException("Sparse-образ больше раздела");
            if (type == 0xcac1) {
                long left = length;
                long at = offset + position;
                while (left > 0) {
                    int count = (int) Math.min(left, buffer.length);
                    in.readFully(buffer, 0, count);
                    writeSparse(disk, at, buffer, count);
                    at += count;
                    left -= count;
                }
            } else if (type == 0xcac2) {
                byte[] fill = new byte[4];
                in.readFully(fill);
                for (int j = 0; j < buffer.length; j++) buffer[j] = fill[j % 4];
                if ((fill[0] | fill[1] | fill[2] | fill[3]) != 0) {
                    long left = length;
                    disk.seek(offset + position);
                    while (left > 0) {
                        int count = (int) Math.min(left, buffer.length);
                        disk.write(buffer, 0, count);
                        left -= count;
                    }
                }
            } else if (type == 0xcac4) {
                in.readFully(buffer, 0, 4);
                length = 0;
            } else if (type != 0xcac3) {
                throw new IOException("Неизвестный тип sparse-блока " + type);
            }
            position += length;
        }
    }

    private static void writeSparse(RandomAccessFile disk, long at, byte[] data, int count)
            throws IOException {
        for (int i = 0; i < count; i++) {
            if (data[i] != 0) {
                disk.seek(at);
                disk.write(data, 0, count);
                return;
            }
        }
    }

    // ---------------------------------------------------------------- vendor bootconfig

    /** Returns the bootconfig built into vendor_boot.img (header v4), or "". */
    static String vendorBootconfig(File imageZip) throws IOException {
        try (ZipFile zip = new ZipFile(imageZip)) {
            ZipEntry entry = zip.getEntry("vendor_boot.img");
            if (entry == null) throw new IOException("В image ZIP нет vendor_boot.img");
            try (DataInputStream in = new DataInputStream(zip.getInputStream(entry))) {
                byte[] head = new byte[2128];
                in.readFully(head);
                ByteBuffer b = ByteBuffer.wrap(head).order(ByteOrder.LITTLE_ENDIAN);
                if (!"VNDRBOOT".equals(new String(head, 0, 8, StandardCharsets.US_ASCII))
                        || b.getInt(8) < 4) {
                    return "";
                }
                int page = b.getInt(12);
                int size = b.getInt(2124);
                if (page <= 0 || size <= 0 || size > 65536) return "";
                long offset = roundLong(head.length, page) + roundLong(b.getInt(24), page)
                        + roundLong(b.getInt(2100), page) + roundLong(b.getInt(2112), page);
                byte[] skip = new byte[65536];
                for (long left = offset - head.length; left > 0; ) {
                    int count = (int) Math.min(left, skip.length);
                    in.readFully(skip, 0, count);
                    left -= count;
                }
                byte[] config = new byte[size];
                in.readFully(config);
                return new String(config, StandardCharsets.UTF_8).replace("\0", "");
            }
        }
    }

    /**
     * The kernel rejects the whole bootconfig if a key is defined twice, so keys
     * already present in vendor_boot must not be repeated in ours.
     */
    static String withoutDefined(String ours, String builtin) {
        java.util.Set<String> defined = new java.util.HashSet<>();
        for (String line : builtin.split("[\n;]")) defined.add(keyOf(line));
        StringBuilder out = new StringBuilder();
        for (String line : ours.split("\n")) {
            if (!defined.contains(keyOf(line))) out.append(line).append('\n');
        }
        return out.toString();
    }

    private static String keyOf(String line) {
        int equals = line.indexOf('=');
        return (equals < 0 ? line : line.substring(0, equals)).trim();
    }

    // ---------------------------------------------------------------- persistent disk

    static void buildPersistentDisk(File disk, String privateKeyPem, String bootconfig)
            throws IOException, GeneralSecurityException {
        RSAPrivateCrtKey key = parseKey(privateKeyPem);
        String env = "ethprime=eth1\0"
                + "uenvcmd=setenv bootargs \"$cbootargs console=hvc0 "
                + "earlycon=pl011,mmio32,0x9000000\" && run bootcmd_android\0\0";
        byte[] uboot = hashFooter(envImage(env), "uboot_env", PERSISTENT_PART, key);
        byte[] config = hashFooter(bootconfig.getBytes(StandardCharsets.UTF_8),
                "bootconfig", PERSISTENT_PART, key);
        List<Part> parts = new ArrayList<>();
        parts.add(new Part("uboot_env", null, uboot, uboot.length));
        parts.add(new Part("vbmeta", null, persistentVbmeta(key), VBMETA_SIZE));
        parts.add(new Part("frp", null, null, ALIGN));
        parts.add(new Part("bootconfig", null, config, config.length));
        writeDisk(null, disk, parts, message -> { });
    }

    /** Same format as Cuttlefish mkenvimage_slim with a 4 KiB environment. */
    static byte[] envImage(String env) throws IOException {
        byte[] image = new byte[4096];
        Arrays.fill(image, (byte) 0xff);
        byte[] text = env.getBytes(StandardCharsets.UTF_8);
        if (text.length > image.length - 5) throw new IOException("U-Boot env слишком велик");
        System.arraycopy(text, 0, image, 4, text.length);
        image[4 + text.length] = 0;
        CRC32 crc = new CRC32();
        crc.update(image, 4, image.length - 4);
        ByteBuffer.wrap(image).order(ByteOrder.LITTLE_ENDIAN).putInt(0, (int) crc.getValue());
        return image;
    }

    // ---------------------------------------------------------------- AVB

    static RSAPrivateCrtKey parseKey(String pem) throws GeneralSecurityException {
        boolean pkcs1 = pem.contains("BEGIN RSA PRIVATE KEY");
        String body = pem.replaceAll("-----[A-Z ]+-----", "").replaceAll("\\s", "");
        byte[] der = Base64.getDecoder().decode(body);
        if (pkcs1) {
            byte[] algorithm = {0x02, 0x01, 0x00, 0x30, 0x0d, 0x06, 0x09, 0x2a, (byte) 0x86, 0x48,
                    (byte) 0x86, (byte) 0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00};
            der = derWrap(0x30, concat(algorithm, derWrap(0x04, der)));
        }
        return (RSAPrivateCrtKey) KeyFactory.getInstance("RSA")
                .generatePrivate(new PKCS8EncodedKeySpec(der));
    }

    private static byte[] derWrap(int tag, byte[] value) {
        int n = value.length;
        byte[] head = n < 128 ? new byte[] {(byte) tag, (byte) n}
                : n < 256 ? new byte[] {(byte) tag, (byte) 0x81, (byte) n}
                : new byte[] {(byte) tag, (byte) 0x82, (byte) (n >> 8), (byte) n};
        return concat(head, value);
    }

    static byte[] avbPublicKey(RSAPrivateCrtKey key) {
        BigInteger n = key.getModulus();
        int bits = n.bitLength();
        BigInteger word = BigInteger.ONE.shiftLeft(32);
        BigInteger n0inv = word.subtract(n.modInverse(word));
        BigInteger rr = BigInteger.ONE.shiftLeft(bits * 2).mod(n);
        return ByteBuffer.allocate(8 + bits / 4).putInt(bits).putInt(n0inv.intValue())
                .put(fixed(n, bits / 8)).put(fixed(rr, bits / 8)).array();
    }

    private static byte[] fixed(BigInteger value, int length) {
        byte[] raw = value.toByteArray();
        byte[] out = new byte[length];
        int copy = Math.min(raw.length, length);
        System.arraycopy(raw, raw.length - copy, out, length - copy, copy);
        return out;
    }

    private static byte[] vbmeta(byte[] descriptors, RSAPrivateCrtKey key)
            throws GeneralSecurityException {
        byte[] publicKey = avbPublicKey(key);
        int signatureSize = key.getModulus().bitLength() / 8;
        if (signatureSize != 512) throw new GeneralSecurityException("Нужен ключ RSA-4096");
        byte[] aux = pad(concat(descriptors, publicKey), 64);
        int authSize = round(32 + signatureSize, 64);
        ByteBuffer h = ByteBuffer.allocate(256);
        h.put("AVB0".getBytes(StandardCharsets.US_ASCII)).putInt(1).putInt(0);
        h.putLong(authSize).putLong(aux.length).putInt(2); // SHA256_RSA4096
        h.putLong(0).putLong(32).putLong(32).putLong(signatureSize);
        h.putLong(descriptors.length).putLong(publicKey.length);
        h.putLong(descriptors.length + publicKey.length).putLong(0);
        h.putLong(0).putLong(descriptors.length);
        h.putLong(0).putInt(0).putInt(0);
        h.put("avbtool 1.3.0".getBytes(StandardCharsets.US_ASCII));
        byte[] header = h.array();
        byte[] signed = concat(header, aux);
        byte[] digest = MessageDigest.getInstance("SHA-256").digest(signed);
        Signature signature = Signature.getInstance("SHA256withRSA");
        signature.initSign(key);
        signature.update(signed);
        byte[] auth = Arrays.copyOf(concat(digest, signature.sign()), authSize);
        return concat(header, concat(auth, aux));
    }

    static byte[] persistentVbmeta(RSAPrivateCrtKey key) throws GeneralSecurityException {
        byte[] publicKey = avbPublicKey(key);
        byte[] descriptors = concat(chain("uboot_env", 1, publicKey),
                chain("bootconfig", 2, publicKey));
        return Arrays.copyOf(vbmeta(descriptors, key), VBMETA_SIZE);
    }

    private static byte[] chain(String name, int location, byte[] publicKey) {
        byte[] n = name.getBytes(StandardCharsets.UTF_8);
        int total = round(92 + n.length + publicKey.length, 8);
        ByteBuffer b = ByteBuffer.allocate(total);
        b.putLong(4).putLong(total - 16).putInt(location).putInt(n.length).putInt(publicKey.length);
        b.position(92);
        b.put(n).put(publicKey);
        return b.array();
    }

    static byte[] hashFooter(byte[] data, String name, long partitionSize, RSAPrivateCrtKey key)
            throws GeneralSecurityException {
        byte[] salt = MessageDigest.getInstance("SHA-256")
                .digest(name.getBytes(StandardCharsets.UTF_8));
        MessageDigest sha = MessageDigest.getInstance("SHA-256");
        sha.update(salt);
        byte[] digest = sha.digest(data);
        byte[] n = name.getBytes(StandardCharsets.UTF_8);
        int total = round(132 + n.length + salt.length + digest.length, 8);
        ByteBuffer d = ByteBuffer.allocate(total);
        d.putLong(2).putLong(total - 16).putLong(data.length);
        d.put("sha256".getBytes(StandardCharsets.US_ASCII));
        d.position(56);
        d.putInt(n.length).putInt(salt.length).putInt(digest.length).putInt(0);
        d.position(132);
        d.put(n).put(salt).put(digest);
        byte[] meta = vbmeta(d.array(), key);
        int metaOffset = round(data.length, 4096);
        if (metaOffset + round(meta.length, 4096) + 4096 > partitionSize) {
            throw new GeneralSecurityException("Данные не помещаются в раздел " + name);
        }
        byte[] image = new byte[(int) partitionSize];
        System.arraycopy(data, 0, image, 0, data.length);
        System.arraycopy(meta, 0, image, metaOffset, meta.length);
        ByteBuffer.wrap(image, image.length - 64, 64)
                .put("AVBf".getBytes(StandardCharsets.US_ASCII)).putInt(1).putInt(0)
                .putLong(data.length).putLong(metaOffset).putLong(meta.length);
        return image;
    }

    // ---------------------------------------------------------------- GPT

    private static void writeDisk(ZipFile zip, File disk, List<Part> parts, Progress progress)
            throws IOException {
        long next = ALIGN;
        for (Part part : parts) {
            part.offset = next;
            next += roundLong(part.size, ALIGN);
        }
        long total = next + ALIGN;
        try (RandomAccessFile out = new RandomAccessFile(disk, "rw")) {
            out.setLength(0);
            out.setLength(total);
            for (Part part : parts) {
                progress.update("Записываю раздел " + part.name);
                if (part.data != null) {
                    out.seek(part.offset);
                    out.write(part.data);
                } else if (part.entry != null) {
                    try (InputStream in = zip.getInputStream(zip.getEntry(part.entry))) {
                        copyImage(in, out, part.offset, part.size);
                    }
                }
            }
            writeGpt(out, total, parts);
            out.getFD().sync();
        }
    }

    private static void writeGpt(RandomAccessFile out, long total, List<Part> parts)
            throws IOException {
        long sectors = total / SECTOR;
        ByteBuffer entries = ByteBuffer.allocate(128 * 128).order(ByteOrder.LITTLE_ENDIAN);
        for (int i = 0; i < parts.size(); i++) {
            Part part = parts.get(i);
            entries.position(i * 128);
            putGuid(entries, UUID.fromString("0fc63daf-8483-4772-8e79-3d69d8477de4"));
            putGuid(entries, UUID.randomUUID());
            entries.putLong(part.offset / SECTOR);
            entries.putLong(part.offset / SECTOR + (part.size + SECTOR - 1) / SECTOR - 1);
            entries.putLong(0);
            entries.put(part.name.getBytes(StandardCharsets.UTF_16LE));
        }
        CRC32 entriesCrc = new CRC32();
        entriesCrc.update(entries.array());
        UUID diskId = UUID.randomUUID();

        ByteBuffer mbr = ByteBuffer.allocate(SECTOR).order(ByteOrder.LITTLE_ENDIAN);
        mbr.position(446);
        mbr.put(new byte[] {0, 0, 2, 0, (byte) 0xee, -1, -1, -1});
        mbr.putInt(1).putInt((int) Math.min(sectors - 1, 0xffffffffL));
        mbr.put(510, (byte) 0x55).put(511, (byte) 0xaa);
        out.seek(0);
        out.write(mbr.array());

        for (int copy = 0; copy < 2; copy++) {
            long self = copy == 0 ? 1 : sectors - 1;
            long other = copy == 0 ? sectors - 1 : 1;
            long table = copy == 0 ? 2 : sectors - 33;
            ByteBuffer h = ByteBuffer.allocate(SECTOR).order(ByteOrder.LITTLE_ENDIAN);
            h.put("EFI PART".getBytes(StandardCharsets.US_ASCII)).putInt(0x00010000).putInt(92);
            h.putInt(0).putInt(0).putLong(self).putLong(other).putLong(34).putLong(sectors - 34);
            putGuid(h, diskId);
            h.putLong(table).putInt(128).putInt(128).putInt((int) entriesCrc.getValue());
            CRC32 crc = new CRC32();
            crc.update(h.array(), 0, 92);
            h.putInt(16, (int) crc.getValue());
            out.seek(table * SECTOR);
            out.write(entries.array());
            out.seek(self * SECTOR);
            out.write(h.array());
        }
    }

    private static void putGuid(ByteBuffer b, UUID id) {
        long high = id.getMostSignificantBits();
        b.putInt((int) (high >>> 32)).putShort((short) (high >>> 16)).putShort((short) high);
        long low = id.getLeastSignificantBits();
        for (int shift = 56; shift >= 0; shift -= 8) b.put((byte) (low >>> shift));
    }

    private static int round(int value, int step) { return (value + step - 1) / step * step; }
    private static long roundLong(long value, long step) { return (value + step - 1) / step * step; }
    private static byte[] pad(byte[] value, int step) {
        return Arrays.copyOf(value, round(value.length, step));
    }
    private static byte[] concat(byte[] first, byte[] second) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        out.write(first, 0, first.length);
        out.write(second, 0, second.length);
        return out.toByteArray();
    }
}
