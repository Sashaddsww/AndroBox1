package com.androbox.app;

import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * Owns the single long-running guest process. State is derived from the process
 * and the guest's own console output; nothing is reported as booted without the
 * guest's boot-completed marker. No Android APIs.
 */
final class GuestMachine {
    private static final String BOOTED_MARKER = "VIRTUAL_DEVICE_BOOT_COMPLETED";
    private static final int CONSOLES = 17;
    /** U-Boot asks this virtio console for the bootloader lock state and blocks on it. */
    private static final int OEMLOCK_CONSOLE = 10;
    private static final int LOG_TAIL = 12000;

    private String state = "stopped";
    private String message = "Гостевая система не запущена.";
    private Process process;
    private ServerSocket oemlock;
    private File directory;
    private volatile boolean booted;
    private volatile BootDiagnostics diagnostics = new BootDiagnostics();
    private volatile BootDiagnostics earlyDiagnostics = new BootDiagnostics();
    private boolean cancelled;
    private Thread worker;

    synchronized boolean busy() {
        return state.equals("preparing") || state.equals("booting") || state.equals("booted");
    }

    synchronized void start(File qemu, File libraries, File shareDirectory, File imageZip,
            File hostPackage, File workDirectory, int ramMb, int cpus) {
        if (busy() || (worker != null && worker.isAlive())) return;
        directory = workDirectory;
        cancelled = false;
        booted = false;
        diagnostics = new BootDiagnostics();
        earlyDiagnostics = new BootDiagnostics();
        state = "preparing";
        message = "Готовлю файлы…";
        worker = new Thread(() -> {
            try {
                run(qemu, libraries, shareDirectory, imageZip, hostPackage, ramMb, cpus);
            } catch (Exception error) {
                finish("failed", String.valueOf(error.getMessage()));
            }
        }, "androbox-guest");
        worker.start();
    }

    synchronized void stop() {
        cancelled = true;
        if (process != null) process.destroyForcibly();
        closeSocket();
        if (busy()) {
            state = "stopped";
            message = "Остановлено пользователем.";
        }
    }

    private void run(File qemu, File libraries, File shareDirectory, File imageZip,
            File hostPackage, int ramMb, int cpus) throws Exception {
        if (!directory.isDirectory() && !directory.mkdirs()) {
            throw new IOException("Не удалось создать каталог гостя.");
        }
        File bootloader = new File(directory, "bootloader.qemu");
        File osDisk = new File(directory, "os.img");
        File osReady = new File(directory, "os.ready");
        File persistent = new File(directory, "persistent.img");
        String stamp = imageZip.length() + ":" + imageZip.lastModified() + ":1";

        if (!bootloader.isFile() || !new File(directory, "host.ready").isFile()) {
            progress("Извлекаю загрузчик из host package (несколько минут)…");
            GuestDisks.extractFromTarGz(hostPackage,
                    new String[] {"etc/bootloader_aarch64/bootloader.qemu"},
                    new File[] {bootloader});
            write(new File(directory, "host.ready"), "1");
        }
        if (cancelled) return;
        if (!osDisk.isFile() || !stamp.equals(read(osReady))) {
            if (directory.getUsableSpace() < 5L * 1024 * 1024 * 1024) {
                throw new IOException("Нужно не менее 5 ГБ свободной памяти для дисков гостя.");
            }
            osReady.delete();
            GuestDisks.buildOsDisk(imageZip, osDisk, text -> {
                if (cancelled) throw new IllegalStateException("Остановлено.");
                progress(text);
            });
            write(osReady, stamp);
        }
        if (cancelled) return;
        // A failed boot leaves "reboot to bootloader" and used-up slot retries in misc.
        clearMisc(osDisk);
        progress("Создаю диск загрузочного окружения…");
        GuestDisks.buildPersistentDisk(persistent, AvbTestKey.PEM, GuestDisks.withoutDefined(
                bootconfig(ramMb), GuestDisks.vendorBootconfig(imageZip)));

        File serialLog = new File(directory, "serial.log");
        File consoleLog = new File(directory, "console.log");
        File qemuLog = new File(directory, "qemu.log");
        serialLog.delete();
        consoleLog.delete();

        Process started;
        synchronized (this) {
            if (cancelled) return;
            oemlock = new ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"));
            answerOemlock(oemlock);
            ProcessBuilder builder = new ProcessBuilder(command(qemu, shareDirectory, bootloader,
                    osDisk, persistent, serialLog, consoleLog, oemlock.getLocalPort(), ramMb, cpus));
            builder.directory(directory);
            builder.redirectErrorStream(true);
            builder.redirectOutput(qemuLog);
            builder.environment().put("LD_LIBRARY_PATH", libraries.getAbsolutePath());
            builder.environment().put("HOME", directory.getAbsolutePath());
            builder.environment().put("TMPDIR", directory.getAbsolutePath());
            process = started = builder.start();
            state = "booting";
            message = "Гость выполняется. Без аппаратного ускорения загрузка может идти десятки минут.";
        }
        while (!started.waitFor(3, java.util.concurrent.TimeUnit.SECONDS)) {
            diagnostics.scan(consoleLog);
            earlyDiagnostics.scan(serialLog);
            if (!booted && diagnostics.recoveryLoop()) {
                finish("failed", "Android зациклился в режиме восстановления, эмулятор остановлен. "
                        + "Причина в разделе «важное» журнала.");
                started.destroyForcibly();
                return;
            }
            if (!booted && (tail(consoleLog, 200000).contains(BOOTED_MARKER)
                    || tail(serialLog, 200000).contains(BOOTED_MARKER))) {
                synchronized (this) {
                    booted = true;
                    if (!cancelled) {
                        state = "booted";
                        message = "Android сообщил о завершении загрузки. Экран гостя пока не подключён.";
                    }
                }
            }
        }
        if (!cancelled) {
            finish("failed", "QEMU завершился с кодом " + started.exitValue() + ". Смотри журнал.");
        }
    }

    /** misc is the first partition of the OS disk: 1 MiB at offset 1 MiB. */
    static void clearMisc(File osDisk) throws IOException {
        try (RandomAccessFile disk = new RandomAccessFile(osDisk, "rw")) {
            disk.seek(1024 * 1024);
            disk.write(new byte[1024 * 1024]);
        }
    }

    static List<String> command(File qemu, File share, File bootloader, File osDisk,
            File persistent, File serialLog, File consoleLog, int oemlockPort, int ramMb, int cpus) {
        List<String> c = new ArrayList<>(Arrays.asList(qemu.getAbsolutePath(),
                "-L", share.getAbsolutePath(),
                "-machine", "virt,gic-version=3", "-accel", "tcg,thread=multi", "-cpu", "max",
                "-smp", String.valueOf(cpus), "-m", ramMb + "M",
                "-nodefaults", "-display", "none", "-rtc", "base=utc",
                "-bios", bootloader.getAbsolutePath(),
                "-chardev", "file,id=serial0,path=" + serialLog.getAbsolutePath(),
                "-serial", "chardev:serial0",
                "-device", "virtio-serial-pci-non-transitional,max_ports=31,id=virtio-serial"));
        for (int i = 0; i < CONSOLES; i++) {
            String backend = i == 0 ? "file,path=" + consoleLog.getAbsolutePath()
                    : i == OEMLOCK_CONSOLE ? "socket,host=127.0.0.1,port=" + oemlockPort : "null";
            c.add("-chardev");
            c.add(backend.replaceFirst("^([a-z]+)", "$1,id=hvc" + i));
            c.add("-device");
            c.add("virtconsole,bus=virtio-serial.0,chardev=hvc" + i);
        }
        File[] disks = {osDisk, persistent};
        for (int i = 0; i < disks.length; i++) {
            c.add("-drive");
            c.add("file=" + disks[i].getAbsolutePath() + ",if=none,format=raw,id=drive" + i);
            c.add("-device");
            c.add("virtio-blk-pci-non-transitional,drive=drive" + i + ",bootindex=" + (i + 1));
        }
        c.addAll(Arrays.asList("-device", "virtio-gpu-pci,xres=720,yres=1280",
                "-object", "rng-random,id=rng0,filename=/dev/urandom",
                "-device", "virtio-rng-pci-non-transitional,rng=rng0"));
        return c;
    }

    static String bootconfig(int ramMb) {
        return "androidboot.boot_devices=4010000000.pcie\n"
                + "androidboot.serialno=ANDROBOX0001\n"
                + "androidboot.ddr_size=" + ramMb + "MB\n"
                + "androidboot.lcd_density=320\n"
                + "androidboot.setupwizard_mode=DISABLED\n"
                + "androidboot.enable_bootanimation=0\n"
                + "androidboot.serialconsole=0\n"
                + "androidboot.fstab_suffix=cf.f2fs.hctr2\n"
                + "androidboot.enable_confirmationui=0\n"
                + "androidboot.hw_timeout_multiplier=50\n"
                + "androidboot.wifi_mac_prefix=5554\n"
                + "androidboot.hardware.gralloc=minigbm\n"
                + "androidboot.hardware.hwcomposer=ranchu\n"
                + "androidboot.hardware.hwcomposer.display_finder_mode=drm\n"
                + "androidboot.hardware.hwcomposer.display_framebuffer_format=rgba\n"
                + "androidboot.hardware.egl=angle\n"
                + "androidboot.hardware.vulkan=pastel\n"
                + "androidboot.cpuvulkan.version=4202496\n"
                + "androidboot.opengles.version=196609\n"
                // No host-side secure_env here, so use the guest's software HALs.
                + "androidboot.vendor.apex.com.android.hardware.keymint="
                + "com.android.hardware.keymint.rust_nonsecure\n"
                + "androidboot.vendor.apex.com.android.hardware.gatekeeper="
                + "com.android.hardware.gatekeeper.nonsecure\n"
                // The image ships several APEX variants of one module; apexd aborts
                // (and reboots to the bootloader) unless one of them is selected.
                + "androidboot.vendor.apex.com.android.hardware.graphics.composer="
                + "com.android.hardware.graphics.composer.ranchu\n"
                + "androidboot.vendor.apex.com.android.hardware.secure_element="
                + "com.android.hardware.secure_element\n"
                + "androidboot.vendor.apex.com.android.hardware.strongbox=none\n"
                + "androidboot.vendor.apex.com.android.hardware.weaver=none\n"
                + "androidboot.vendor.apex.com.google.emulated.camera.provider.hal="
                + "com.google.emulated.camera.provider.hal\n"
                + "androidboot.cuttlefish_service_bluetooth_checker=false\n"
                + "androidboot.wifi_impl=virt_wifi\n"
                // The light HAL aborts without an unprivileged vsock port and the
                // Thread HAL without a node id; system_server then never finishes.
                + "androidboot.vsock_lights_port=6900\n"
                + "androidboot.vsock_lights_cid=3\n"
                + "androidboot.openthread_node_id=1\n"
                + "androidboot.hypervisor.vm.supported=0\n"
                + "androidboot.hypervisor.protected_vm.supported=0\n";
    }

    /** Wire format: u32 command (bit 31 = response), u32 payload size, payload. */
    static void answerOemlock(ServerSocket server) {
        Thread thread = new Thread(() -> {
            try (Socket socket = server.accept()) {
                DataInputStream in = new DataInputStream(socket.getInputStream());
                OutputStream out = socket.getOutputStream();
                byte[] header = new byte[8];
                while (true) {
                    in.readFully(header);
                    ByteBuffer request = ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN);
                    int command = request.getInt(0);
                    int size = request.getInt(4);
                    if (size < 0 || size > 16) return;
                    in.readFully(new byte[size]);
                    // 0 allowed by carrier, 1 allowed by device, 2 allowed, 3 locked.
                    byte value = (byte) (command == 3 ? 0 : 1);
                    out.write(ByteBuffer.allocate(9).order(ByteOrder.LITTLE_ENDIAN)
                            .putInt(command | 0x80000000).putInt(1).put(value).array());
                    out.flush();
                }
            } catch (IOException closed) {
                // The guest stopped or the socket was closed by stop().
            }
        }, "androbox-oemlock");
        thread.setDaemon(true);
        thread.start();
    }

    synchronized Map<String, Object> status() {
        Map<String, Object> values = new HashMap<>();
        values.put("state", state);
        values.put("message", message);
        StringBuilder log = new StringBuilder();
        if (directory != null) {
            String notable = (earlyDiagnostics.report() + "\n" + diagnostics.report()).trim();
            if (!notable.isEmpty()) log.append("── важное ──\n").append(notable).append("\n\n");
            for (String name : new String[] {"qemu.log", "serial.log", "console.log"}) {
                String text = tail(new File(directory, name), LOG_TAIL / 2);
                if (!text.isEmpty()) log.append("── ").append(name).append(" ──\n").append(text).append('\n');
            }
        }
        values.put("log", log.toString());
        return values;
    }

    private synchronized void progress(String text) { message = text; }

    private synchronized void finish(String newState, String text) {
        if (!cancelled) {
            state = newState;
            message = text;
        }
        closeSocket();
    }

    private void closeSocket() {
        try {
            if (oemlock != null) oemlock.close();
        } catch (IOException ignored) {
            // Already closed.
        }
    }

    static String tail(File file, int limit) {
        try (RandomAccessFile in = new RandomAccessFile(file, "r")) {
            int length = (int) Math.min(in.length(), limit);
            byte[] data = new byte[length];
            in.seek(in.length() - length);
            in.readFully(data);
            return new String(data, StandardCharsets.UTF_8).replaceAll("\u001B\\[[0-9;?]*[A-Za-z]", "");
        } catch (IOException missing) {
            return "";
        }
    }

    private static String read(File file) throws IOException {
        if (!file.isFile()) return "";
        try (FileInputStream in = new FileInputStream(file)) {
            byte[] data = new byte[(int) file.length()];
            new DataInputStream(in).readFully(data);
            return new String(data, StandardCharsets.UTF_8);
        }
    }

    private static void write(File file, String text) throws IOException {
        try (RandomAccessFile out = new RandomAccessFile(file, "rw")) {
            out.setLength(0);
            out.write(text.getBytes(StandardCharsets.UTF_8));
        }
    }
}
