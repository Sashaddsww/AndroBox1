import 'package:flutter/material.dart';

import '../data/device_repository.dart';
import '../data/native_bridge.dart';
import '../domain/device_profile.dart';
import 'app_theme.dart';
import 'components.dart';
import 'device_screens.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final NativeBridge _bridge = NativeBridge();
  late final DeviceRepository _repository = DeviceRepository(_bridge);
  HostCapabilities _host = HostCapabilities.unknown();
  int _tab = 0;
  bool _hostLoaded = false;

  @override
  void initState() {
    super.initState();
    _repository.load();
    _bridge.getHostCapabilities().then((value) {
      if (mounted) setState(() { _host = value; _hostLoaded = true; });
    });
  }

  @override
  void dispose() {
    _repository.dispose();
    super.dispose();
  }

  Future<void> _createDevice() async {
    final created = await Navigator.of(context).push<DeviceProfile>(
      MaterialPageRoute(
        builder: (_) => CreateDeviceScreen(repository: _repository, bridge: _bridge, host: _host, hostLoaded: _hostLoaded),
      ),
    );
    if (created != null && mounted) setState(() => _tab = 1);
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(repository: _repository, host: _host, hostLoaded: _hostLoaded,
          onCreate: _createDevice, onOpenTab: (index) => setState(() => _tab = index)),
      DevicesScreen(repository: _repository, onCreate: _createDevice, host: _host, hostLoaded: _hostLoaded),
      SystemsScreen(repository: _repository, bridge: _bridge, onCreateDevice: _createDevice),
      SettingsScreen(repository: _repository, host: _host),
    ];
    return AnimatedBuilder(
      animation: _repository,
      builder: (context, _) {
        if (!_repository.ready) return const _LoadingScreen();
        return Scaffold(
          body: IndexedStack(index: _tab, children: pages),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (index) => setState(() => _tab = index),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.grid_view_rounded), label: 'Обзор'),
              NavigationDestination(icon: Icon(Icons.devices_rounded), label: 'Устройства'),
              NavigationDestination(icon: Icon(Icons.memory_rounded), label: 'Образы'),
              NavigationDestination(icon: Icon(Icons.tune_rounded), label: 'Настройки'),
            ],
          ),
        );
      },
    );
  }
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) => const Scaffold(
        body: Center(child: CircularProgressIndicator(color: AppColors.accent)),
      );
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.repository, required this.host,
    required this.hostLoaded, required this.onCreate, required this.onOpenTab});

  final DeviceRepository repository;
  final HostCapabilities host;
  final bool hostLoaded;
  final VoidCallback onCreate;
  final ValueChanged<int> onOpenTab;

  @override
  Widget build(BuildContext context) {
    final recent = repository.profiles.isEmpty ? null : repository.profiles.last;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(22, 13, 22, 28),
              sliver: SliverList.list(children: [
                const _BrandHeader(),
                const SizedBox(height: 31),
                const Eyebrow('ЛОКАЛЬНО · БЕЗ УЧЁТНОЙ ЗАПИСИ'),
                const SizedBox(height: 9),
                Text('Твоя лаборатория\nAndroid-систем', style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  color: AppColors.text, fontWeight: FontWeight.w600, height: 1.13, letterSpacing: -1.1,
                )),
                const SizedBox(height: 10),
                Text('Конфигурации и образы хранятся на этом устройстве.',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.muted, height: 1.45)),
                const SizedBox(height: 25),
                _HostNotice(host: host, loaded: hostLoaded),
                const SizedBox(height: 25),
                Row(children: [
                  const Expanded(child: SectionTitle('Мои устройства')),
                  Text('${repository.profiles.length}', style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                  const SizedBox(width: 6),
                  IconButton(tooltip: 'Все устройства', onPressed: () => onOpenTab(1),
                    icon: const Icon(Icons.arrow_forward_rounded, size: 19, color: AppColors.muted)),
                ]),
                const SizedBox(height: 10),
                if (recent == null)
                  _EmptyDevicesCard(onCreate: onCreate)
                else ...[
                  DeviceProfileCard(profile: recent, onTap: () => _openDetails(context, recent, repository, host, hostLoaded),
                    onRun: () => _openRuntime(context, recent, host, hostLoaded)),
                  if (repository.profiles.length > 1) ...[
                    const SizedBox(height: 10),
                    ...repository.profiles.reversed.skip(1).take(2).map((profile) => Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: DeviceListTile(profile: profile, onTap: () => _openDetails(context, profile, repository, host, hostLoaded)),
                    )),
                  ],
                  const SizedBox(height: 13),
                  OutlineAction(label: 'Создать устройство', icon: Icons.add_rounded, onPressed: onCreate),
                ],
                const SizedBox(height: 27),
                const SectionTitle('Как это работает'),
                const SizedBox(height: 11),
                const _RealityCard(),
                const SizedBox(height: 18),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _openDetails(BuildContext context, DeviceProfile profile, DeviceRepository repository,
    HostCapabilities host, bool hostLoaded) async {
  await Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => DeviceDetailScreen(profile: profile, repository: repository, host: host, hostLoaded: hostLoaded),
  ));
}

void _openRuntime(BuildContext context, DeviceProfile profile, HostCapabilities host, bool hostLoaded) {
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => RuntimeScreen(profile: profile, host: host, hostLoaded: hostLoaded),
  ));
}

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key, required this.repository, required this.onCreate, required this.host, required this.hostLoaded});
  final DeviceRepository repository;
  final VoidCallback onCreate;
  final HostCapabilities host;
  final bool hostLoaded;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  final _search = TextEditingController();
  String _filter = 'Все';

  @override
  void dispose() { _search.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final profiles = widget.repository.profiles.where((profile) {
      final matchesName = profile.name.toLowerCase().contains(query) || profile.systemName.toLowerCase().contains(query);
      return matchesName && (_filter == 'Все' || _filter == 'С образом' && profile.hasImage || _filter == 'Без образа' && !profile.hasImage);
    }).toList().reversed.toList();
    return Scaffold(
      body: SafeArea(bottom: false, child: CustomScrollView(
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        slivers: [SliverPadding(padding: const EdgeInsets.fromLTRB(21, 23, 21, 28),
          sliver: SliverList.list(children: [
            const Eyebrow('КОНФИГУРАЦИИ'), const SizedBox(height: 8),
            const PageTitle('Устройства'),
            const SizedBox(height: 7),
            const SupportingText('Локальные профили виртуальных устройств.'),
            const SizedBox(height: 19),
            TextField(controller: _search, onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Поиск по названию')),
            const SizedBox(height: 12),
            Wrap(spacing: 8, children: ['Все', 'С образом', 'Без образа'].map((label) => ChoiceChip(
              label: Text(label), selected: _filter == label,
              onSelected: (_) => setState(() => _filter = label),
            )).toList()),
            const SizedBox(height: 17),
            if (profiles.isEmpty)
              EmptyStateCard(icon: query.isEmpty ? Icons.devices_other_rounded : Icons.search_off_rounded,
                title: query.isEmpty ? 'Пока пусто' : 'Ничего не найдено',
                description: query.isEmpty ? 'Создай профиль устройства, чтобы сохранить его параметры и связать с образом системы.' : 'Попробуй изменить запрос или фильтр.',
                action: query.isEmpty ? OutlineAction(label: 'Создать профиль', icon: Icons.add_rounded, onPressed: widget.onCreate) : null)
            else ...profiles.map((profile) => Padding(
              padding: const EdgeInsets.only(bottom: 11),
              child: DeviceProfileCard(profile: profile,
                onTap: () => _openDetails(context, profile, widget.repository, widget.host, widget.hostLoaded),
                onRun: () => _openRuntime(context, profile, widget.host, widget.hostLoaded)),
            )),
            const SizedBox(height: 7),
            if (profiles.isNotEmpty) OutlineAction(label: 'Новый профиль', icon: Icons.add_rounded, onPressed: widget.onCreate),
          ])),
        ],
      )),
    );
  }
}

class SystemsScreen extends StatefulWidget {
  const SystemsScreen({super.key, required this.repository, required this.bridge, required this.onCreateDevice});
  final DeviceRepository repository;
  final NativeBridge bridge;
  final VoidCallback onCreateDevice;

  @override
  State<SystemsScreen> createState() => _SystemsScreenState();
}

class _SystemsScreenState extends State<SystemsScreen> {
  bool _picking = false;

  Future<void> _importImage() async {
    setState(() => _picking = true);
    try {
      final picked = await widget.bridge.pickSystemImage();
      if (picked == null || !mounted) return;
      final image = SystemImage(name: picked.name, uri: picked.uri, mimeType: picked.mimeType,
        sizeBytes: picked.sizeBytes, addedAt: DateTime.now(), localPath: picked.localPath, format: picked.format);
      await widget.repository.addImage(image);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('«${picked.name}» скопирован в AndroBox. Загрузочность пока не проверена.')),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString().replaceFirst('Bad state: ', ''))));
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(bottom: false, child: CustomScrollView(
      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      slivers: [SliverPadding(padding: const EdgeInsets.fromLTRB(21, 23, 21, 28),
        sliver: SliverList.list(children: [
          const Eyebrow('ФАЙЛЫ И СИСТЕМЫ'), const SizedBox(height: 8), const PageTitle('Образы'),
          const SizedBox(height: 7),
          const SupportingText('Добавляй свои сборки, включая LineageOS. Файл будет доступен приложению, но это ещё не запускаемая виртуальная машина.'),
          const SizedBox(height: 20),
          _ImageImportHero(loading: _picking, onPressed: _picking ? null : _importImage),
          const SizedBox(height: 24),
          Row(children: [const Expanded(child: SectionTitle('Моя библиотека')),
            Text('${widget.repository.images.length}', style: const TextStyle(color: AppColors.muted))]),
          const SizedBox(height: 11),
          if (widget.repository.images.isEmpty)
            const EmptyStateCard(icon: Icons.inventory_2_outlined, title: 'Образы ещё не добавлены',
              description: 'Выбери файл образа в хранилище. AndroBox сохранит ссылку на него и покажет его в конфигурациях.')
          else ...widget.repository.images.reversed.map((image) => Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: _ImageTile(image: image, onDelete: () => _confirmDeleteImage(context, widget.repository, image)),
          )),
          const SizedBox(height: 16),
          const _CompatibilityNote(),
          const SizedBox(height: 18),
          OutlineAction(label: 'Создать профиль устройства', icon: Icons.add_rounded, onPressed: widget.onCreateDevice),
        ])),
      ],
    )),
  );
}

Future<void> _confirmDeleteImage(BuildContext context, DeviceRepository repository, SystemImage image) async {
  final remove = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
    title: const Text('Удалить образ из библиотеки?'),
    content: Text('Файл «${image.name}» останется в хранилище телефона.'),
    actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
      FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Удалить'))],
  ));
  if (remove == true) await repository.removeImage(image.uri);
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.repository, required this.host});
  final DeviceRepository repository;
  final HostCapabilities host;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(bottom: false, child: CustomScrollView(
      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      slivers: [SliverPadding(padding: const EdgeInsets.fromLTRB(21, 23, 21, 30),
        sliver: SliverList.list(children: [
          const Eyebrow('ПРИЛОЖЕНИЕ'), const SizedBox(height: 8), const PageTitle('Настройки'),
          const SizedBox(height: 7), const SupportingText('Приватность, устройство и локальные данные.'),
          const SizedBox(height: 23),
          const SectionTitle('Устройство'), const SizedBox(height: 11),
          InfoCard(children: [
            InfoLine(label: 'Модель', value: host.device),
            InfoLine(label: 'Android', value: host.apiLevel == 0 ? 'Не удалось определить' : '${host.androidVersion} · API ${host.apiLevel}'),
            InfoLine(label: 'Архитектура хоста', value: host.architecture),
            InfoLine(label: 'Оперативная память', value: host.memoryGb == 0 ? '—' : '${host.memoryGb} GB'),
            InfoLine(label: 'Свободно сейчас', value: host.availableMemoryMb == 0 ? '—' : _formatBytes(host.availableMemoryMb * 1024)),
            InfoLine(label: 'AVF в прошивке', value: host.virtualizationFramework ? 'Обнаружен флаг ОС' : 'Не обнаружен'),
          ]),
          const SizedBox(height: 7),
          const Text('Флаг AVF — лишь характеристика прошивки, а не подтверждение возможности запускать пользовательские Android-образы.',
            style: TextStyle(color: AppColors.faint, fontSize: 12, height: 1.45)),
          const SizedBox(height: 25),
          const SectionTitle('Хранилище'), const SizedBox(height: 11),
          InfoCard(children: [
            InfoLine(label: 'Профили устройств', value: '${repository.profiles.length}'),
            InfoLine(label: 'Ссылки на образы', value: '${repository.images.length}'),
            InfoLine(label: 'Где хранятся данные', value: 'На этом устройстве'),
          ]),
          const SizedBox(height: 10),
          OutlineAction(label: 'Удалить локальные данные', icon: Icons.delete_outline_rounded,
            onPressed: () => _clearData(context, repository), danger: true),
          const SizedBox(height: 25),
          const SectionTitle('О приложении'), const SizedBox(height: 11),
          const _AboutCard(),
          const SizedBox(height: 20),
        ])),
      ],
    )),
  );

  Future<void> _clearData(BuildContext context, DeviceRepository repository) async {
    final shouldClear = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Удалить все данные?'),
      content: const Text('Профили и библиотека образов будут удалены из AndroBox. Исходные файлы на телефоне не затрагиваются.'),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Удалить'))],
    ));
    if (shouldClear != true) return;
    for (final profile in repository.profiles.toList()) { await repository.remove(profile.id); }
    for (final image in repository.images.toList()) { await repository.removeImage(image.uri); }
  }
}

class _BrandHeader extends StatelessWidget {
  const _BrandHeader();
  @override
  Widget build(BuildContext context) => Row(children: [
    Container(width: 36, height: 36, decoration: BoxDecoration(color: AppColors.surfaceRaised,
      border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(12)),
      child: const Icon(Icons.smartphone_rounded, color: AppColors.text, size: 19)),
    const SizedBox(width: 10),
    const Text('AndroBox', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: -.3)),
    const Spacer(),
    Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(20)),
      child: const Row(children: [Icon(Icons.shield_outlined, size: 13, color: AppColors.green), SizedBox(width: 6),
        Text('На устройстве', style: TextStyle(fontSize: 11, color: AppColors.muted))])),
  ]);
}

class _HostNotice extends StatelessWidget {
  const _HostNotice({required this.host, required this.loaded});
  final HostCapabilities host;
  final bool loaded;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(19),
      gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [Color(0xFF202636), Color(0xFF191A21), Color(0xFF17171D)]),
      border: Border.all(color: const Color(0xFF353C4C))),
    padding: const EdgeInsets.all(17),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(width: 34, height: 34, decoration: BoxDecoration(color: AppColors.accent.withOpacity(.12), borderRadius: BorderRadius.circular(11)),
          child: const Icon(Icons.memory_rounded, size: 18, color: AppColors.accent)),
        const SizedBox(width: 10),
        const Expanded(child: Text('Среда выполнения', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
        Container(width: 7, height: 7, decoration: const BoxDecoration(color: AppColors.amber, shape: BoxShape.circle)),
      ]),
      const SizedBox(height: 15),
      const Text('Гостевая система пока не запускается', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.25)),
      const SizedBox(height: 6),
      const Text('Сейчас можно создать профиль и добавить образ. В приложении ещё нет движка, который мог бы загрузить Android или LineageOS.',
        style: TextStyle(color: AppColors.muted, fontSize: 12, height: 1.5)),
      const SizedBox(height: 13),
      Wrap(spacing: 7, runSpacing: 7, children: [
        _Tag(label: loaded && host.virtualizationFramework ? 'AVF: флаг найден' : loaded ? 'AVF: флаг не найден' : 'Проверяем устройство', icon: Icons.info_outline_rounded),
        if (loaded && host.memoryGb > 0) _Tag(label: '${host.memoryGb} GB RAM', icon: Icons.storage_rounded),
      ]),
    ]),
  );
}

class _Tag extends StatelessWidget {
  const _Tag({required this.label, required this.icon});
  final String label; final IconData icon;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
    decoration: BoxDecoration(color: Colors.black.withOpacity(.15), borderRadius: BorderRadius.circular(9)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 12, color: AppColors.muted), const SizedBox(width: 5),
      Text(label, style: const TextStyle(color: AppColors.muted, fontSize: 10))]));
}

class _EmptyDevicesCard extends StatelessWidget {
  const _EmptyDevicesCard({required this.onCreate});
  final VoidCallback onCreate;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(17, 17, 17, 16),
    decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(18)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Icon(Icons.add_to_home_screen_rounded, size: 21, color: AppColors.accent),
      const SizedBox(height: 12),
      const Text('Пока нет профилей', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
      const SizedBox(height: 5),
      const Text('Создай конфигурацию и выбери параметры устройства. Она сохранится локально.',
        style: TextStyle(color: AppColors.muted, fontSize: 12, height: 1.45)),
      const SizedBox(height: 14),
      FilledButton.icon(onPressed: onCreate, icon: const Icon(Icons.add_rounded, size: 18), label: const Text('Создать профиль')),
    ]),
  );
}

class _RealityCard extends StatelessWidget {
  const _RealityCard();
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.border)),
    child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(Icons.fact_check_outlined, size: 18, color: AppColors.green), SizedBox(width: 11),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Без фиктивных запусков', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        SizedBox(height: 5),
        Text('Статус профиля не означает, что Android загружен. Запуск станет доступен только после интеграции совместимого VM-движка.',
          style: TextStyle(color: AppColors.muted, fontSize: 11, height: 1.45)),
      ])),
    ]),
  );
}

class _ImageImportHero extends StatelessWidget {
  const _ImageImportHero({required this.loading, required this.onPressed});
  final bool loading; final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(19)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: 42, height: 42, decoration: BoxDecoration(color: AppColors.accentSurface, borderRadius: BorderRadius.circular(13)),
        child: const Icon(Icons.archive_outlined, color: AppColors.accent, size: 21)),
      const SizedBox(height: 14),
      const Text('Добавь свою сборку', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
      const Text('Файл будет скопирован в хранилище AndroBox, чтобы будущий runtime мог открыть его без зависимости от исходной папки.',
        style: TextStyle(color: AppColors.muted, fontSize: 12, height: 1.5)),
      const SizedBox(height: 15),
      SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: onPressed,
        icon: loading ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.upload_file_rounded, size: 18),
        label: Text(loading ? 'Открываем файлы…' : 'Выбрать файл'))),
    ]),
  );
}

class _ImageTile extends StatelessWidget {
  const _ImageTile({required this.image, required this.onDelete});
  final SystemImage image; final VoidCallback onDelete;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(15)),
    child: Row(children: [
      Container(width: 39, height: 39, decoration: BoxDecoration(color: AppColors.surfaceRaised, borderRadius: BorderRadius.circular(12)),
        child: const Icon(Icons.insert_drive_file_outlined, color: AppColors.accent, size: 19)),
      const SizedBox(width: 11),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(image.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4), Text('${_formatBytes(image.sizeBytes)} · ${_imageFormatLabel(image.format)}',
          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.muted, fontSize: 10)),
      ])),
      IconButton(tooltip: 'Убрать из библиотеки', onPressed: onDelete, icon: const Icon(Icons.more_horiz_rounded, color: AppColors.muted)),
    ]),
  );
}

class _CompatibilityNote extends StatelessWidget {
  const _CompatibilityNote();
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: AppColors.accentSurface.withOpacity(.52), borderRadius: BorderRadius.circular(15)),
    child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(Icons.info_outline_rounded, size: 17, color: AppColors.accent), SizedBox(width: 9),
      Expanded(child: Text('Импорт не проверяет загрузочность. ZIP вида rom_… от Virtual Master помечается как фирменный ROM-архив, а не как готовый QEMU-диск; для запуска нужен совместимый формат и backend.',
        style: TextStyle(color: Color(0xFFC4CEE9), fontSize: 11, height: 1.5))),
    ]));
}

class _AboutCard extends StatelessWidget {
  const _AboutCard();
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(16)),
    child: const Row(children: [
      Icon(Icons.smartphone_rounded, color: AppColors.text, size: 20), SizedBox(width: 11),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('AndroBox', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        SizedBox(height: 4), Text('Локальный менеджер профилей · 0.1.0', style: TextStyle(color: AppColors.muted, fontSize: 11)),
      ])),
      Icon(Icons.verified_user_outlined, color: AppColors.green, size: 17),
    ]));
}

class DeviceProfileCard extends StatelessWidget {
  const DeviceProfileCard({super.key, required this.profile, required this.onTap, required this.onRun});
  final DeviceProfile profile; final VoidCallback onTap; final VoidCallback onRun;
  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.surface, borderRadius: BorderRadius.circular(18),
    child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(18),
      child: Container(padding: const EdgeInsets.all(15), decoration: BoxDecoration(border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(18)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            _DeviceGlyph(tablet: profile.model.toLowerCase().contains('tablet')),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(profile.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4), Text(profile.systemName, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.muted, fontSize: 11)),
            ])),
            _ProfileStateChip(hasImage: profile.hasImage),
          ]),
          const SizedBox(height: 15),
          Wrap(spacing: 7, runSpacing: 7, children: [
            _SpecChip(icon: Icons.memory_outlined, label: profile.ramSummary),
            _SpecChip(icon: Icons.aspect_ratio_rounded, label: profile.resolution),
            _SpecChip(icon: Icons.architecture_rounded, label: profile.architecture),
          ]),
          const SizedBox(height: 13),
          Row(children: [
            Expanded(child: Text(profile.hasImage ? 'Образ: ${profile.image!.name}' : 'Профиль · без образа', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: AppColors.faint))),
            const SizedBox(width: 7),
            TextButton(onPressed: onRun, style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              child: const Text('Открыть', style: TextStyle(fontSize: 12))),
          ]),
        ])),
    ),
  );
}

class DeviceListTile extends StatelessWidget {
  const DeviceListTile({super.key, required this.profile, required this.onTap});
  final DeviceProfile profile; final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(color: AppColors.surface, borderRadius: BorderRadius.circular(15),
    child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(15),
      child: Container(padding: const EdgeInsets.all(13), decoration: BoxDecoration(border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(15)),
        child: Row(children: [_DeviceGlyph(tablet: false, compact: true), const SizedBox(width: 11),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(profile.name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 3), Text('${profile.systemName} · ${profile.ramSummary} RAM', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.muted, fontSize: 10)),
          ])), const Icon(Icons.chevron_right_rounded, color: AppColors.faint)])),
    ));
}

class _DeviceGlyph extends StatelessWidget {
  const _DeviceGlyph({required this.tablet, this.compact = false});
  final bool tablet; final bool compact;
  @override
  Widget build(BuildContext context) => Container(width: compact ? 38 : 43, height: compact ? 43 : 48,
    decoration: BoxDecoration(color: AppColors.surfaceRaised, borderRadius: BorderRadius.circular(13)),
    child: Icon(tablet ? Icons.tablet_android_rounded : Icons.phone_android_rounded,
      color: const Color(0xFFD1D1D9), size: compact ? 19 : 22));
}

class _ProfileStateChip extends StatelessWidget {
  const _ProfileStateChip({required this.hasImage});
  final bool hasImage;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    decoration: BoxDecoration(color: (hasImage ? AppColors.accent : AppColors.amber).withOpacity(.10), borderRadius: BorderRadius.circular(9)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(hasImage ? Icons.link_rounded : Icons.settings_suggest_outlined, size: 12, color: hasImage ? AppColors.accent : AppColors.amber),
      const SizedBox(width: 5), Text(hasImage ? 'Образ связан' : 'Настроено', style: TextStyle(fontSize: 9, color: hasImage ? AppColors.accent : AppColors.amber)),
    ]));
}

class _SpecChip extends StatelessWidget {
  const _SpecChip({required this.icon, required this.label});
  final IconData icon; final String label;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    decoration: BoxDecoration(color: AppColors.surfaceRaised, borderRadius: BorderRadius.circular(9)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 12, color: AppColors.muted), const SizedBox(width: 5),
      Text(label, style: const TextStyle(color: AppColors.muted, fontSize: 10))]));
}

String _imageFormatLabel(String format) => switch (format) {
      'qemu_disk_candidate' => 'кандидат QEMU-образа · не проверен',
      'vendor_rom_archive' => 'ROM-архив Virtual Master · не загружается напрямую',
      'android_package' => 'APK · приложение, не система',
      'overlay_asset' => 'дополнение, не система',
      'archive' => 'архив · не проверен',
      _ => 'формат не проверен',
    };

String _formatBytes(int bytes) {
  if (bytes <= 0) return 'размер неизвестен';
  if (bytes >= 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
  return '${(bytes / 1024).toStringAsFixed(0)} KB';
}
