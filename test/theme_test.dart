import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/main.dart' as app;

void main() {
  testWidgets('theme builds with Manrope and +2 sizes', (t) async {
    final theme = app.buildTheme(ColorScheme.fromSeed(seedColor: Colors.cyan, brightness: Brightness.dark));
    await t.pumpWidget(MaterialApp(theme: theme, home: const Scaffold(body: Text('hola'))));
    expect(t.takeException(), isNull);
    expect(theme.textTheme.bodyMedium!.fontSize, 16); // 14 + 2
    expect(theme.textTheme.bodyMedium!.fontFamily, 'Manrope');
  });
}
