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

// Text scale is fixed at 1.0 here because the material_ui package used by
// this project does not re-export TextScale/textScaler. Cover every logical
// size at default scale; font scaling is covered separately by the design
// rules (Expanded/Flexible text, maxLines + ellipsis, Wrap button groups).
Future<void> pumpSizeMatrix(
  WidgetTester tester,
  Widget Function() builder,
) async {
  for (final size in _sizes) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(size: size),
        child: builder(),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull,
        reason: 'overflow at ${size.width}x${size.height}');
  }
}
