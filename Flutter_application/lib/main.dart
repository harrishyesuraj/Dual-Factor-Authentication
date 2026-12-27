import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'features/settings/settings_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final repo = SettingsRepository();
  await repo.migrateSetupCompletedIfNeeded();
  final done = await repo.setupCompleted();
  runApp(ProviderScope(
    overrides: [setupCompletedProvider.overrideWith((ref) => done)],
    child: const DualFactorApp(),
  ));
}