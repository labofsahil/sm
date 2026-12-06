import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sendme/src/rust/frb_generated.dart';
import 'package:sendme/src/theme/app_fonts.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/views/dashboard_page.dart';
import 'package:sendme/src/widgets/common/brand_mark.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Typefaces ship inside the app: no network is required to render the UI.
  GoogleFonts.config.allowRuntimeFetching = false;
  await AppFonts.preload();

  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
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
      theme: AppTheme.darkTheme,
      themeMode: ThemeMode.dark,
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

class SendmeApp extends StatelessWidget {
  const SendmeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sendme',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      themeMode: ThemeMode.dark,
      home: const DashboardPage(),
    );
  }
}

class _BootstrapScreen extends StatelessWidget {
  const _BootstrapScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BrandMark(size: 56),
            SizedBox(height: 20),
            Text(
              'Starting the transfer engine',
              style: TextStyle(
                fontSize: 13,
                color: AppTheme.textMuted,
                letterSpacing: 0.2,
              ),
            ),
            SizedBox(height: 16),
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppTheme.primary,
              ),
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
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: AppTheme.errorColor,
                  size: 40,
                ),
                const SizedBox(height: 16),
                Text(
                  'Sendme could not start',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.outfit(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: AppTheme.textMuted,
                  ),
                ),
                if (onRetry != null) ...[
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Try again'),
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
