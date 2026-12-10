import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/ui/widgets/focusable.dart';

/// Replica of the player's layer stack: a spinner that comes and goes before
/// the on-screen controls (live streams buffer constantly).
class _Osd extends StatefulWidget {
  final bool keyed;
  final FocusNode play;
  final Map<FocusNode, String> names;
  const _Osd({super.key, required this.keyed, required this.play, required this.names});
  @override
  State<_Osd> createState() => _OsdState();
}

class _OsdState extends State<_Osd> {
  bool buffering = false;
  void toggle() => setState(() => buffering = !buffering);

  Widget btn(String n, {FocusNode? node}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: FocusableCard(
          focusNode: node,
          onTap: () {},
          onFocusChange: (f) {
            if (f) widget.names[FocusManager.instance.primaryFocus!] = n;
          },
          child: Padding(padding: const EdgeInsets.all(10), child: Text(n)),
        ),
      );

  @override
  Widget build(BuildContext context) => Stack(children: [
        const SizedBox.expand(),
        if (buffering)
          widget.keyed ? const Center(key: ValueKey('spinner'), child: Text('…')) : const Center(child: Text('…')),
        Positioned(
          key: widget.keyed ? const ValueKey('osd-bottom') : null,
          left: 0,
          right: 0,
          bottom: 0,
          child: FocusTraversalGroup(
            child: Row(children: [btn('play', node: widget.play), btn('+10'), const Spacer(), btn('audio'), btn('subs')]),
          ),
        ),
        // A toast that comes and goes after the controls (\"Reconectando…\", subtitles found...).
        if (!buffering)
          widget.keyed ? const Positioned(key: ValueKey('toast'), top: 0, child: Text('aviso')) : const Positioned(top: 0, child: Text('aviso')),
      ]);
}

Future<List<String>> run(WidgetTester t, {required bool keyed}) async {
  final play = FocusNode();
  final names = <FocusNode, String>{};
  final key = GlobalKey<_OsdState>();
  await t.pumpWidget(MaterialApp(home: Scaffold(body: _Osd(key: key, keyed: keyed, play: play, names: names))));
  play.requestFocus();
  await t.pump();
  final path = <String>[];
  for (var i = 0; i < 3; i++) {
    key.currentState!.toggle(); // buffering starts/stops between presses
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
    final f = FocusManager.instance.primaryFocus;
    path.add(names[f] ?? 'perdido');
  }
  return path;
}

void main() {
  testWidgets('without keys, layers coming and going around the controls break Right (the bug)', (t) async {
    // The reported symptom: Right never gets past the first buttons.
    expect(await run(t, keyed: false), isNot(equals(['+10', 'audio', 'subs'])));
  });

  testWidgets('with keys, Right goes from play to audio and subtitles', (t) async {
    expect(await run(t, keyed: true), ['+10', 'audio', 'subs']);
  });
}
