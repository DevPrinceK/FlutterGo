import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'src/session_controller.dart';
import 'src/session_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: FlutterGoApp()));
}

class FlutterGoApp extends ConsumerStatefulWidget {
  const FlutterGoApp({super.key});

  @override
  ConsumerState<FlutterGoApp> createState() => _FlutterGoAppState();
}

class _FlutterGoAppState extends ConsumerState<FlutterGoApp> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final route = PlatformDispatcher.instance.defaultRouteName;
      final uri = Uri.tryParse(route);
      final payload = uri?.queryParameters['payload'];
      if (payload != null && payload.isNotEmpty) {
        ref.read(sessionControllerProvider.notifier).connect(payload);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FlutterGo',
      initialRoute: '/',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF5C6BF2),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0E1016),
        cardTheme: const CardThemeData(
          color: Color(0xFF171A23),
          margin: EdgeInsets.zero,
        ),
        useMaterial3: true,
      ),
      home: const SessionScreen(),
    );
  }
}
