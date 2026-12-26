import 'package:diet_time/app/app.dart';
import 'package:diet_time/app/theme/app_theme.dart';
import 'package:diet_time/core/config/app_environment.dart';
import 'package:flutter/material.dart';
import 'package:diet_time/core/performance/performance_trace.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  final startup = Stopwatch()..start();
  WidgetsFlutterBinding.ensureInitialized();
  WidgetsBinding.instance.addPostFrameCallback((_) {
    PerformanceTrace.record('startup.first_frame', startup);
  });
  _startApp();
}

Future<void> _startApp() async {
  try {
    await AppEnvironment.initialize();
    runApp(const ProviderScope(child: DietTimeApp()));
  } catch (_) {
    // Do not send requests to a guessed backend if Apple cannot identify this
    // installation. Retry without creating any application providers.
    runApp(
      MaterialApp(
        theme: AppTheme.light(const Locale('en')),
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Unable to start Diet Time. Check your connection and try again.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _startApp,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
