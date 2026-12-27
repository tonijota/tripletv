import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/core/net_image_cache.dart';
import 'package:tripletv/ui/widgets/focusable.dart';

// A 1x1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==',
);

void main() {
  testWidgets('a cached poster is decoded and painted', (tester) async {
    var asked = 0;
    NetImageCache.loaderForTesting = (url) async {
      asked++;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return _png;
    };
    addTearDown(() => NetImageCache.loaderForTesting = null);
    await tester.pumpWidget(
      const MaterialApp(
        home: Row(
          children: [
            SizedBox(width: 100, height: 150, child: NetImage('https://x/p.png')),
            SizedBox(width: 100, height: 150, child: NetImage('https://x/p.png', cacheWidth: 600)),
          ],
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    final raws = tester.widgetList<RawImage>(find.byType(RawImage)).toList();
    expect(raws, hasLength(2));
    expect(raws.every((r) => r.image != null), isTrue);
    expect(asked, 1);
  });
}
