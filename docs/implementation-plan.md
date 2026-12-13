# План реализации AndroBox до готового приложения

Обновлено: 2026-12-12. Это рабочий план: по мере выполнения менять статус этапов и прикладывать ссылки на коммиты/CI и проверенные устройства. «Готово» означает реально загружаемую и управляемую гостевую Android-систему, а не готовый экран или сохранённый профиль.

## Техническое решение для первого runtime

Начинаем с **QEMU full-system, ARM64 guest, TCG**. Это наиболее проверяемый открытый путь к настоящему гостевому ядру и userspace в обычном APK без root и без закрытых ROM Virtual Master. Аппаратное ускорение не является условием первого запуска: на телефонах оно может быть недоступно; TCG будет медленнее, и это ограничение надо показать пользователю.

Публичная сборка Termux QEMU содержит ARM64 system target и Android-специфические исправления, в том числе для Android 12+; это полезное техническое подтверждение, но **не готовая интеграция**. Источник, патчи и бинарники надо закрепить по версиям, проверить лицензии/источники и воспроизводимо собрать для Android ABI. AVF не используется как обязательный механизм.

Первый гостевой вариант должен быть конкретным и воспроизводимым: один опубликованный open-source Android ARM64 образ с собственными kernel/boot/disk-компонентами и зафиксированной виртуальной машиной. Не поддерживать телефонные OTA и ZIP Virtual Master только по имени/расширению. Выбор версии в профиле становится обещанием запуска только после теста именно этой комбинации runtime + образ + устройство.

## Этапы и критерии приёмки

### 0. Продуктовая основа — выполнено частично

- [x] Создание/поиск/переименование/удаление профилей и локальная библиотека образов.
- [x] Импорт файла во внутреннее хранилище и честная маркировка неизвестной загрузочности.
- [x] Выбор версий Android 7.0–16 в метаданных профиля.
- [ ] Разделить «версия профиля», «образ проверен» и «гость запущен» в модели состояния; запретить ложный статус запуска.

### 1. Проверка runtime для Android ARM64 — двигатель и базовые capabilities проверены на Poco X8 Pro; этап закрыт частично

- [x] Зафиксировать QEMU 11.1.4, Termux recipe revision, динамические зависимости и license/source references; бинарники runtime остаются CI-артефактом, а не Git-файлами.
- [x] Собрать headless `qemu-system-aarch64` для ARM64 Android в GitHub Actions и подготовить runtime ZIP с manifest и SHA-256.
- [x] Связать reusable workflow с APK CI; APK включает runtime asset и QEMU executable как ABI-matched JNI payload, извлекаемый в Android `nativeLibraryDir` (путь запуска обновлён после подтверждённого `EACCES` из `files/`). Зависимости распаковываются в приватный каталог, SHA-256 и ARM64 ELF проверяются до ограниченного `--version`.
- [x] Уточнён состав prototype runtime: скрипт упаковки из pinned Termux prefix помещает в `share/qemu` только `keymaps`, а не весь QEMU data/firmware tree; это не проверка достаточности данных для guest boot. `qemu-common` recipe отдельно включает `share/qemu` ([pinned recipe](https://github.com/termux/termux-packages/blob/6204623c62367a5a8056e9b2584c2836f940d94e/packages/qemu-system-x86-64-headless/qemu-common.subpackage.sh), [AndroBox packager](../tool/package_qemu_android_runtime.sh)).
- [x] Пользователь подтвердил на Poco X8 Pro реальный запуск QEMU 11.1.4 (`--version`); ошибка `error=13` при запуске из `files/` устранена переносом ELF в извлекаемую `nativeLibraryDir`. CI проверил присутствие файла в APK и сохранение SHA-256 в [run 49009826592](https://github.com/Sashaddsww/AndroBox/actions/runs/49009826592).
- [x] Runtime-проба на устройстве успешно выполнила `-machine help` и `-accel help`; пользователь подтвердил `virt доступна; TCG доступен`. APK build и сохранение бинаря без изменения прошли в [run 49014014862](https://github.com/Sashaddsww/AndroBox/actions/runs/49014014862).
- [x] Пользователь подтвердил на Poco X8 Pro успешную инициализацию пустой `virt`/TCG машины и штатный выход через QEMU monitor после удаления ошибочного `-bios none` (QEMU воспринимал `none` как имя ROM-файла). В проверке задан `-S`: guest CPU не исполнялся; Android guest не загружался.
- [x] Добавлена отдельная runtime-проба `virtio-net` с `romfile=` и явным `-L` на bundled `share/qemu`; она инициализирует `virt`/TCG + user-mode network backend и завершает QEMU через monitor при `-S`. Пользователь подтвердил на Poco X8 Pro её успешный результат: `virtio-net с отключённой option ROM инициализирован`; Android guest не загружался. Сквозная сборка APK и Flutter tests успешны в [run 49082402654](https://github.com/Sashaddsww/AndroBox/actions/runs/49082402654). Это подтверждает безопасное отключение option ROM для init-пробы, но не U-Boot, guest network или Android boot.
- [ ] Протестировать долгоживущий QEMU процесс с реальным bootable Android guest; определить журнал загрузки, VNC и stop lifecycle.
- **Приёмка этапа частично закрыта:** на Poco X8 Pro проверено исполнение ARM64 QEMU 11.1.4, `virt` machine и TCG. Гостевая ОС ещё не стартовала.

### 2. Первый настоящий Android boot — не начат

**Кандидат для исследования:** официальный AOSP Cuttlefish ARM64 target `aosp_cf_arm64_only_phone-userdebug`. Независимый ARM64 Cuttlefish проект [x-kpanik/cuttledroid](https://github.com/x-kpanik/cuttledroid) сообщает о boot Android 16 на этом target (reference build `14654133`) через ADB `sys.boot_completed` на ARM64 AWS host; его без-GPU launcher использует Cuttlefish host stack/crosvm, KVM и SwiftShader. Это подтверждает пригодность image family под штатным Cuttlefish host, но не standalone QEMU/TCG в Android app. Заявленная доступность build `14654133` относится к состоянию на 2026-07 и сейчас не перепроверена; source и image artifacts в AndroBox не находятся.

Upstream QEMU manager настраивает ARM64 `virt`/GICv3, передаёт выбранный bootloader отдельным файлом через `-bios`, задаёт QEMU firmware/share directory через `-L` и подключает виртуальные накопители как virtio-blk ([QEMU manager](https://github.com/google/android-cuttlefish/blob/main/base/cvd/cuttlefish/host/libs/vm_manager/qemu_manager.cpp), [bootloader selection](https://github.com/google/android-cuttlefish/blob/main/base/cvd/cuttlefish/host/commands/assemble_cvd/flags/bootloader.cc), [QEMU firmware path](https://github.com/google/android-cuttlefish/blob/main/base/cvd/cuttlefish/host/libs/config/config_utils.cpp)). При обычном QEMU режиме ARM64 bootloader берётся из host artifacts `etc/bootloader_aarch64/bootloader.qemu`; `-L` отдельно указывает на каталог QEMU firmware/share (например, `<prefix>/share/qemu`), это не VM data directory. Ожидаемая upstream bootloader banner — `U-Boot 20`; официальный [гайд сборки Cuttlefish bootloader](https://source.android.com/docs/devices/cuttlefish/bootloader-dev) также описывает ARM64 `u-boot.bin`. Это Android boot flow Cuttlefish, не основание считать компонент UEFI ([bootloader banner](https://github.com/google/android-cuttlefish/blob/main/base/cvd/cuttlefish/host/libs/config/config_constants.h)). Fetch script запрашивает image ZIP и отдельный `cvd-host_package.tar.gz` для ветки `aosp-android-latest-release` и target `aosp_cf_arm64_only_phone-userdebug` ([fetch script](https://github.com/google/android-cuttlefish/blob/main/gigabyte-ampere-cuttlefish-installer/utils/download-ci-cf.sh)).

Из upstream `ImgZip` reader следует ожидаемая структура образного архива: partition `.img`-файлы, включая `super.img`, плюс `android-info.txt` и/или `cuttlefish-guest-config.txtpb`; логические разделы находятся внутри `super.img` ([image ZIP reader](https://github.com/google/android-cuttlefish/blob/main/base/cvd/cuttlefish/host/commands/assemble_cvd/android_build/img_zip.h)). Кроме исходных образов, Cuttlefish генерирует bootloader environment (`uenvcmd`, `bootcmd_android`) и подписанную AVB metadata partition, добавляет их и другие persistent state partitions в отдельный composite disk, который передаётся VM вторым виртуальным диском ([boot environment generation](https://github.com/google/android-cuttlefish/blob/main/base/cvd/cuttlefish/host/commands/assemble_cvd/boot_config.cc), [persistent disk layout](https://github.com/google/android-cuttlefish/blob/main/base/cvd/cuttlefish/host/commands/assemble_cvd/disk/initialize_instance_composite_disk.cc), [disk ordering](https://github.com/google/android-cuttlefish/blob/main/base/cvd/cuttlefish/host/commands/assemble_cvd/flags.cc)). Значит, просто скормить `boot.img`/`super.img` QEMU недостаточно: AndroBox потребуются нужные firmware/data assets и эквивалентная сборка дисков, boot environment и AVB state.

`cvd-host_package.tar.gz` — Linux/Cuttlefish host-комплект с дополнительным host stack, не payload, уже совместимый с AndroBox APK. Наличие и лицензии конкретных firmware/runtime-файлов ещё не проверены; сами CI архивы не скачивались. Скрипт загрузки задаёт пару по одному `BUILD_ID`: `aosp_cf_arm64_only_phone-img-${BUILD_ID}.zip` и `cvd-host_package.tar.gz` из `submitted/${BUILD_ID}/...`; для воспроизводимой проверки надо записать этот ID и брать оба файла из одной сборки, не смешивая независимые `latest`/LKG результаты. Ранее изученный AndroBox Actions run [49025560113](https://github.com/Sashaddsww/AndroBox/actions/runs/49025560113) не содержит Cuttlefish guest artifacts: в нём только `qemu-android-arm64-prototype` и APK, поэтому его нельзя трактовать как guest build ID. Доступ к `ci.android.com` в текущей исследовательской среде отсутствует; конкретный LKG ID, архивные листинги и hashes пока не получены.

Как ориентир найден community tool [`slp/cvd2img`](https://github.com/slp/cvd2img), GPL-3.0-or-later (зафиксированный HEAD `9868c600520504180f6444ef53e54493e2bddf20`). Он собирает GPT OS disk из `misc`, A/B копий boot/init_boot/vendor_boot/vbmeta, `super.img`, `userdata.img` и `metadata`, а отдельно — properties disk с `uboot_env`, vbmeta, FRP и bootconfig. Для преобразования/сборки вызывает `simg2img`, `mkenvimage_slim`, `avbtool` и использует Cuttlefish test key из host package. Но это лишь conversion reference: репозиторий не запускает QEMU и не доказывает boot на Android; bootconfig жёстко задаёт, например, `ddr_size=4915MB`, fixed vsock/service settings и `androidboot.hypervisor.version=cf-qemu_cli`. Текущий Cuttlefish source строит bootconfig из параметров instance, а для ARM64 оставляет hypervisor properties bootloader-у ([bootconfig generator](https://github.com/google/android-cuttlefish/blob/main/base/cvd/cuttlefish/host/commands/assemble_cvd/bootconfig_args.cpp)). Следовательно, эти старые constants нельзя переносить как готовые для current `aosp_cf_arm64_only_phone-userdebug`; значения нужно извлечь из matching build/config и проверить вместе с RAM/device map. GPL-3.0-or-later также требует отдельной лицензионной оценки.

**Вывод:** фактическая firmware identity/лицензии, состав текущих CI artifacts и минимальный воспроизводимый набор для standalone QEMU остаются открытыми. Upstream source и community converter не дают готовой, проверенной команды для QEMU 11.1.4 в Android sandbox.
- [ ] Получить официальный ARM64 image ZIP и соответствующий host package в разрешённой среде; кандидат reference build — `14654133/aosp_cf_arm64_only_phone-userdebug` (его boot на Linux/Cuttlefish/crosvm подтверждён сторонним проектом, но доступность build сейчас не перепроверена). Если он недоступен, получить текущий LKG целевого `aosp-android-latest-release`. Сохранить числовой build ID, оба URL, архивные листинги, hashes и лицензии; image и host package должны происходить из одного ID. Не коммитить большие/закрытые бинарники.
- [ ] В matching Cuttlefish host package сверить `etc/bootloader_aarch64/bootloader.qemu` — отдельный firmware для `-bios`; установить его точную identity, зависимости, лицензию и Android-совместимость. Не считать QEMU `share/qemu` из этого host package совместимым с AndroBox автоматически: его runtime собран отдельно, pinned Termux `qemu-common` устанавливает собственный `share/qemu` ([subpackage recipe](https://github.com/termux/termux-packages/blob/6204623c62367a5a8056e9b2584c2836f940d94e/packages/qemu-system-x86-64-headless/qemu-common.subpackage.sh)).
- [ ] Проверить, какие файлы из `share/qemu` Termux QEMU 11.1.4 нужны для ARM64 `virt` + Cuttlefish U-Boot. QEMU `virtio-net-pci` по умолчанию задаёт `romfile=efi-virtio.rom`; Cuttlefish QEMU manager создаёт такие NIC при tap/slirp networking и передаёт `-L` ([QEMU virtio-net PCI](https://github.com/qemu/qemu/blob/v11.1.4/hw/virtio/virtio-net-pci.c), [PCI ROM loading](https://github.com/qemu/qemu/blob/v11.1.4/hw/pci/pci.c), [Cuttlefish QEMU manager](https://github.com/google/android-cuttlefish/blob/main/base/cvd/cuttlefish/host/libs/vm_manager/qemu_manager.cpp)). Текущий AndroBox bundler кладёт только `share/qemu/keymaps`, не `efi-virtio.rom` ([runtime packaging](../tool/package_qemu_android_runtime.sh)); без ROM или явного отключения её загрузки сетевой VM может завершиться с ошибкой поиска файла. `-bios` firmware из Cuttlefish host package и `share/qemu` из pinned Termux runtime — отдельные компоненты.
- [ ] Установить точную лицензию и происхождение QEMU `efi-virtio.rom` до включения в APK. История QEMU связывает ROM с iPXE ([добавление](https://github.com/qemu/qemu/commit/8a24d3cb9be9), [обновление бинарей](https://github.com/qemu/qemu/commit/3e570a9ae9b9)); iPXE указывает, что результирующая лицензия зависит от состава конкретного бинаря ([COPYING](https://github.com/ipxe/ipxe/blob/master/COPYING)). Локальный audit `virtio-net.efidrv` на iPXE HEAD `5368570502b5cc8bd9381ceec03e1c2afe449a34` дал GPL-2.0-or-later, но это не исходная ревизия и не `.efirom`, встроенный в QEMU (последний QEMU binary update датирован 2020 годом); точный bundled blob пока не очищен для распространения.
- [ ] Проверить безопасное отсутствие ROM: QEMU PCI-код пропускает загрузку option ROM при пустом `romfile=`, а стандартный Cuttlefish Android environment запускает disk boot через U-Boot `bootcmd_android`, не PXE/UEFI network boot ([PCI ROM loading](https://github.com/qemu/qemu/blob/v11.1.4/hw/pci/pci.c), [Cuttlefish boot environment](https://github.com/google/android-cuttlefish/blob/main/base/cvd/cuttlefish/host/commands/assemble_cvd/boot_config.cc)). Пользователь подтвердил на Poco X8 Pro только init-пробу QEMU Android build + `virtio-net`/user backend без ROM; полноценная boot-конфигурация ещё не подтверждена. Отдельно остаётся проверить matching U-Boot и сетевую работу внутри гостя. Старый пустой `virt` smoke test не задаёт `-L` и не создаёт NIC.
- [ ] Проверить подлинность/целостность официального guest image и совместимость `boot.img`, `super.img`, `vbmeta.img` с выбранным firmware и virtio дисками.
- [ ] Зафиксировать виртуальную плату, firmware, CPU, RAM, disk bus и параметры загрузки; включить только комбинацию, прошедшую boot-test.
- [ ] Реализовать проверку фактического содержимого образа и понятный отказ для OTA/неподдерживаемых ZIP/архивов.
- [ ] Сохранить журнал загрузки и точное состояние `starting / running / stopped / failed`; состояние `running` ставить только после подтверждения гостя (ADB/system property), а не после старта процесса QEMU.
- **Приёмка:** известный Android guest доходит до системной загрузки на реальном ARM64 телефоне; после принудительного завершения AndroBox не оставляет профиль ложно «запущенным».

### 3. Управление машиной и экран гостя

- [ ] Вынести запуск в foreground service с постоянным уведомлением, отменой, таймаутами, корректным stop/restart и восстановлением после пересоздания Activity.
- [ ] Подключить консоль к гостю (локальный VNC/SPICE или подходящий framebuffer), ввод касаний/клавиатуры/кнопок, поворот и масштабирование.
- [ ] Добавить ограничения ресурсов, проверку свободного места, безопасные пути файлов и обработку логов/ошибок.
- **Приёмка:** пользователь видит реальный экран гостя и может взаимодействовать с ним; stop действительно завершает VM и освобождает ресурсы.

### 4. APK и приложения гостя

- [ ] Передача APK из SAF в гостевой ADB transport, проверка результата установки и ошибок.
- [ ] Получение списка/метаданных установленных пакетов из гостя, запуск/удаление пакетов.
- **Приёмка:** установка тестового APK подтверждается внутри Android guest; операции не подменяются локальным каталогом хоста.

### 5. Данные, снимки и несколько устройств

- [ ] Персистентный диск гостя с миграциями формата и проверкой свободного места.
- [ ] Снимки/восстановление только если выбранный формат и QEMU monitor обеспечивают согласованный snapshot; в противном случае честно ограничить функцию.
- [ ] Защита от одновременного запуска одного диска, лимиты числа VM и очистка после удаления.
- **Приёмка:** перезагрузка сохраняет состояние гостя; snapshot восстанавливает проверенный тестовый сценарий; два профиля не повреждают общие файлы.

### 6. Релиз и фактическая готовность

- [ ] CI: unit/widget tests, Android build, runtime/package license checks, engine smoke tests и artifact APK.
- [ ] Установить release APK и прогнать чек-лист на поддерживаемых реальных ARM64 устройствах; задокументировать Android host versions и известные ограничения.
- [ ] Обновить README, совместимость образов/устройств, privacy/security notes, размер загрузки и ожидаемую производительность.
- **Определение «ГОТОВО»:** чистая установка → импорт/создание поддерживаемого гостя → Android действительно загружается → touch/navigation → установить/запустить/удалить APK → stop/restart и сохранение данных → диагностика отказа, без фиктивных состояний. Остальные версии Android и LineageOS добавляются поштучно после boot-тестов.

## Текущий прогресс

- Этап 0: профили и импорт сделаны частично; гостевого runtime ещё нет.
- Архитектурное направление этапа 1 выбрано: QEMU TCG, ARM64, headless, без обязательного AVF.
- Reproducible-build prototype `.github/workflows/qemu-android-runtime.yml` собирает QEMU 11.1.4 через закреплённый Termux recipe revision `6204623c62367a5a8056e9b2584c2836f940d94e`.
- [x] QEMU package и runtime bundle CI собраны/загружены в [run 48989860279](https://github.com/Sashaddsww/AndroBox/actions/runs/48989860279); runtime ZIP artifact `qemu-android-arm64-prototype` размером 25,975,249 bytes. Это build+package evidence, не Android execution evidence.
- [x] APK workflow вызывает runtime workflow, скачивает bundle и встраивает его как asset; локальные бинарные runtime assets исключены из Git.
- [x] Реализованы нативная распаковка и ограниченная smoke-проверка QEMU `--version`; UI сообщает готовность движка отдельно от гостя.
- [x] Сквозной APK CI прошёл: [run 48996750332](https://github.com/Sashaddsww/AndroBox/actions/runs/48996750332) успешно собрал runtime bundle, запустил Flutter tests, собрал release APK и загрузил `androbox-release-apk` artifact.
- [x] На Poco X8 Pro подтверждены запуск QEMU 11.1.4, `-machine help`, наличие TCG и инициализация пустой `virt` машины с monitor quit.
- Гостевой Android boot, загрузчик и управление полноценной VM остаются неподтверждёнными. Следующий основной шаг — проверить состав/лицензии Cuttlefish guest/firmware artifacts и определить минимальную bootable конфигурацию; наличия `virt`/TCG и пустой machine init для этого недостаточно.
