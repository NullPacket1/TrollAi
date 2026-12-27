import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'core/app_theme.dart';
import 'screens/app_shell.dart';
import 'services/api_service.dart';
import 'services/document_extractor.dart';
import 'state/app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows || Platform.isLinux) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  try {
    await DocumentExtractor.initializePdfEngine();
  } catch (error) {
    // Keep chat usable if native PDF support fails; PDF attachments will show
    // a specific extraction error and the extractor can retry initialization.
    debugPrint('TroLAí PDF engine initialization failed: $error');
  }
  final state = AppState(ApiService());
  await state.initialize();
  runApp(ChangeNotifierProvider.value(value: state, child: const TroLAiApp()));
}

class TroLAiApp extends StatelessWidget {
  const TroLAiApp({super.key});

  @override
  Widget build(BuildContext context) => Consumer<AppState>(builder: (context, state, _) => MaterialApp(
        title: 'TroLAí',
        debugShowCheckedModeBanner: false,
        theme: state.isDarkTheme ? AppTheme.dark : AppTheme.light,
        home: const AppShell(),
      ));
}
