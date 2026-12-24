import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/widgets/marz_icon.dart';

/// Matches a picture that draws a path in [colour].
PaintPattern _uses(Color colour) => paints
  ..something(
    (method, arguments) =>
        method == #drawPath &&
        (arguments[1] as Paint).color.toARGB32() == colour.toARGB32(),
  );

void main() {
  testWidgets('every icon draws, on and off, in the colours around it', (tester) async {
    const ink = Color(0xFF123456);
    for (final icon in MarzIcons.values) {
      for (final on in [true, false]) {
        await tester.pumpWidget(
          Center(
            child: IconTheme(
              data: const IconThemeData(color: ink, size: 30),
              child: MarzIcon(icon, on: on),
            ),
          ),
        );
        expect(tester.takeException(), isNull, reason: icon.name);
        expect(tester.getSize(find.byType(CustomPaint)), const Size.square(30));
        final drawn = find.byType(CustomPaint);
        expect(drawn, _uses(ink), reason: icon.name);
        // A plain cross has no detail.
        final coral = on && icon != MarzIcons.close;
        expect(drawn, coral ? _uses(AppColors.coral) : isNot(_uses(AppColors.coral)), reason: icon.name);
      }
    }
  });
}
