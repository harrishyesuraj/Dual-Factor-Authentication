// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_application_1/app.dart';
import 'package:flutter_application_1/core/failures.dart';
import 'package:flutter_application_1/features/admin/admin_api_client.dart';
import 'package:flutter_application_1/features/admin/admin_models.dart';
import 'package:flutter_application_1/features/admin/admin_providers.dart';
import 'package:flutter_application_1/features/admin/screens/maintenance_screen.dart';
import '../../helpers/size_matrix.dart';

class _FakeAdminApiClient extends AdminApiClient {
  _FakeAdminApiClient({required Future<ResetResult> Function() response})
      : super(
          baseUrlProvider: () => 'http://test:8000',
          tokenProvider: () => 'tok',
        ) {
    _response = response;
  }

  _FakeAdminApiClient.error(Object error)
      : super(
          baseUrlProvider: () => 'http://test:8000',
          tokenProvider: () => 'tok',
        ) {
    _response = () async => throw error;
  }

  late final Future<ResetResult> Function() _response;

  @override
  Future<ResetResult> resetAdmin({
    required String confirmPhrase,
    required String password,
    required bool wipeLogs,
    required bool wipeDevices,
  }) async => _response();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'setup_completed': true});
  });

  // Size matrix: MaintenanceScreen must not overflow at any size/scale
  testWidgets('overflow: maintenance screen', (tester) async {
    await pumpSizeMatrix(tester, () => ProviderScope(
          overrides: [
            adminSessionControllerProvider.overrideWith((ref) => _session()),
          ],
          child: const MaterialApp(
            home: Scaffold(body: MaintenanceScreen()),
          ),
        ));
  });

  Widget dialogApp() => MaterialApp(
        home: Scaffold(body: MaintenanceScreen()),
      );

  // Button disabled until phrase and password are valid
  testWidgets('button disabled until phrase and password valid',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        adminSessionControllerProvider.overrideWith((ref) => _session()),
      ],
      child: dialogApp(),
    ));

    await tester.tap(find.text('Reset all data'));
    await tester.pumpAndSettle();

    final button = find.widgetWithText(FilledButton, 'Yes, Delete Everything');
    expect(button, findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);

    await tester.enterText(find.byType(TextField).at(0), 'DELETE EVERYTHING');
    await tester.pump();
    expect(tester.widget<FilledButton>(button).onPressed, isNull);

    await tester.enterText(find.byType(TextField).at(1), 'secret');
    await tester.pump();
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
  });

  // RESET_DISABLED error message
  testWidgets('RESET_DISABLED shows server message', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        adminSessionControllerProvider.overrideWith((ref) => _session()),
        adminClientProvider.overrideWith((ref) => _FakeAdminApiClient.error(
            const HttpFailure(403, 'RESET_DISABLED'))),
      ],
      child: dialogApp(),
    ));

    await tester.tap(find.text('Reset all data'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'DELETE EVERYTHING');
    await tester.enterText(find.byType(TextField).at(1), 'secret');
    await tester.pump();

    await tester.tap(find.text('Yes, Delete Everything'));
    await tester.pumpAndSettle();

    expect(find.textContaining('RESET_DISABLED'), findsNothing);
    expect(
      find.textContaining(
        'Reset is disabled on the server. Set ENABLE_ADMIN_RESET=true'),
      findsOneWidget,
    );
  });

  // INVALID_PASSWORD keeps dialog open
  testWidgets('INVALID_PASSWORD keeps dialog open', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        adminSessionControllerProvider.overrideWith((ref) => _session()),
        adminClientProvider.overrideWith((ref) => _FakeAdminApiClient.error(
            const HttpFailure(401, 'INVALID_PASSWORD'))),
      ],
      child: dialogApp(),
    ));

    await tester.tap(find.text('Reset all data'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'DELETE EVERYTHING');
    await tester.enterText(find.byType(TextField).at(1), 'wrong');
    await tester.pump();

    await tester.tap(find.text('Yes, Delete Everything'));
    await tester.pumpAndSettle();

    expect(find.text('Invalid password'), findsOneWidget);
  });
}

AdminSessionController _session() {
  final session = AdminSessionController(
    client: AdminApiClient(
      baseUrlProvider: () => 'http://test:8000',
      tokenProvider: () => 'tok',
    ),
  );
  session.state = const AdminSessionState(
    token: 'tok',
    userId: 'USR_ADMIN',
    employeeId: 'ADMIN1',
    role: 'admin',
  );
  return session;
}
