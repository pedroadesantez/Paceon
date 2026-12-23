import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/config.dart';
import 'core/providers.dart';
import 'core/router.dart';
import 'core/session_storage.dart';
import 'core/theme.dart';
import 'features/auth/auth_screens.dart';
import 'features/sync/local_store.dart';

Future<void> startApp() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Config.isComplete) {
    return runApp(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        home: const NotConfiguredScreen(),
      ),
    );
  }
  final dir = await getApplicationSupportDirectory();
  final store = await LocalStore.open(databaseFactory, p.join(dir.path, 'paceon.db'));
  await Supabase.initialize(
    url: Config.supabaseUrl,
    publishableKey: Config.supabaseKey,
    authOptions: FlutterAuthClientOptions(localStorage: SecureSessionStorage()),
  );
  runApp(
    ProviderScope(
      // Screens offer "Try again" themselves, so a failure should show at once.
      retry: (_, _) => null,
      overrides: [storeProvider.overrideWithValue(store)],
      child: const PaceonApp(),
    ),
  );
}

class PaceonApp extends ConsumerWidget {
  const PaceonApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    title: 'Paceon',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.light),
    darkTheme: buildTheme(Brightness.dark),
    themeMode: ref.watch(themeModeProvider),
    routerConfig: ref.watch(routerProvider),
    builder: (context, child) {
      final dark = context.isDark;
      // Keeps every screen clear of Android's navigation buttons, and the status bar readable.
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: Colors.transparent,
        ),
        child: ColoredBox(
          color: context.colors.surface,
          child: SafeArea(top: false, left: false, right: false, child: child!),
        ),
      );
    },
  );
}
