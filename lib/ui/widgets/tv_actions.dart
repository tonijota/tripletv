import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

bool _isOk(LogicalKeyboardKey k) =>
    k == LogicalKeyboardKey.select ||
    k == LogicalKeyboardKey.enter ||
    k == LogicalKeyboardKey.numpadEnter ||
    k == LogicalKeyboardKey.gameButtonA;

/// Short and long press of the remote's OK button for the focused [child]:
/// a short press runs [onTap] (on release), holding it 0.5 s runs
/// [onLongPress]. The menu key, a right click and a touch long-press also run
/// [onLongPress].
class TvActions extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const TvActions({super.key, required this.child, this.onTap, this.onLongPress});

  @override
  State<TvActions> createState() => _TvActionsState();
}

class _TvActionsState extends State<TvActions> {
  static const _hold = Duration(milliseconds: 600); // fallback if no key repeat arrives
  Timer? _timer;
  bool _down = false;
  bool _fired = false;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    final long = widget.onLongPress;
    if (long == null) return KeyEventResult.ignored;
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.contextMenu) {
      long();
      return KeyEventResult.handled;
    }
    if (!_isOk(e.logicalKey)) return KeyEventResult.ignored;
    if (e is KeyDownEvent) {
      _down = true;
      _fired = false;
      _timer?.cancel();
      _timer = Timer(_hold, () {
        if (!_down || !mounted) return;
        _fired = true;
        HapticFeedback.mediumImpact();
        long();
      });
      return KeyEventResult.handled;
    }
    if (e is KeyRepeatEvent) {
      // Android repeats a held key after its long-press timeout: that is the
      // system's own definition of a long press, use it.
      if (_down && !_fired) {
        _timer?.cancel();
        _fired = true;
        HapticFeedback.mediumImpact();
        long();
      }
      return KeyEventResult.handled;
    }
    if (e is KeyUpEvent) {
      _timer?.cancel();
      final wasDown = _down;
      _down = false;
      if (wasDown && !_fired) widget.onTap?.call();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _onKey,
    child: GestureDetector(onLongPress: widget.onLongPress, onSecondaryTap: widget.onLongPress, child: widget.child),
  );
}

class MenuAction {
  final IconData icon;
  final String label;
  final VoidCallback onSelected;
  const MenuAction(this.icon, this.label, this.onSelected);
}

/// Context menu that works with the remote: a list of big options; Back closes it.
Future<void> showActionsMenu(BuildContext context, String title, List<MenuAction> actions) async {
  final chosen = await showDialog<MenuAction>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      children: [
        for (final (i, a) in actions.indexed)
          ListTile(
            autofocus: i == 0,
            leading: Icon(a.icon),
            title: Text(a.label),
            onTap: () => Navigator.pop(context, a),
          ),
      ],
    ),
  );
  chosen?.onSelected();
}
