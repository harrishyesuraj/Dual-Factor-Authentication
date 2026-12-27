// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _sizes = <Size>[
  Size(320, 568),
  Size(360, 640),
  Size(360, 800),
  Size(411, 891),
  Size(800, 600),
  Size(1280, 720),
];

const _scales = <double>[1.0, 1.5, 2.0];

// Pumps a builder at every logical size x text scale (1.0 / 1.5 / 2.0) and
// asserts tester.takeException() is null so no RenderFlex overflow passes
// silently. Uses standard Flutter MediaQuery (not material_ui textScaler).
Future<void> pumpSizeMatrix(
  WidgetTester tester,
  Widget Function() builder,
) async {
  for (final size in _sizes) {
    for (final scale in _scales) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(size: size)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: builder(),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull,
          reason:
              'overflow at ${size.width}x${size.height} scale $scale');
    }
  }
}
