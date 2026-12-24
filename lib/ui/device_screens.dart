import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/device_repository.dart';
import '../data/native_bridge.dart';
import '../domain/device_profile.dart';
import 'components.dart';
import 'app_theme.dart';

class CreateDeviceScreen extends StatefulWidget {
  const CreateDeviceScreen({super.key, required this.repository, required this.bridge, required this.host, required this.hostLoaded});
  final DeviceRepository repository;
  final NativeBridge bridge;
  final HostCapabilities host;
  final bool hostLoaded;

  @override
  State<CreateDeviceScreen> createState() => _CreateDeviceScreenState();
}

class _CreateDeviceScreenState extends State<CreateDeviceScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController(text: 'Мой Android');
  int _step = 0;
  int _ram = 4;
  RamAllocation _ramAllocation = RamAllocation.automatic;
  late HostCapabilities _host = widget.host;
  late bool _hostLoaded = widget.hostLoaded;
  int _storage = 32;
  int _modelIndex = 0;
  AndroidRelease _version = AndroidRelease.profiles[1];
  int _resolutionIndex = 1;
  SystemFamily _family = SystemFamily.android;
  String _architecture = 'ARM64';
  SystemImage? _selectedImage;
  bool _saving = false;

  static const _models = ['Pixel 9', 'Pixel 8', 'Pixel Tablet', 'Своя конфигурация'];
  static const _resolutions = ['720 × 1600', '1080 × 2400', '1440 × 3120', '1600 × 2560'];

  @override
  void initState() {
    super.initState();
    if (!_hostLoaded) {
      widget.bridge.getHostCapabilities().then((capabilities) {
        if (!mounted) return;
        setState(() { _host = capabilities; _hostLoaded = true; });
      });
    }
  }

  @override
  void dispose() { _name.dispose(); super.dispose(); }

  Future<void> _importImage() async {
    try {
      final picked = await widget.bridge.pickSystemImage();
      if (picked == null || !mounted) return;
      final image = SystemImage(name: picked.name, uri: picked.uri, mimeType: picked.mimeType,
        sizeBytes: picked.sizeBytes, addedAt: DateTime.now(), localPath: picked.localPath, format: picked.format);
      await widget.repository.addImage(image);
      if (mounted) setState(() => _selectedImage = image);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(error.toString().replaceFirst('Bad state: ', ''))));
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) { setState(() => _step = 0); return; }
    setState(() => _saving = true);
    final freshHost = await widget.bridge.getHostCapabilities();
    if (!mounted) return;
    if (freshHost.totalMemoryMb > 0) { _host = freshHost; _hostLoaded = true; }
    final estimatedRam = _ramAllocation == RamAllocation.automatic
        ? MemoryAdvisor.recommendedRamGb(_host)
        : _ram;
    final profile = DeviceProfile(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: _name.text.trim(),
      family: _family,
      androidVersion: _version.version,
      apiLevel: _version.apiLevel,
      model: _models[_modelIndex],
      ramGb: estimatedRam ?? 0,
      ramAllocation: _ramAllocation,
      storageGb: _storage,
      resolution: _resolutions[_resolutionIndex],
      architecture: _architecture,
      createdAt: DateTime.now(),
      image: _selectedImage,
    );
    await widget.repository.add(profile);
    if (!mounted) return;
    Navigator.of(context).pop(profile);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(leading: IconButton(onPressed: () => Navigator.maybePop(context), icon: const Icon(Icons.arrow_back_rounded)),
      title: const Text('Новый профиль', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
    body: SafeArea(top: false, child: Form(key: _formKey, child: Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(22, 4, 22, 18), child: _StepIndicator(step: _step)),
      Expanded(child: AnimatedSwitcher(duration: const Duration(milliseconds: 220), child: _step == 0 ? _configurationForm() : _review())),
      Container(padding: const EdgeInsets.fromLTRB(20, 12, 20, 14), decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.border)), color: AppColors.background),
        child: Row(children: [
          if (_step > 0) ...[
            Expanded(child: OutlinedButton(onPressed: () => setState(() => _step = 0), child: const Text('Назад'))),
            const SizedBox(width: 10),
          ],
          Expanded(flex: 2, child: FilledButton(
            onPressed: _saving ? null : _step == 0 ? () {
              if (_formKey.currentState!.validate()) setState(() => _step = 1);
            } : _save,
            child: Text(_saving ? 'Сохраняем…' : _step == 0 ? 'Проверить профиль' : 'Сохранить профиль'),
          )),
        ])),
    ]))),
  );

  Widget _configurationForm() => ListView(
    key: const ValueKey('configure'), physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
    padding: const EdgeInsets.fromLTRB(21, 2, 21, 24), children: [
      const Eyebrow('ШАГ 1 ИЗ 2'), const SizedBox(height: 8),
      const Text('Параметры устройства', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600, letterSpacing: -.7)),
      const SizedBox(height: 6),
      const SupportingText('Это сохранённый профиль для будущего движка виртуализации — не запущенная система.'),
      const SizedBox(height: 21),
      _FieldGroup(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _FieldLabel('Название профиля'),
        TextFormField(controller: _name, maxLength: 32, validator: (value) => value == null || value.trim().isEmpty ? 'Укажи название' : null,
          decoration: const InputDecoration(hintText: 'Например, Pixel для тестов', counterText: '')),
        const SizedBox(height: 16), const _FieldLabel('Модель устройства'),
        Wrap(spacing: 8, children: List.generate(_models.length, (index) => ChoiceChip(
          label: Text(_models[index]), selected: _modelIndex == index,
          onSelected: (_) => setState(() => _modelIndex = index),
        ))),
      ])),
      const SizedBox(height: 11),
      _FieldGroup(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _FieldLabel('Семейство системы'),
        _FamilyChoice(value: _family, onChanged: (value) => setState(() => _family = value)),
        const SizedBox(height: 15), const _FieldLabel('Версия Android (профиль)'),
        DropdownButtonFormField<AndroidRelease>(
          value: _version,
          decoration: const InputDecoration(prefixIcon: Icon(Icons.android_rounded)),
          items: AndroidRelease.profiles.map((release) => DropdownMenuItem(
            value: release,
            child: Text('Android ${release.version} · API ${release.apiLevel}'),
          )).toList(),
          onChanged: (release) {
            if (release != null) setState(() => _version = release);
          },
        ),
        const SizedBox(height: 7),
        const Text('Версия задаёт только параметры профиля; совместимость выбранного образа не проверяется.',
          style: TextStyle(fontSize: 11, color: AppColors.faint)),
        const SizedBox(height: 13), const _FieldLabel('Системный образ'),
        if (widget.repository.images.isEmpty && _selectedImage == null)
          _ImageSelectRow(label: 'Добавить файл Android / LineageOS', onTap: _importImage)
        else DropdownButtonFormField<SystemImage?>(
          value: _selectedImage,
          decoration: const InputDecoration(prefixIcon: Icon(Icons.insert_drive_file_outlined)),
          hint: const Text('Без системного образа'),
          items: [const DropdownMenuItem<SystemImage?>(value: null, child: Text('Без образа')),
            ...widget.repository.images.map((image) => DropdownMenuItem<SystemImage?>(value: image,
              child: Text(image.name, maxLines: 1, overflow: TextOverflow.ellipsis)))],
          onChanged: (image) => setState(() => _selectedImage = image),
        ),
        const SizedBox(height: 8),
        if (widget.repository.images.isNotEmpty || _selectedImage != null)
          TextButton.icon(onPressed: _importImage, icon: const Icon(Icons.add_rounded, size: 17), label: const Text('Добавить другой файл')),
        const Text('Выбранный файл не проверяется и не загружается как ОС.', style: TextStyle(fontSize: 11, color: AppColors.faint)),
      ])),
      const SizedBox(height: 11),
      _FieldGroup(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _FieldLabel('Оперативная память'),
        Wrap(spacing: 8, children: [
          ChoiceChip(label: const Text('Автоматически'), selected: _ramAllocation == RamAllocation.automatic,
            onSelected: (_) => setState(() => _ramAllocation = RamAllocation.automatic)),
          ChoiceChip(label: const Text('Вручную'), selected: _ramAllocation == RamAllocation.manual,
            onSelected: (_) => setState(() => _ramAllocation = RamAllocation.manual)),
        ]),
        const SizedBox(height: 9),
        if (_ramAllocation == RamAllocation.automatic)
          _AutomaticRamAdvice(host: _host, loaded: _hostLoaded)
        else _SliderField(title: 'Объём памяти', value: _ram, min: 2, max: 12, unit: 'GB',
          onChanged: (value) => setState(() => _ram = value)),
        const Divider(height: 24),
        _SliderField(title: 'Виртуальное хранилище', value: _storage, min: 16, max: 128, divisions: 7, unit: 'GB',
          onChanged: (value) => setState(() => _storage = value)),
        const SizedBox(height: 14), const _FieldLabel('Разрешение профиля'),
        DropdownButtonFormField<int>(value: _resolutionIndex, decoration: const InputDecoration(prefixIcon: Icon(Icons.aspect_ratio_rounded)),
          items: List.generate(_resolutions.length, (index) => DropdownMenuItem(value: index, child: Text(_resolutions[index]))),
          onChanged: (index) => setState(() => _resolutionIndex = index ?? 1)),
        const SizedBox(height: 15), const _FieldLabel('Архитектура гостя'),
        Wrap(spacing: 8, children: ['ARM64', 'x86_64'].map((arch) => ChoiceChip(label: Text(arch), selected: _architecture == arch,
          onSelected: (_) => setState(() => _architecture = arch))).toList()),
      ])),
      const SizedBox(height: 12),
      const _InformationCallout(text: 'Авто-режим рассчитывает ориентир по доступной памяти и резерву Android. Это настройка профиля, не фактическое выделение: перед запуском VM бюджет нужно пересчитать и передать настоящему движку.'),
    ],
  );

  String get _ramDescription {
    if (_ramAllocation == RamAllocation.manual) return 'Вручную · $_ram GB';
    final estimate = MemoryAdvisor.recommendedRamGb(_host);
    return estimate == null ? 'Авто · расчёт перед запуском' : 'Авто · сейчас около $estimate GB';
  }

  Widget _review() {
    return ListView(key: const ValueKey('review'), physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      padding: const EdgeInsets.fromLTRB(21, 2, 21, 24), children: [
        const Eyebrow('ШАГ 2 ИЗ 2'), const SizedBox(height: 8),
        const Text('Проверь профиль', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600, letterSpacing: -.7)),
        const SizedBox(height: 6), const SupportingText('Сохраним настройки на устройстве. Их можно будет изменить позже.'),
        const SizedBox(height: 20),
        Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFF22283A), AppColors.surface]),
          borderRadius: BorderRadius.circular(19), border: Border.all(color: const Color(0xFF343B4D))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.phone_android_rounded, color: AppColors.accent, size: 23), const SizedBox(height: 15),
            Text(_name.text.trim(), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            const SizedBox(height: 5), Text('${_familyTitle(_family)} · Android ${_version.version} · API ${_version.apiLevel}',
              style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          ])),
        const SizedBox(height: 17),
        InfoCard(children: [
          InfoLine(label: 'Модель', value: _models[_modelIndex]),
          InfoLine(label: 'Оперативная память', value: _ramDescription),
          InfoLine(label: 'Хранилище', value: '$_storage GB'),
          InfoLine(label: 'Разрешение', value: _resolutions[_resolutionIndex]),
          InfoLine(label: 'Архитектура гостя', value: _architecture),
          InfoLine(label: 'Системный образ', value: _selectedImage?.name ?? 'Не выбран'),
        ]),
        const SizedBox(height: 14),
        const _InformationCallout(text: 'Сохранение профиля не запускает Android. В текущей версии эмуляционный движок отсутствует.'),
      ]);
  }
}

class DeviceDetailScreen extends StatefulWidget {
  const DeviceDetailScreen({super.key, required this.profile, required this.repository, required this.host, required this.hostLoaded});
  final DeviceProfile profile; final DeviceRepository repository; final HostCapabilities host; final bool hostLoaded;
  @override
  State<DeviceDetailScreen> createState() => _DeviceDetailScreenState();
}

class _DeviceDetailScreenState extends State<DeviceDetailScreen> {
  late DeviceProfile _profile = widget.profile;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(leading: IconButton(onPressed: () => Navigator.maybePop(context), icon: const Icon(Icons.arrow_back_rounded)),
      title: const Text('Профиль устройства', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      actions: [PopupMenuButton<String>(onSelected: (value) {
        if (value == 'rename') _rename();
        if (value == 'delete') _delete();
      }, itemBuilder: (_) => const [PopupMenuItem(value: 'rename', child: Text('Переименовать')),
        PopupMenuItem(value: 'delete', child: Text('Удалить профиль'))])]),
    body: SafeArea(top: false, child: ListView(physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      padding: const EdgeInsets.fromLTRB(21, 8, 21, 28), children: [
        Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(
          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
            colors: [Color(0xFF242A3D), AppColors.surface]), borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFF363D4D))),
          child: Row(children: [
            Container(width: 59, height: 75, decoration: BoxDecoration(color: AppColors.surfaceRaised, borderRadius: BorderRadius.circular(17)),
              child: const Icon(Icons.phone_android_rounded, color: Color(0xFFD6DAE8), size: 32)),
            const SizedBox(width: 15), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('НАСТРОЕННЫЙ ПРОФИЛЬ', style: TextStyle(color: AppColors.faint, fontSize: 9, letterSpacing: 1)),
              const SizedBox(height: 7), Text(_profile.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4), Text('${_profile.systemName} · API ${_profile.apiLevel}', style: const TextStyle(color: AppColors.muted, fontSize: 11)),
              const SizedBox(height: 10), const _NotRunningTag(),
            ])),
          ])),
        const SizedBox(height: 13),
        FilledButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RuntimeScreen(
          profile: _profile, host: widget.host, hostLoaded: widget.hostLoaded))),
          icon: const Icon(Icons.play_arrow_rounded), label: const Text('Проверить доступность запуска')),
        const SizedBox(height: 23), const _SectionLabel('КОНФИГУРАЦИЯ'),
        const SizedBox(height: 10),
        InfoCard(children: [
          InfoLine(label: 'Модель', value: _profile.model),
          InfoLine(label: 'Операционная система', value: _profile.systemName),
          InfoLine(label: 'API Level', value: '${_profile.apiLevel}'),
          InfoLine(label: 'Разрешение профиля', value: _profile.resolution),
          InfoLine(label: 'Архитектура гостя', value: _profile.architecture),
          InfoLine(label: 'Оперативная память', value: _profile.ramSummary),
          InfoLine(label: 'Виртуальное хранилище', value: '${_profile.storageGb} GB'),
          InfoLine(label: 'Системный образ', value: _profile.image?.name ?? 'Не выбран'),
          InfoLine(label: 'Статус', value: 'Сохранён · не запущен'),
        ]),
        const SizedBox(height: 19),
        const _InformationCallout(text: 'На сегодня профиль хранит параметры и ссылку на образ. Он не является виртуальным устройством и не содержит снимков работающей ОС.'),
        const SizedBox(height: 18),
        OutlinedButton.icon(onPressed: _rename, icon: const Icon(Icons.edit_outlined, size: 18), label: const Text('Переименовать профиль')),
        const SizedBox(height: 8),
        OutlineAction(label: 'Удалить профиль', icon: Icons.delete_outline_rounded, danger: true, onPressed: _delete),
      ])),
  );

  Future<void> _rename() async {
    final controller = TextEditingController(text: _profile.name);
    final updatedName = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: const Text('Название профиля'),
      content: TextField(controller: controller, autofocus: true, maxLength: 32),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('Сохранить'))],
    ));
    controller.dispose();
    if (updatedName == null || updatedName.isEmpty) return;
    _profile = DeviceProfile(id: _profile.id, name: updatedName, family: _profile.family,
      androidVersion: _profile.androidVersion, apiLevel: _profile.apiLevel, model: _profile.model,
          ramGb: _profile.ramGb, ramAllocation: _profile.ramAllocation,
      storageGb: _profile.storageGb, resolution: _profile.resolution,
      architecture: _profile.architecture, createdAt: _profile.createdAt, image: _profile.image);
    await widget.repository.update(_profile);
    if (mounted) setState(() {});
  }

  Future<void> _delete() async {
    final yes = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Удалить профиль?'), content: Text('«${_profile.name}» будет удалён из AndroBox.'),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Удалить'))],
    ));
    if (yes == true && mounted) { await widget.repository.remove(_profile.id); if (mounted) Navigator.pop(context); }
  }
}

class RuntimeScreen extends StatefulWidget {
  const RuntimeScreen({super.key, required this.profile, required this.host, required this.hostLoaded});
  final DeviceProfile profile; final HostCapabilities host; final bool hostLoaded;

  @override
  State<RuntimeScreen> createState() => _RuntimeScreenState();
}

class _RuntimeScreenState extends State<RuntimeScreen> {
  late HostCapabilities _host = widget.host;
  late bool _hostLoaded = widget.hostLoaded;
  late Future<Map<String, Object?>> _qemuProbe;
  late Future<Map<String, Object?>> _stagingInfo;
  Future<Map<String, Object?>>? _archiveInspection;
  final NativeBridge _bridge = NativeBridge();

  @override
  void initState() {
    super.initState();
    final bridge = _bridge;
    _qemuProbe = bridge.probeQemuRuntime();
    _stagingInfo = bridge.getCuttlefishStagingInfo();
    bridge.getHostCapabilities().then((capabilities) {
      if (!mounted) return;
      setState(() { _host = capabilities; _hostLoaded = true; });
    });
  }

  void _refreshCuttlefishFiles() {
    setState(() {
      _stagingInfo = _bridge.getCuttlefishStagingInfo();
      _archiveInspection = null;
    });
  }

  void _inspectCuttlefishArchives() {
    setState(() { _archiveInspection = _bridge.inspectCuttlefishArchives(); });
  }

  String get _ramEstimate {
    if (widget.profile.ramAllocation == RamAllocation.manual) return widget.profile.ramSummary;
    final recommendation = MemoryAdvisor.recommendedRamGb(_host);
    return recommendation == null
        ? 'Авто · недостаточно данных или свободной памяти'
        : 'Авто · сейчас ориентир $recommendation GB';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(leading: IconButton(onPressed: () => Navigator.maybePop(context), icon: const Icon(Icons.arrow_back_rounded)),
      title: Text(widget.profile.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
    body: SafeArea(top: false, child: ListView(physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      padding: const EdgeInsets.fromLTRB(21, 12, 21, 30), children: [
        Container(height: 340, decoration: BoxDecoration(color: const Color(0xFF131318), borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppColors.border)), child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Container(width: 90, height: 145, decoration: BoxDecoration(color: AppColors.surfaceRaised, borderRadius: BorderRadius.circular(23),
              border: Border.all(color: const Color(0xFF565661), width: 2)),
              child: const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.power_settings_new_rounded, color: AppColors.faint, size: 27), SizedBox(height: 13),
                Text('NO SIGNAL', style: TextStyle(color: AppColors.faint, fontSize: 8, letterSpacing: 1.2)),
              ])),
            const SizedBox(height: 20), const _NotRunningTag(),
            const SizedBox(height: 11), const Text('Гостевой экран недоступен', style: TextStyle(color: AppColors.muted, fontSize: 12)),
          ])),
        const SizedBox(height: 21),
        const Eyebrow('СРЕДА ВЫПОЛНЕНИЯ'), const SizedBox(height: 8),
        const Text('Гостевая система не запущена', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600, letterSpacing: -.5)),
        const SizedBox(height: 8),
        const SupportingText('Экран станет активным только после подтверждённой загрузки Android. Проверка движка отдельно не означает, что гостевая система уже работает.'),
        const SizedBox(height: 13),
        FutureBuilder<Map<String, Object?>>(
          future: _qemuProbe,
          builder: (context, snapshot) => _RuntimeProbeCard(
            loading: snapshot.connectionState != ConnectionState.done,
            available: snapshot.data?['available'] == true,
            version: snapshot.data?['version'] as String? ?? '',
            message: snapshot.data?['message'] as String? ?? '',
          ),
        ),
        const SizedBox(height: 12),
        FutureBuilder<Map<String, Object?>>(
          future: _stagingInfo,
          builder: (context, snapshot) {
            final info = snapshot.data ?? const <String, Object?>{};
            final available = info['available'] == true;
            final directory = info['directory'] as String? ?? '';
            final imagePresent = info['imagePresent'] == true;
            final hostPresent = info['hostPresent'] == true;
            return Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Expanded(child: Text('Файлы Cuttlefish',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  IconButton(
                    tooltip: 'Обновить список файлов',
                    onPressed: _refreshCuttlefishFiles,
                    icon: const Icon(Icons.refresh_rounded, size: 19),
                  ),
                ]),
                if (snapshot.connectionState != ConnectionState.done)
                  const LinearProgressIndicator(minHeight: 2)
                else if (!available)
                  Text(info['message'] as String? ?? 'Папка хранения недоступна.',
                      style: const TextStyle(color: AppColors.muted, fontSize: 11))
                else ...[
                  const Text('Скопируй оба архива в эту папку:',
                      style: TextStyle(color: AppColors.muted, fontSize: 11)),
                  const SizedBox(height: 5),
                  SelectableText(directory,
                      style: const TextStyle(color: AppColors.text, fontSize: 11,
                          fontFamily: 'monospace')),
                  const SizedBox(height: 8),
                  _StagingFileStatus(
                    name: info['imageName'] as String? ?? 'Android image ZIP',
                    present: imagePresent,
                    sizeBytes: (info['imageSizeBytes'] as num?)?.toInt() ?? 0,
                  ),
                  _StagingFileStatus(
                    name: info['hostName'] as String? ?? 'Cuttlefish host package',
                    present: hostPresent,
                    sizeBytes: (info['hostSizeBytes'] as num?)?.toInt() ?? 0,
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: imagePresent && hostPresent ? _inspectCuttlefishArchives : null,
                      icon: const Icon(Icons.manage_search_rounded, size: 17),
                      label: const Text('Проверить состав архивов'),
                    ),
                  ),
                  if (_archiveInspection != null)
                    FutureBuilder<Map<String, Object?>>(
                      future: _archiveInspection,
                      builder: (context, inspection) {
                        if (inspection.connectionState != ConnectionState.done) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(vertical: 6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Читаю состав архива без распаковки; проверка host package может занять несколько минут.',
                                  style: TextStyle(color: AppColors.muted, fontSize: 10),
                                ),
                                const SizedBox(height: 6),
                                const LinearProgressIndicator(minHeight: 2),
                              ],
                            ),
                          );
                        }
                        final report = inspection.data?['report'] as String?
                            ?? 'Результат проверки не получен.';
                        return Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(top: 4),
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: SelectableText(report,
                            style: const TextStyle(
                              color: AppColors.muted,
                              fontSize: 9,
                              height: 1.4,
                              fontFamily: 'monospace',
                            ),
                          ),
                        );
                      },
                    ),
                  const SizedBox(height: 6),
                  const Text('Состав можно проверить без распаковки; диски пока не подготовлены, Android не загружен.',
                      style: TextStyle(color: AppColors.faint, fontSize: 10, height: 1.4)),
                ],
              ]),
            );
          },
        ),
        const SizedBox(height: 12),
        _GuestBootCard(ramGb: widget.profile.ramGb),
        const SizedBox(height: 19),
        Container(padding: const EdgeInsets.all(15), decoration: BoxDecoration(color: AppColors.surface,
          borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.border)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Что пока недоступно', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(_hostLoaded && _host.virtualizationFramework
              ? 'В прошивке обнаружен признак AVF (${_host.device}), но это не даёт приложению API для загрузки произвольной гостевой ОС. AndroBox проверяет собственный QEMU runtime отдельно.'
              : 'Наличие QEMU ещё не означает, что выбранный файл загрузочный. Нужны совместимые образы ядра и диска, настройки виртуальной платы и подтверждённая загрузка гостя.',
              style: const TextStyle(color: AppColors.muted, fontSize: 12, height: 1.5)),
          ])),
        const SizedBox(height: 13),
        InfoCard(children: [
          InfoLine(label: 'Профиль', value: widget.profile.name),
          InfoLine(label: 'Система', value: widget.profile.systemName),
          InfoLine(label: 'Состояние', value: 'Не запущена'),
          InfoLine(label: 'Память гостя', value: _ramEstimate),
          if (_host.totalMemoryMb > 0)
            InfoLine(label: 'Сейчас свободно на телефоне', value: _formatMemory(_host.availableMemoryMb)),
          InfoLine(label: 'Файл образа', value: widget.profile.image?.name ?? 'Не выбран'),
        ]),
        const SizedBox(height: 16),
        const _InformationCallout(text: 'Запуск Android экспериментальный: диски собираются из Cuttlefish-архивов, журнал гостя виден выше. Экран гостя, ввод, установка APK и снимки ещё не подключены. Не сворачивайте приложение во время загрузки.'),
      ])),
  );
}

class _GuestBootCard extends StatefulWidget {
  const _GuestBootCard({required this.ramGb});
  final int ramGb;

  @override
  State<_GuestBootCard> createState() => _GuestBootCardState();
}

class _GuestBootCardState extends State<_GuestBootCard> {
  final NativeBridge _bridge = NativeBridge();
  Timer? _timer;
  Map<String, Object?> _status = const {};
  String? _error;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final status = await _bridge.getGuestStatus();
    if (mounted) setState(() => _status = status);
  }

  Future<void> _start() async {
    setState(() { _starting = true; _error = null; });
    final error = await _bridge.startGuest(widget.ramGb);
    if (!mounted) return;
    setState(() { _starting = false; _error = error; });
    await _refresh();
  }

  Future<void> _stop() async {
    await _bridge.stopGuest();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final state = _status['state'] as String? ?? 'stopped';
    final running = state == 'preparing' || state == 'booting' || state == 'booted';
    final log = _status['log'] as String? ?? '';
    final title = switch (state) {
      'preparing' => 'Подготовка дисков',
      'booting' => 'Android загружается',
      'booted' => 'Android загружен',
      'failed' => 'Запуск не удался',
      _ => 'Запуск Android (эксперимент)',
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppColors.surface,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: AppColors.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text(_error ?? _status['message'] as String? ?? 'Гостевая система не запущена.',
            style: const TextStyle(color: AppColors.muted, fontSize: 11)),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _starting ? null : (running ? _stop : _start),
          icon: Icon(running ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 18),
          label: Text(_starting ? 'Проверяю QEMU…' : (running ? 'Стоп' : 'Запустить')),
        ),
        if (log.isNotEmpty) ...[
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: log));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Журнал скопирован')));
              }
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('Копировать журнал'),
          ),
          // Scrolled to "important" when present, otherwise to the newest output.
          Container(
            height: 240,
            width: double.infinity,
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(color: AppColors.background,
                borderRadius: BorderRadius.circular(9)),
            child: SingleChildScrollView(
              reverse: !log.startsWith('── важное'),
              child: SelectableText(log, style: const TextStyle(color: AppColors.muted,
                  fontSize: 9, height: 1.4, fontFamily: 'monospace')),
            ),
          ),
        ],
      ]),
    );
  }
}

class _StagingFileStatus extends StatelessWidget {
  const _StagingFileStatus({
    required this.name,
    required this.present,
    required this.sizeBytes,
  });

  final String name;
  final bool present;
  final int sizeBytes;

  @override
  Widget build(BuildContext context) {
    final size = present && sizeBytes > 0
        ? '${(sizeBytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GiB'
        : (present ? 'пустой файл' : 'не найден');
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Row(children: [
        Icon(present ? Icons.check_circle_outline_rounded : Icons.radio_button_unchecked_rounded,
            size: 15, color: present ? AppColors.green : AppColors.faint),
        const SizedBox(width: 7),
        Expanded(child: Text(name, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: AppColors.text, fontSize: 10))),
        const SizedBox(width: 7),
        Text(size, style: const TextStyle(color: AppColors.muted, fontSize: 10)),
      ]),
    );
  }
}

class _RuntimeProbeCard extends StatelessWidget {
  const _RuntimeProbeCard({
    required this.loading,
    required this.available,
    required this.version,
    required this.message,
  });

  final bool loading;
  final bool available;
  final String version;
  final String message;

  @override
  Widget build(BuildContext context) {
    final color = loading ? AppColors.muted : available ? AppColors.green : AppColors.amber;
    final title = loading
        ? 'Проверяем QEMU runtime…'
        : available
            ? 'QEMU готов · гость не запущен'
            : 'QEMU недоступен';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (loading)
          const SizedBox(width: 18, height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.accent))
        else
          Icon(available ? Icons.check_circle_outline_rounded : Icons.error_outline_rounded,
              size: 19, color: color),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
          if (version.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(version, style: const TextStyle(color: AppColors.text, fontSize: 11)),
          ],
          if (message.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(message, style: const TextStyle(color: AppColors.muted, fontSize: 11, height: 1.4)),
          ],
        ])),
      ]),
    );
  }
}

class _StepIndicator extends StatelessWidget {
  const _StepIndicator({required this.step}); final int step;
  @override
  Widget build(BuildContext context) => Row(children: [
    Expanded(child: Container(height: 3, decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(3)))),
    const SizedBox(width: 6),
    Expanded(child: Container(height: 3, decoration: BoxDecoration(color: step == 1 ? AppColors.accent : AppColors.border, borderRadius: BorderRadius.circular(3)))),
    const SizedBox(width: 11), Text('${step + 1} / 2', style: const TextStyle(color: AppColors.muted, fontSize: 11)),
  ]);
}

class _FieldGroup extends StatelessWidget {
  const _FieldGroup({required this.child}); final Widget child;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(17)), child: child);
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.label); final String label;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(bottom: 8),
    child: Text(label, style: const TextStyle(color: AppColors.muted, fontSize: 12, fontWeight: FontWeight.w500)));
}

class _FamilyChoice extends StatelessWidget {
  const _FamilyChoice({required this.value, required this.onChanged});
  final SystemFamily value; final ValueChanged<SystemFamily> onChanged;
  @override
  Widget build(BuildContext context) => Column(children: [
    _FamilyOption(value: SystemFamily.android, group: value, title: 'Android', description: 'Профиль стандартной системы', icon: Icons.android_rounded, onChanged: onChanged),
    const SizedBox(height: 7),
    _FamilyOption(value: SystemFamily.lineageOs, group: value, title: 'LineageOS', description: 'Собственная сборка / ROM', icon: Icons.all_inclusive_rounded, onChanged: onChanged),
    const SizedBox(height: 7),
    _FamilyOption(value: SystemFamily.custom, group: value, title: 'Другая сборка', description: 'Укажи совместимый образ отдельно', icon: Icons.tune_rounded, onChanged: onChanged),
  ]);
}

class _FamilyOption extends StatelessWidget {
  const _FamilyOption({required this.value, required this.group, required this.title, required this.description, required this.icon, required this.onChanged});
  final SystemFamily value; final SystemFamily group; final String title; final String description; final IconData icon; final ValueChanged<SystemFamily> onChanged;
  @override
  Widget build(BuildContext context) {
    final selected = value == group;
    return InkWell(onTap: () => onChanged(value), borderRadius: BorderRadius.circular(13),
      child: AnimatedContainer(duration: const Duration(milliseconds: 150), padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(color: selected ? AppColors.accentSurface : AppColors.surfaceRaised,
          border: Border.all(color: selected ? AppColors.accent.withOpacity(.55) : AppColors.border), borderRadius: BorderRadius.circular(13)),
        child: Row(children: [Icon(icon, size: 18, color: selected ? AppColors.accent : AppColors.muted), const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 3), Text(description, style: const TextStyle(color: AppColors.muted, fontSize: 10)),
          ])), Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
            size: 18, color: selected ? AppColors.accent : AppColors.faint)])),
    );
  }
}

class _ImageSelectRow extends StatelessWidget {
  const _ImageSelectRow({required this.label, required this.onTap}); final String label; final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => OutlinedButton.icon(onPressed: onTap, icon: const Icon(Icons.add_to_photos_outlined, size: 18),
    label: Text(label), style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft, minimumSize: const Size.fromHeight(48),
      foregroundColor: AppColors.text, side: const BorderSide(color: AppColors.border), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13))));
}

class _SliderField extends StatelessWidget {
  const _SliderField({required this.title, required this.value, required this.min, required this.max, required this.unit, required this.onChanged, this.divisions});
  final String title; final int value; final int min; final int max; final String unit; final ValueChanged<int> onChanged; final int? divisions;
  @override
  Widget build(BuildContext context) => Column(children: [
    Row(children: [Expanded(child: _FieldLabel(title)), Text('$value $unit', style: const TextStyle(color: AppColors.text, fontWeight: FontWeight.w600, fontSize: 12))]),
    Slider(value: value.toDouble(), min: min.toDouble(), max: max.toDouble(), divisions: divisions ?? max - min,
      onChanged: (value) => onChanged(value.round())),
    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('$min $unit', style: const TextStyle(color: AppColors.faint, fontSize: 10)),
      Text('$max $unit', style: const TextStyle(color: AppColors.faint, fontSize: 10))]),
  ]);
}

class _InformationCallout extends StatelessWidget {
  const _InformationCallout({required this.text}); final String text;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(color: AppColors.accentSurface.withOpacity(.55), borderRadius: BorderRadius.circular(14)),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Icon(Icons.info_outline_rounded, color: AppColors.accent, size: 16), const SizedBox(width: 9),
      Expanded(child: Text(text, style: const TextStyle(color: Color(0xFFC4CEE9), fontSize: 11, height: 1.5))),
    ]));
}

class _NotRunningTag extends StatelessWidget {
  const _NotRunningTag();
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(color: AppColors.amber.withOpacity(.10), borderRadius: BorderRadius.circular(9)),
    child: const Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.circle, size: 6, color: AppColors.amber), SizedBox(width: 6),
      Text('Не запущено', style: TextStyle(color: AppColors.amber, fontSize: 10)),
    ]));
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.value); final String value;
  @override
  Widget build(BuildContext context) => Text(value, style: const TextStyle(color: AppColors.faint, fontSize: 10, letterSpacing: 1.1, fontWeight: FontWeight.w600));
}

String _familyTitle(SystemFamily family) => switch (family) {
  SystemFamily.android => 'Android',
  SystemFamily.lineageOs => 'LineageOS',
  SystemFamily.custom => 'Своя сборка',
};

class _AutomaticRamAdvice extends StatelessWidget {
  const _AutomaticRamAdvice({required this.host, required this.loaded});
  final HostCapabilities host;
  final bool loaded;

  @override
  Widget build(BuildContext context) {
    final recommendation = MemoryAdvisor.recommendedRamGb(host);
    final hasData = host.totalMemoryMb > 0;
    final title = !hasData
        ? loaded ? 'Не удалось определить свободную память' : 'Получаем данные устройства…'
        : recommendation == null
            ? 'Сейчас мало свободной памяти'
            : 'Сейчас ориентир — $recommendation GB';
    final detail = !hasData
        ? 'Если данные недоступны, режим останется автоматическим и должен быть рассчитан повторно непосредственно перед запуском VM.'
        : recommendation == null
            ? 'Свободно около ${_formatMemory(host.availableMemoryMb)}. Сохраним автоматический режим, но безопасный объём пока не предложен.'
            : 'Свободно около ${_formatMemory(host.availableMemoryMb)} из ${_formatMemory(host.totalMemoryMb)}. Оценка оставляет запас Android и ограничивает гостя долей RAM хоста.';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.accentSurface.withOpacity(.6),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.auto_awesome_rounded, color: AppColors.accent, size: 17),
        const SizedBox(width: 9),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontSize: 12, color: AppColors.text, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(detail, style: const TextStyle(fontSize: 10, height: 1.45, color: Color(0xFFC4CEE9))),
        ])),
      ]),
    );
  }
}

String _formatMemory(int megabytes) {
  if (megabytes <= 0) return '—';
  if (megabytes < 1024) return '$megabytes MB';
  return '${(megabytes / 1024).toStringAsFixed(1)} GB';
}
