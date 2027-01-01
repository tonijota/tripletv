import 'dart:async';

import 'package:flutter/widgets.dart';

import '../xtream/xtream_client.dart';

/// Keeps films and series up to date: a little after the app starts or comes
/// back to the front, every few hours while it stays open, and when asked
/// ("Actualizar" in the menu). What is on screen goes on meanwhile.
class CatalogRefresh extends ChangeNotifier with WidgetsBindingObserver {
  final XtreamClient? Function() client;

  /// Something is playing: the download would compete with it.
  final bool Function() busy;

  CatalogRefresh({required this.client, required this.busy, this.startDelay = const Duration(seconds: 10)});

  /// On starting and on coming back: not again if it was done just before.
  static const onStart = Duration(hours: 1);

  /// While the app stays open.
  static const whileOpen = Duration(hours: 6);

  /// Asked for right after another one: nothing new to expect.
  static const _justDone = Duration(minutes: 1);

  /// Time for the saved lists to show first.
  final Duration startDelay;

  Timer? _startTimer;
  Timer? _tick;
  XtreamClient? _known;
  bool _starting = false;
  bool _background = false;
  DateTime? _failedAt;
  Future<CatalogNews>? _running;

  bool get running => _running != null;

  /// Follows the app's list: connecting to one counts as a start.
  void start(Listenable app) {
    WidgetsBinding.instance.addObserver(this);
    app.addListener(_onApp);
    _tick = Timer.periodic(const Duration(minutes: 5), (_) => unawaited(check()));
    _onApp();
  }

  void _onApp() {
    final c = client();
    if (identical(c, _known)) return;
    _known = c;
    _failedAt = null;
    if (c != null) _soon();
  }

  void _soon() {
    _starting = true;
    _startTimer?.cancel();
    _startTimer = Timer(startDelay, () => unawaited(check()));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _background = true;
    if (state == AppLifecycleState.resumed && _background) {
      _background = false;
      _soon();
    }
  }

  /// Renews the lists if it is time to. What cannot be done now (playing, no
  /// connection) waits for the next look.
  Future<void> check() async {
    final c = client();
    if (c == null || running || _background || busy()) return;
    final failed = _failedAt;
    if (failed != null && DateTime.now().difference(failed) < const Duration(minutes: 30)) return;
    final limit = _starting ? onStart : whileOpen;
    final date = await c.catalogDate();
    // Never downloaded: the screens are on it.
    if (date == null || running) return;
    if (DateTime.now().difference(date) >= limit) {
      try {
        await _run(c, limit, whole: false);
      } catch (_) {
        _failedAt = DateTime.now();
        return;
      }
    }
    _starting = false;
  }

  /// Now, because the user asks. Throws when it cannot.
  Future<CatalogNews> now() {
    final c = client();
    if (c == null) return Future.error(XtreamException('No hay ninguna lista conectada'));
    return _running ?? _run(c, _justDone, whole: true);
  }

  Future<CatalogNews> _run(XtreamClient c, Duration olderThan, {required bool whole}) {
    final run = c.renewCatalog(olderThan: olderThan, whole: whole).whenComplete(() {
      _running = null;
      notifyListeners();
    });
    _running = run;
    notifyListeners();
    return run;
  }

  @override
  void dispose() {
    _startTimer?.cancel();
    _tick?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

/// "12 películas y 3 series nuevas".
String describeNews(CatalogNews n) {
  final parts = [
    if (n.movies > 0) n.movies == 1 ? '1 película' : '${n.movies} películas',
    if (n.series > 0) n.series == 1 ? '1 serie' : '${n.series} series',
  ];
  final updated = switch (n.updatedSeries) {
    0 => '',
    1 => '1 serie con cambios',
    final u => '$u series con cambios',
  };
  if (parts.isEmpty) return updated.isEmpty ? 'Ya está todo al día' : 'Actualizado: $updated';
  final fresh = '${parts.join(' y ')} ${n.movies + n.series == 1 ? 'nueva' : 'nuevas'}';
  return 'Actualizado: $fresh${updated.isEmpty ? '' : ', $updated'}';
}
