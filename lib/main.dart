import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sendme/src/rust/frb_generated.dart';
import 'package:sendme/src/theme/app_fonts.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/theme/forui_theme.dart';
import 'package:sendme/src/views/dashboard_page.dart';
import 'package:sendme/src/widgets/common/brand_mark.dart';

/// Held for the lifetime of the app so the web semantics tree stays alive.
final List<SemanticsHandle> _webSemantics = [];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // On the web build the UI paints to a canvas and screen readers only see it
  // once semantics are switched on explicitly.
  if (kIsWeb) {
    _webSemantics.add(SemanticsBinding.instance.ensureSemantics());
  }

  // Typefaces ship inside the app: no network is required to render the UI.
  // A missing face must never stop the app from starting.
  GoogleFonts.config.allowRuntimeFetching = false;
  try {
    await AppFonts.preload();
  } catch (error) {
    debugPrint('Typeface preload fell back to the system face: $error');
  }

  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Color(0x00000000),
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
      systemNavigationBarColor: AppColors.bg,
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    ),
  );

  ErrorWidget.builder = (details) => const _FatalErrorScreen(
    message: 'Something went wrong while drawing this screen.',
  );

  runApp(const SendmeBootstrap());
}

/// Loads the native bridge before the dashboard is built and keeps a failure
/// on screen (with a retry) instead of showing a blank or half-initialised app.
class SendmeBootstrap extends StatefulWidget {
  const SendmeBootstrap({super.key});

  @override
  State<SendmeBootstrap> createState() => _SendmeBootstrapState();
}

class _SendmeBootstrapState extends State<SendmeBootstrap> {
  late Future<void> _bridge;

  @override
  void initState() {
    super.initState();
    _bridge = RustLib.init();
  }

  void _retry() {
    setState(() => _bridge = RustLib.init());
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sendme',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      themeMode: ThemeMode.light,
      builder: (context, child) => AppShell(child: child ?? const SizedBox()),
      home: FutureBuilder<void>(
        future: _bridge,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const _BootstrapScreen();
          }
          if (snapshot.hasError) {
            return _FatalErrorScreen(
              message:
                  'The transfer engine could not start on this device.\n'
                  '${snapshot.error}',
              onRetry: _retry,
            );
          }
          return const DashboardPage();
        },
      ),
    );
  }
}

/// A testable app shell with the bridge already running.
class SendmeApp extends StatelessWidget {
  const SendmeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sendme',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      themeMode: ThemeMode.light,
      builder: (context, child) => AppShell(child: child ?? const SizedBox()),
      home: const DashboardPage(),
    );
  }
}

class _BootstrapScreen extends StatelessWidget {
  const _BootstrapScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BrandMark(size: 56),
            const SizedBox(height: AppSpace.xl),
            Text('Sendme', style: AppText.title),
            const SizedBox(height: AppSpace.xs),
            Text('Starting the transfer engine', style: AppText.small),
            const SizedBox(height: AppSpace.xl),
            const SizedBox(
              width: 22,
              height: 22,
              child: FCircularProgress(),
            ),
          ],
        ),
      ),
    );
  }
}

class _FatalErrorScreen extends StatelessWidget {
  const _FatalErrorScreen({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.xxl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: AppColors.dangerSoft,
                    borderRadius: BorderRadius.circular(AppRadius.card),
                  ),
                  child: const Icon(
                    FLucideIcons.circleAlert,
                    color: AppColors.danger,
                    size: 26,
                  ),
                ),
                const SizedBox(height: AppSpace.lg),
                Text(
                  'Sendme could not start',
                  textAlign: TextAlign.center,
                  style: AppText.title,
                ),
                const SizedBox(height: AppSpace.sm),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: AppText.small,
                ),
                if (onRetry != null) ...[
                  const SizedBox(height: AppSpace.xxl),
                  FButton(
                    onPress: onRetry,
                    child: const Text('Try again'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
