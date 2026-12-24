# AndroBox: текущий технический статус

## Что работает в приложении

- Русскоязычный интерфейс в тёмной палитре, адаптивные экраны и единая резиновая прокрутка.
- Создание локальных профилей Android, LineageOS и других систем: выбор Android 7.0–16 (включая 12L), соответствующий API level, модель, объём памяти, разрешение и архитектура гостя. Это параметры профиля, а не перечень уже поддерживаемых загрузочных guest-образов.
- Просмотр, поиск, фильтрация, переименование и удаление профилей.
- Android Storage Access Framework для выбора файла; большие файлы потоково копируются во внутреннее хранилище AndroBox с проверкой свободного места и удалением частичной копии при ошибке. Импорт распознаёт лишь расширение/тип файла — загрузочность пока не проверяется.
- Хранение профилей и библиотеки образов в `SharedPreferences` Android через платформенный канал.
- Чтение базовых сведений о хосте, включая доступную RAM.
- Автоматический профиль RAM с осторожной оценкой: оставляет резерв хосту, ограничивает объём долей физической памяти, пересчитывает оценку при открытии экрана запуска. Можно переключиться на ручной объём.
- Признак AVF отображается как информация о прошивке, а не как доказательство возможности запускать гостевые ОС.
- GitHub Actions выполняет тесты Flutter, собирает release APK с runtime asset и прикладывает его к запуску workflow как artifact. Сквозная сборка прошла в [run 48996750332](https://github.com/Sashaddsww/AndroBox/actions/runs/48996750332); APK build не проверяет исполнение бинарного файла на Android-устройстве.
- GitHub Actions собирает ARM64/Bionic QEMU из закреплённого Termux recipe, собирает runtime ZIP с транзитивными `.so`-зависимостями и включает его в release APK отдельным CI-артефактом, не сохраняя бинарники в Git. Сквозная сборка QEMU runtime + release APK + Flutter tests успешна в [run 49082402654](https://github.com/Sashaddsww/AndroBox/actions/runs/49082402654).
- На Poco X8 Pro пользователь подтвердил QEMU 11.1.4, наличие `virt` и TCG, успешную инициализацию пустой `virt`/TCG машины, `virtio-net` с пустым `romfile=` и Cuttlefish-совместимого `virtio-blk-pci-non-transitional` с временным raw disk; последнее APK CI прошло в [run 49099258946](https://github.com/Sashaddsww/AndroBox/actions/runs/49099258946). Все init-пробы штатно завершают QEMU через monitor с `-S`, поэтому guest CPU не исполнялся и Android не загружался. Добавлен on-device app-specific staging path `getExternalFilesDir("cuttlefish")` с индикаторами наличия image ZIP и host package; пользователь подтвердил на Poco X8 Pro, что оба архива распознаны. Добавлена opt-in диагностика image ZIP/tar.gz без распаковки (до 4 GiB tar payload, до 100,000 entries), включая список образов/metadata и SHA-256 найденного `bootloader.qemu`; CI для исходной версии прошёл в [run 49130644908](https://github.com/Sashaddsww/AndroBox/actions/runs/49130644908), CI после обновления лимита выполняется. Пользовательский первый отчёт image ZIP подтвердил `config=phone`, девять `.img` (в том числе `super.img` 1,511,996,852 bytes) и общий `.img` payload 1,657,196,256 bytes. Скан host tar.gz на прежнем лимите прошёл 79 entries / 531,992,008 uncompressed bytes и остановился по safety limit до обнаружения `bootloader.qemu`; это не доказывает, что entry отсутствует. Нужна повторная проверка с новым APK. Runtime-зависимости проверяются по ZIP-путям/SHA-256/ARM64 ELF; сам QEMU запускается из `nativeLibraryDir`, поскольку Android запрещал `execve` из `files/`.

## Экспериментальный запуск гостя (не проверен на устройстве)

Кнопка «Запустить» на экране устройства извлекает `bootloader.qemu` из host package (AVB test key встроен в приложение), собирает на телефоне OS-диск и диск окружения (`GuestDisks.java`), отвечает U-Boot на запрос oemlock и запускает долгоживущий QEMU с журналами `serial.log`, `console.log`, `qemu.log` (`GuestMachine.java`). Формат GPT, sparse, AVB и env проверен только на синтетических образах вне Android. Загрузка U-Boot, ядра и Android не подтверждена. Нет vsock, сети, foreground service и экрана гостя. Разделы ниже местами описывают состояние до этого изменения.

## Чего приложение пока не делает

В APK теперь упаковывается экспериментальный QEMU ARM64 runtime, но полноценный backend виртуальной машины ещё не реализован: нет гостевого загрузчика, управления жизненным циклом, драйвера изображения или протокола управления. Runtime packaging и проверка `--version` не подтверждают запуск гостевой ОС. Поэтому:

- созданный профиль не является работающим виртуальным устройством;
- импорт образа сохраняет доступ к файлу, но не проверяет его загрузочность и не запускает его;
- Android/LineageOS, установка гостевого APK, снимки VM, сенсорная передача и метрики гостя не реализованы;
- интерфейс всегда показывает, что гостевая ОС не запущена, даже если QEMU runtime прошёл собственную smoke-проверку.

Наличие AVF-флага в Android package manager не означает, что стороннему приложению доступно создание произвольной VM. Публичное описание AVF указывает, что Java API находится в `@SystemApi` и требует ограниченного `MANAGE_VIRTUAL_MACHINE`; штатно это не API обычного стороннего приложения. Доступ через ADB-grant предназначен для разработки/тестирования на конкретном устройстве, а не для обычной установки пользователем. Кроме того, AVF Microdroid — не полноценная Android-система для произвольного Android userspace/ROM. См. [AOSP AVF API](https://android.googlesource.com/platform/packages/modules/Virtualization/+/refs/tags/aml_net_351410000/libs/framework-virtualization/README.md) и [инструкцию AOSP по AVF](https://source.android.com/docs/core/virtualization/tryavf).

Поддержка зависит от конкретного устройства, прошивки и доступных системных API. LineageOS-образы, как правило, требуют совместимых с целевым устройством компонентов; сам по себе `.img`/`.zip` файл не гарантирует загрузку.

## Сборка APK

Исходный checkout не содержит Gradle-проекта Android. Скрипт `tool/bootstrap_android.sh` формирует официальный Flutter Android scaffold во временном каталоге, затем интегрирует его Gradle-файлы, сохраняя нативный `MainActivity` AndroBox.

Локально при установленном Flutter SDK:

```bash
./tool/bootstrap_android.sh
flutter pub get
flutter test
flutter build apk --release
```

APK появится по пути `build/app/outputs/flutter-apk/app-release.apk`. GitHub Actions выполняет эти шаги после push, для pull request или вручную (Actions → Android APK → Run workflow); файл можно скачать из artifacts завершённого запуска.
