import 'package:flutter/material.dart';
import 'package:my_app/src/rust/frb_generated.dart';
import 'package:my_app/src/theme/app_theme.dart';
import 'package:my_app/src/views/dashboard_page.dart';
import 'package:my_app/src/widgets/startup_error_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Object? initError;
  try {
    await RustLib.init();
  } catch (error, stackTrace) {
    // Without the native library every transfer API throws; show why instead of
    // a blank screen the user cannot act on.
    debugPrint('Failed to initialize the Rust library: $error\n$stackTrace');
    initError = error;
  }
  runApp(SendmeApp(initError: initError));
}

class SendmeApp extends StatelessWidget {
  const SendmeApp({super.key, this.initError});

  final Object? initError;

  @override
  Widget build(BuildContext context) {
    final error = initError;
    return MaterialApp(
      title: 'Sendme',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: error == null
          ? const DashboardPage()
          : StartupErrorPage(error: error),
    );
  }
}
