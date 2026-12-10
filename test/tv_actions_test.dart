import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tripletv/state/category_pins.dart';
import 'package:tripletv/state/content_filter.dart';
import 'package:tripletv/ui/widgets/focusable.dart';
import 'package:tripletv/xtream/models.dart';

void main() {
  Future<(List<String>, FocusNode)> pump(WidgetTester t) async {
    final log = <String>[];
    final node = FocusNode();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FocusableCard(
          focusNode: node,
          onTap: () => log.add('tap'),
          onLongPress: () => log.add('long'),
          child: const SizedBox(width: 100, height: 100),
        ),
      ),
    ));
    node.requestFocus();
    await t.pump();
    return (log, node);
  }

  testWidgets('short OK press taps on release', (t) async {
    final (log, _) = await pump(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.select);
    await t.pump(const Duration(milliseconds: 150));
    await t.sendKeyUpEvent(LogicalKeyboardKey.select);
    await t.pump();
    expect(log, ['tap']);
  });

  testWidgets('holding OK opens the menu and does not tap', (t) async {
    final (log, _) = await pump(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.select);
    await t.pump(const Duration(milliseconds: 700));
    await t.sendKeyUpEvent(LogicalKeyboardKey.select);
    await t.pump();
    expect(log, ['long']);
  });

  test('pinned categories go first, in pin order', () async {
    SharedPreferences.setMockInitialValues({});
    final pins = CategoryPins(await SharedPreferences.getInstance())..setProfile('p');
    const cats = [Category('1', 'A'), Category('2', 'B'), Category('3', 'C')];
    await pins.toggle(CatalogKind.movies, '3');
    await pins.toggle(CatalogKind.movies, '2');
    expect(pins.order(CatalogKind.movies, cats).map((c) => c.id), ['3', '2', '1']);
    await pins.toggle(CatalogKind.movies, '3');
    expect(pins.order(CatalogKind.movies, cats).map((c) => c.id), ['2', '1', '3']);
    expect(pins.order(CatalogKind.series, cats).map((c) => c.id), ['1', '2', '3']);
  });
}
