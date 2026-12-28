// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_application_1/features/settings/help_screen.dart';
import '../helpers/size_matrix.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('overflow: help screen', (tester) async {
    await pumpSizeMatrix(tester, () => const MaterialApp(home: HelpScreen()));
  });

  testWidgets('help tile opens help screen', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: HelpScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Help & Instructions'), findsOneWidget);
  });
}
