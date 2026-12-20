import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../../widgets/common/surfaces.dart';

enum LogLevelFilter { all, error, warn, info, debug }

/// The diagnostics screen: plain words, a filter, a search and the raw lines
/// in a tidy console.
class LogsTab extends StatefulWidget {
  const LogsTab({
    super.key,
    required this.logs,
    required this.scrollController,
    required this.onCopyLogs,
    required this.onClearLogs,
  });

  final List<String> logs;
  final ScrollController scrollController;
  final VoidCallback onCopyLogs;
  final VoidCallback onClearLogs;

  @override
  State<LogsTab> createState() => _LogsTabState();
}

class _LogsTabState extends State<LogsTab> {
  final TextEditingController _search = TextEditingController();
  LogLevelFilter _selectedLevel = LogLevelFilter.all;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static final RegExp _bracketedLevel = RegExp(
    r'\[(ERROR|WARN(?:ING)?|INFO|DEBUG|TRACE)\]',
    caseSensitive: false,
  );
  static final RegExp _wordLevel = RegExp(
    r'(?:^|\s)(ERROR|WARN(?:ING)?|INFO|DEBUG|TRACE)(?=\s|:|$)',
    caseSensitive: false,
  );

  LogLevelFilter? _levelOf(String line) {
    final match =
        _bracketedLevel.firstMatch(line) ?? _wordLevel.firstMatch(line);
    if (match == null) return null;
    final token = match.group(1)!.toUpperCase();
    return switch (token) {
      'ERROR' => LogLevelFilter.error,
      'WARN' || 'WARNING' => LogLevelFilter.warn,
      'INFO' => LogLevelFilter.info,
      'DEBUG' || 'TRACE' => LogLevelFilter.debug,
      _ => null,
    };
  }

  bool _matchesLevel(String line) {
    if (_selectedLevel == LogLevelFilter.all) return true;
    return _levelOf(line) == _selectedLevel;
  }

  List<String> get _visible {
    final query = _search.text.trim().toLowerCase();
    return widget.logs
        .where(_matchesLevel)
        .where((line) => query.isEmpty || line.toLowerCase().contains(query))
        .toList(growable: false);
  }

  Color _lineColor(String line) {
    return switch (_levelOf(line)) {
      LogLevelFilter.error => AppColors.danger,
      LogLevelFilter.warn => AppColors.warning,
      LogLevelFilter.debug => AppColors.muted,
      LogLevelFilter.info || LogLevelFilter.all || null => AppColors.text,
    };
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final total = widget.logs.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.xl,
            AppSpace.xxl,
            AppSpace.sm,
            AppSpace.md,
          ),
          child: SectionHeader(
            title: 'Logs',
            caption: '${visible.length} of $total lines',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                QuietIconAction(
                  icon: FLucideIcons.copy,
                  label: 'Copy logs',
                  onPress: widget.onCopyLogs,
                  enabled: total > 0,
                ),
                QuietIconAction(
                  icon: FLucideIcons.trash2,
                  label: 'Clear logs',
                  onPress: widget.onClearLogs,
                  enabled: total > 0,
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: _search,
            builder: (context, value, _) => FTextField(
              control: FTextFieldControl.managed(
                controller: _search,
                onChange: (_) => setState(() {}),
              ),
              size: FTextFieldSizeVariant.sm,
              hint: 'Search the log',
              clearable: (_) => false,
              prefixBuilder: (context, style, variants) => const Padding(
                padding: EdgeInsets.only(left: 12),
                child: Icon(
                  FLucideIcons.search,
                  size: 16,
                  color: AppColors.muted,
                ),
              ),
              suffixBuilder: (context, style, variants) => value.text.isEmpty
                  ? const SizedBox.shrink()
                  : Tooltip(
                      message: 'Clear search',
                      child: InkWell(
                        onTap: () {
                          _search.clear();
                          setState(() {});
                        },
                        borderRadius: BorderRadius.circular(AppRadius.control),
                        child: const SizedBox(
                          width: 40,
                          height: 40,
                          child: Icon(
                            FLucideIcons.x,
                            size: 16,
                            color: AppColors.muted,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ),
        const SizedBox(height: AppSpace.md),
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
            itemCount: LogLevelFilter.values.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpace.sm),
            itemBuilder: (context, index) {
              final filter = LogLevelFilter.values[index];
              return _FilterChip(
                label: filter == LogLevelFilter.all
                    ? 'ALL'
                    : filter.name.toUpperCase(),
                selected: _selectedLevel == filter,
                onPress: () => setState(() => _selectedLevel = filter),
              );
            },
          ),
        ),
        const SizedBox(height: AppSpace.md),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.xl,
              0,
              AppSpace.xl,
              AppSpace.xl,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.card),
                border: Border.all(color: AppColors.border),
              ),
              child: visible.isEmpty
                  ? SingleChildScrollView(
                      child: EmptyState(
                        icon: FLucideIcons.terminal,
                        title: total == 0 ? 'No logs yet' : 'Nothing matches',
                        body: total == 0
                            ? 'Run a transfer and the events land here, newest '
                                  'last.'
                            : 'No line matches this filter and search. Clear the '
                                  'search or pick ALL.',
                        action: total == 0
                            ? null
                            : FButton(
                                onPress: () => setState(() {
                                  _selectedLevel = LogLevelFilter.all;
                                  _search.clear();
                                }),
                                variant: FButtonVariant.outline,
                                size: FButtonSizeVariant.sm,
                                child: const Text('Show all'),
                              ),
                      ),
                    )
                  : Scrollbar(
                      controller: widget.scrollController,
                      child: ListView.separated(
                        controller: widget.scrollController,
                        padding: const EdgeInsets.all(AppSpace.md),
                        itemCount: visible.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, index) {
                          final line = visible[index];
                          return SelectableText(
                            line,
                            style: AppText.logLine.copyWith(
                              color: _lineColor(line),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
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
      label: '$label filter',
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
                letterSpacing: 0.6,
                color: selected ? const Color(0xFFFFFFFF) : AppColors.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
