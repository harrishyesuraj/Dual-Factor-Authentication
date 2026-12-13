import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/features/admin/admin_models.dart';
import 'package:flutter_application_1/features/admin/screens/logs_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

AccessLogEntry _entry(int id, String result) => AccessLogEntry(
      id: id,
      timestamp: '2026-01-01T00:00:00+00:00',
      userId: 'USR_1',
      deviceId: 'ESP32_001',
      result: result,
    );

void main() {
  group('logResultPresentation', () {
    test('known values have distinct icons', () {
      expect(logResultPresentation('GRANTED').icon, Icons.check_circle);
      expect(logResultPresentation('FACE_VERIFIED').icon, Icons.face);
      expect(logResultPresentation('DENIED').icon, Icons.cancel);
      expect(logResultPresentation('SECURITY_EVENT').icon,
          Icons.warning_amber);
      // FACE_VERIFIED is distinct from GRANTED's check.
      expect(logResultPresentation('FACE_VERIFIED').icon,
          isNot(logResultPresentation('GRANTED').icon));
    });

    test('unknown values render generically (neutral icon, no color)', () {
      final presentation = logResultPresentation('SOME_FUTURE_RESULT');
      expect(presentation.icon, Icons.help_outline);
      expect(presentation.color, isNull);
    });
  });

  testWidgets('LogsScreen renders FACE_VERIFIED and unknown results',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          adminUsersProvider.overrideWith((ref) async => const []),
          adminDevicesProvider
              .overrideWith((ref) async => const DeviceListPage([], 0)),
          adminLogsProvider.overrideWith(
            (ref, query) async => LogPage(
              [
                _entry(2, 'FACE_VERIFIED'),
                _entry(1, 'SOME_FUTURE_RESULT'),
              ],
              2,
              50,
              0,
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: LogsScreen())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('FACE_VERIFIED'), findsWidgets);
    expect(find.byIcon(Icons.face), findsOneWidget);
    expect(find.textContaining('SOME_FUTURE_RESULT'), findsWidgets);
    expect(find.byIcon(Icons.help_outline), findsOneWidget);
    // Result filter dropdown still offers FACE_VERIFIED.
    await tester.tap(find.text('All results'));
    await tester.pumpAndSettle();
    expect(find.text('FACE_VERIFIED'), findsWidgets);
  });
}
