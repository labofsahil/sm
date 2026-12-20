import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../services/storage_service.dart';
import '../theme/app_theme.dart';

/// A light, tokenised folder browser used wherever the app needs a directory.
class FolderPickerModal extends StatefulWidget {
  final String? initialPath;

  const FolderPickerModal({super.key, this.initialPath});

  static Future<String?> show(BuildContext context, {String? initialPath}) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0x00000000),
      builder: (context) => FolderPickerModal(initialPath: initialPath),
    );
  }

  @override
  State<FolderPickerModal> createState() => _FolderPickerModalState();
}

class _FolderPickerModalState extends State<FolderPickerModal>
    with WidgetsBindingObserver {
  Directory _currentDir = Directory(Platform.pathSeparator);
  int _loadGeneration = 0;
  List<FileSystemEntity> _entries = [];
  bool _isLoading = true;
  String? _errorMessage;
  bool _hasPermission = true;

  final Map<String, Future<FileStat>> _statFutures = {};
  final List<Map<String, String>> _shortcuts = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initDirectory().catchError((Object error) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Cannot initialize folder picker: $error';
        _isLoading = false;
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermission();
    }
  }

  Future<void> _refreshPermission() async {
    final granted = await StorageService.checkStoragePermission();
    if (!mounted) return;
    setState(() => _hasPermission = granted);
    if (granted && !_isLoading) await _loadCurrentDirectory();
  }

  Future<void> _initDirectory() async {
    setState(() => _isLoading = true);

    _hasPermission = await StorageService.checkStoragePermission();

    // Prepare quick shortcuts
    _shortcuts.clear();
    if (Platform.isAndroid) {
      _shortcuts.addAll([
        {'label': 'Downloads', 'path': '/storage/emulated/0/Download'},
        {'label': 'Documents', 'path': '/storage/emulated/0/Documents'},
        {'label': 'DCIM / Photos', 'path': '/storage/emulated/0/DCIM'},
        {'label': 'Pictures', 'path': '/storage/emulated/0/Pictures'},
        {'label': 'Music', 'path': '/storage/emulated/0/Music'},
        {'label': 'Internal Storage', 'path': '/storage/emulated/0'},
      ]);
    } else {
      try {
        final docs = await getApplicationDocumentsDirectory();
        _shortcuts.add({'label': 'Documents', 'path': docs.path});
        final downloads = await getDownloadsDirectory();
        if (downloads != null) {
          _shortcuts.add({'label': 'Downloads', 'path': downloads.path});
        }
      } catch (_) {}
    }

    String startPath = widget.initialPath ?? '';
    if (startPath.isNotEmpty &&
        !await Directory(startPath).exists() &&
        await File(startPath).exists()) {
      startPath = File(startPath).parent.path;
    }
    if (startPath.isEmpty || !await Directory(startPath).exists()) {
      if (Platform.isAndroid &&
          await Directory('/storage/emulated/0/Download').exists()) {
        startPath = '/storage/emulated/0/Download';
      } else if (Platform.isAndroid &&
          await Directory('/storage/emulated/0').exists()) {
        startPath = '/storage/emulated/0';
      } else {
        final appDoc = await getApplicationDocumentsDirectory();
        startPath = appDoc.path;
      }
    }

    if (!mounted) return;
    _currentDir = Directory(startPath);
    await _loadCurrentDirectory();
  }

  Future<void> _loadCurrentDirectory() async {
    if (!mounted) return;
    final generation = ++_loadGeneration;
    final directory = _currentDir;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _statFutures.clear();
    });

    try {
      if (!await directory.exists()) {
        if (!mounted || generation != _loadGeneration) return;
        setState(() {
          _errorMessage = 'Directory does not exist: ${_currentDir.path}';
          _entries = [];
          _isLoading = false;
        });
        return;
      }

      final List<FileSystemEntity> dirs = [];
      final List<FileSystemEntity> files = [];

      final stream = directory.list(followLinks: false);
      await for (final entity in stream) {
        if (!mounted || generation != _loadGeneration) return;
        final name = entity.path.split(Platform.pathSeparator).last;
        if (name.startsWith('.')) continue; // ignore hidden
        if (entity is Directory) {
          dirs.add(entity);
        } else if (entity is File) {
          files.add(entity);
        }
      }

      dirs.sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
      files.sort(
        (a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()),
      );

      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _entries = [...dirs, ...files];
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _errorMessage = 'Cannot access directory: $e';
        _entries = [];
        _isLoading = false;
      });
    }
  }

  void _navigateTo(Directory dir) {
    setState(() {
      _currentDir = dir;
    });
    _loadCurrentDirectory();
  }

  void _navigateUp() {
    final parent = _currentDir.parent;
    if (parent.path != _currentDir.path) {
      _navigateTo(parent);
    }
  }

  Future<void> _requestPermission() async {
    await StorageService.requestStoragePermission();
    await _refreshPermission();
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  bool get _canConfirm =>
      !_isLoading &&
      _errorMessage == null &&
      _currentDir.parent.path != _currentDir.path;

  @override
  Widget build(BuildContext context) {
    final folderName =
        _currentDir.path.split(Platform.pathSeparator).last.isEmpty
        ? 'Root'
        : _currentDir.path.split(Platform.pathSeparator).last;

    return Container(
      height: MediaQuery.of(context).size.height * 0.86,
      decoration: const BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 10, bottom: 6),
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.borderStrong,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.xl,
              AppSpace.sm,
              AppSpace.sm,
              AppSpace.sm,
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.accentSoft,
                    borderRadius: BorderRadius.circular(AppRadius.control),
                  ),
                  child: const Icon(
                    Icons.folder_open_rounded,
                    color: AppColors.accent,
                    size: 21,
                  ),
                ),
                const SizedBox(width: AppSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Choose a folder',
                        style: AppText.title.copyWith(fontSize: 18),
                      ),
                      Text(
                        'Pick any directory on this phone',
                        style: AppText.small.copyWith(fontSize: 12),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  tooltip: 'Close folder picker',
                  icon: const Icon(
                    Icons.close_rounded,
                    color: AppColors.muted,
                    size: 20,
                  ),
                ),
              ],
            ),
          ),
          if (!_hasPermission && Platform.isAndroid)
            Container(
              margin: const EdgeInsets.symmetric(
                horizontal: AppSpace.xl,
                vertical: AppSpace.xs,
              ),
              padding: const EdgeInsets.fromLTRB(
                AppSpace.md,
                AppSpace.sm,
                AppSpace.sm,
                AppSpace.sm,
              ),
              decoration: BoxDecoration(
                color: AppColors.warningSoft,
                borderRadius: BorderRadius.circular(AppRadius.control),
                border: Border.all(
                  color: AppColors.warning.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    color: AppColors.warning,
                    size: 18,
                  ),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(
                    child: Text(
                      'All Files Access is needed to browse every folder.',
                      style: AppText.small.copyWith(color: AppColors.warning),
                    ),
                  ),
                  TextButton(
                    onPressed: _requestPermission,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.warning,
                      minimumSize: const Size(44, 44),
                    ),
                    child: const Text('Grant'),
                  ),
                ],
              ),
            ),
          SizedBox(
            height: 46,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
              itemCount: _shortcuts.length,
              separatorBuilder: (_, _) => const SizedBox(width: AppSpace.sm),
              itemBuilder: (context, index) {
                final shortcut = _shortcuts[index];
                final isSelected = _currentDir.path == shortcut['path'];
                return _ShortcutChip(
                  label: shortcut['label']!,
                  selected: isSelected,
                  onPress: () => _navigateTo(Directory(shortcut['path']!)),
                );
              },
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.control),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                IconButton(
                  onPressed: _currentDir.parent.path != _currentDir.path
                      ? _navigateUp
                      : null,
                  tooltip: 'Go to parent folder',
                  icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                  color: AppColors.accent,
                  disabledColor: AppColors.faint,
                ),
                const SizedBox(width: AppSpace.xs),
                Expanded(
                  child: Text(
                    _currentDir.path,
                    style: AppText.numeric.copyWith(
                      fontSize: 12,
                      color: AppColors.muted,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: AppColors.accent,
                      ),
                    ),
                  )
                : _errorMessage != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpace.xxl),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.folder_off_rounded,
                            color: AppColors.danger,
                            size: 34,
                          ),
                          const SizedBox(height: AppSpace.md),
                          Text(
                            _errorMessage!,
                            textAlign: TextAlign.center,
                            style: AppText.small,
                          ),
                          const SizedBox(height: AppSpace.lg),
                          ElevatedButton.icon(
                            onPressed: _requestPermission,
                            icon: const Icon(Icons.security_rounded, size: 16),
                            label: const Text('Check permissions'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.accent,
                              foregroundColor: const Color(0xFFFFFFFF),
                              minimumSize: const Size(44, 46),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : _entries.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.folder_open_rounded,
                          color: AppColors.faint,
                          size: 40,
                        ),
                        const SizedBox(height: AppSpace.md),
                        Text('This folder is empty', style: AppText.small),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.xl,
                      AppSpace.sm,
                      AppSpace.xl,
                      AppSpace.sm,
                    ),
                    itemCount: _entries.length,
                    itemBuilder: (context, index) {
                      final entity = _entries[index];
                      final isDir = entity is Directory;
                      final name = entity.path
                          .split(Platform.pathSeparator)
                          .last;
                      return _EntryRow(
                        name: name,
                        isDir: isDir,
                        onPress: isDir ? () => _navigateTo(entity) : null,
                        trailing: isDir
                            ? const Icon(
                                Icons.chevron_right_rounded,
                                color: AppColors.faint,
                                size: 18,
                              )
                            : FutureBuilder<FileStat>(
                                future: _statFutures.putIfAbsent(
                                  entity.path,
                                  entity.stat,
                                ),
                                builder: (context, snapshot) {
                                  if (!snapshot.hasData) {
                                    return const SizedBox.shrink();
                                  }
                                  return Text(
                                    _formatFileSize(snapshot.data!.size),
                                    style: AppText.numeric.copyWith(
                                      fontSize: 11,
                                      color: AppColors.muted,
                                    ),
                                  );
                                },
                              ),
                      );
                    },
                  ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.xl,
              AppSpace.lg,
              AppSpace.xl,
              AppSpace.xl,
            ),
            decoration: const BoxDecoration(
              color: AppColors.bg,
              border: Border(top: BorderSide(color: AppColors.border)),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('CHOOSING', style: AppText.eyebrow),
                        const SizedBox(height: 2),
                        Text(
                          folderName,
                          style: AppText.bodyStrong,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpace.lg),
                  ElevatedButton.icon(
                    onPressed: _canConfirm
                        ? () => Navigator.pop(context, _currentDir.path)
                        : null,
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: const Text('Use folder'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: const Color(0xFFFFFFFF),
                      disabledBackgroundColor: AppColors.surfaceAlt,
                      disabledForegroundColor: AppColors.faint,
                      minimumSize: const Size(44, 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.xl,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.control),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShortcutChip extends StatelessWidget {
  const _ShortcutChip({
    required this.label,
    required this.selected,
    required this.onPress,
  });

  final String label;
  final bool selected;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '$label shortcut',
      excludeSemantics: true,
      onTap: onPress,
      child: Material(
        color: selected ? AppColors.accent : AppColors.bg,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: InkWell(
          onTap: onPress,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(
                color: selected ? AppColors.accent : AppColors.border,
              ),
            ),
            child: Text(
              label,
              style: AppText.label.copyWith(
                color: selected ? const Color(0xFFFFFFFF) : AppColors.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.name,
    required this.isDir,
    required this.onPress,
    this.trailing,
  });

  final String name;
  final bool isDir;
  final VoidCallback? onPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0x00000000),
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: InkWell(
        onTap: onPress,
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.sm,
            vertical: AppSpace.sm,
          ),
          child: Row(
            children: [
              Icon(
                isDir ? Icons.folder_rounded : Icons.insert_drive_file_outlined,
                color: isDir ? AppColors.accent : AppColors.faint,
                size: 20,
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Text(
                  name,
                  style: isDir
                      ? AppText.bodyStrong.copyWith(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        )
                      : AppText.body.copyWith(
                          fontSize: 14,
                          color: AppColors.muted,
                        ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: AppSpace.sm),
                trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
