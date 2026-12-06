import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../theme/app_theme.dart';

/// One tab in the dashboard shell.
class DashboardTab {
  const DashboardTab({
    required this.label,
    required this.icon,
    required this.semanticLabel,
  });

  /// Short label: four tabs have to fit a 320 px phone without wrapping.
  final String label;
  final IconData icon;

  /// Spoken by screen readers, where the full name fits.
  final String semanticLabel;
}

const List<DashboardTab> dashboardTabs = [
  DashboardTab(
    label: 'Share',
    icon: Icons.upload_rounded,
    semanticLabel: 'Share files',
  ),
  DashboardTab(
    label: 'Receive',
    icon: Icons.download_rounded,
    semanticLabel: 'Receive files',
  ),
  DashboardTab(
    label: 'Logs',
    icon: Icons.terminal_rounded,
    semanticLabel: 'Debug logs',
  ),
];

/// Top tab strip of the dashboard.
class DashboardTabBar extends StatelessWidget {
  const DashboardTabBar({super.key, required this.controller});

  final TabController controller;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(24, 4, 24, 16),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(color: AppTheme.border),
      ),
      child: TabBar(
        controller: controller,
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(
          gradient: AppTheme.primaryGradient,
          borderRadius: BorderRadius.circular(12),
        ),
        labelColor: Colors.white,
        unselectedLabelColor: AppTheme.textMuted,
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
        labelStyle: GoogleFonts.inter(
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelStyle: GoogleFonts.inter(
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        splashBorderRadius: BorderRadius.circular(12),
        tabs: [
          for (final tab in dashboardTabs)
            Tab(
              height: 44,
              child: Semantics(
                label: tab.semanticLabel,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(tab.icon, size: 18),
                    const SizedBox(height: 3),
                    Text(
                      tab.label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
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
