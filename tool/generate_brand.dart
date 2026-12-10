// Renders the logo, the TV banner and the backgrounds to PNG.
// Run: flutter test tool/generate_brand.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/ui/widgets/brand.dart';

const out = 'build/brand';

Future<void> _loadManrope() async {
  final loader = FontLoader('Manrope');
  for (final w in [400, 500, 600, 700, 800]) {
    final bytes = File('assets/fonts/Manrope-$w.ttf').readAsBytesSync();
    loader.addFont(Future.value(bytes.buffer.asByteData()));
  }
  await loader.load();
}

Future<void> _render(WidgetTester t, Widget w, double width, double height, String name) async {
  final key = GlobalKey();
  t.view.physicalSize = Size(width, height);
  t.view.devicePixelRatio = 1;
  await t.pumpWidget(Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: RepaintBoundary(key: key, child: SizedBox(width: width, height: height, child: w))),
  ));
  await t.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$out/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(data!.buffer.asUint8List());
  });
}

void main() {
  testWidgets('brand assets', (t) async {
    await t.runAsync(_loadManrope);

    await _render(t, const TripleLogo(size: 1024), 1024, 1024, 'logo_1024');
    await _render(t, const TripleLogo(size: 1024, background: false), 1024, 1024, 'logo_mark_1024');
    for (final s in [16, 24, 32, 48, 64, 72, 96, 128, 144, 192, 256, 512]) {
      await _render(t, TripleLogo(size: s.toDouble()), s.toDouble(), s.toDouble(), 'logo_$s');
    }

    // Android TV launcher banner (320x180 at xhdpi, drawn at 2x for crispness).
    await _render(
      t,
      const SpaceBackground(styleId: 'nebula', child: Center(child: Wordmark(height: 110))),
      640,
      360,
      'banner_640x360',
    );
    await _render(
      t,
      const SpaceBackground(styleId: 'nebula', child: Center(child: Wordmark(height: 55))),
      320,
      180,
      'banner_320x180',
    );

    for (final s in kSpaceStyles) {
      await _render(
        t,
        SpaceBackground(
          styleId: s.id,
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Wordmark(height: 120),
              const SizedBox(height: 24),
              Text(s.name, style: const TextStyle(fontFamily: 'Manrope', fontSize: 34, color: Colors.white70)),
            ]),
          ),
        ),
        1920,
        1080,
        'bg_${s.id}',
      );
    }
  });
}
