import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/epg_service.dart';
import '../../xtream/epg.dart';
import '../../xtream/models.dart';
import '../widgets/focusable.dart';

const _channelWidth = 230.0;
const _rowHeight = 64.0;
const guideSpan = Duration(hours: 4);

/// Start of the guide window: half an hour before now, on a :00/:30 mark.
DateTime guideStart() {
  final n = DateTime.now();
  final half = DateTime(n.year, n.month, n.day, n.hour, n.minute >= 30 ? 30 : 0);
  return half.subtract(const Duration(minutes: 30));
}

String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// The time ruler above the rows.
class GuideHeader extends StatelessWidget {
  final DateTime from;
  const GuideHeader({super.key, required this.from});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
    child: SizedBox(
      height: 28,
      child: Row(
        children: [
          const SizedBox(width: _channelWidth + 8),
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) {
                final total = guideSpan.inMinutes;
                final now = DateTime.now().difference(from).inMinutes;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (var m = 0; m < total; m += 30)
                      Positioned(
                        left: c.maxWidth * m / total,
                        child: Text(
                          _hm(from.add(Duration(minutes: m))),
                          style: const TextStyle(color: Colors.white60),
                        ),
                      ),
                    if (now >= 0 && now <= total)
                      Positioned(
                        left: c.maxWidth * now / total - 1,
                        top: 20,
                        child: Container(width: 3, height: 8, color: Theme.of(context).colorScheme.primary),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

/// One channel of the guide: name, then its programmes laid out in time.
class GuideRow extends StatelessWidget {
  final LiveChannel channel;
  final DateTime from;
  final VoidCallback onPlay;
  const GuideRow({super.key, required this.channel, required this.from, required this.onPlay});

  @override
  Widget build(BuildContext context) {
    final epg = context.watch<EpgService>();
    final to = from.add(guideSpan);
    // Channels without a guide id never have programmes: do not ask.
    final programs = channel.epgChannelId == null ? const <EpgProgram>[] : epg.range(channel.id, from, to);
    final now = DateTime.now();
    final scheme = Theme.of(context).colorScheme;

    return SizedBox(
      height: _rowHeight,
      child: Row(
        children: [
          SizedBox(
            width: _channelWidth,
            child: FocusableCard(
              focusScale: 1.0,
              radius: 6,
              onTap: onPlay,
              child: Row(
                children: [
                  const SizedBox(width: 8),
                  SizedBox(width: 56, height: 36, child: NetImage(channel.logo, fit: BoxFit.contain, cacheWidth: 112)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      channel.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) {
                if (programs == null) {
                  return const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Cargando guía…', style: TextStyle(color: Colors.white38)),
                  );
                }
                if (programs.isEmpty) {
                  return const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Sin guía', style: TextStyle(color: Colors.white38)),
                  );
                }
                final total = guideSpan.inSeconds;
                return Stack(
                  children: [
                    for (final p in programs)
                      () {
                        final s = p.start.isBefore(from) ? from : p.start;
                        final e = p.end.isAfter(to) ? to : p.end;
                        final left = c.maxWidth * s.difference(from).inSeconds / total;
                        final width = c.maxWidth * e.difference(s).inSeconds / total - 3;
                        if (width < 6) return const SizedBox.shrink();
                        final isNow = p.isOnAt(now);
                        final past = p.end.isBefore(now);
                        return Positioned(
                          left: left,
                          top: 0,
                          bottom: 0,
                          width: width,
                          child: FocusableCard(
                            focusScale: 1.0,
                            radius: 6,
                            onTap: isNow ? onPlay : () => showProgramInfo(context, channel, p, onPlay),
                            child: Container(
                              color: isNow ? scheme.primary.withValues(alpha: 0.22) : null,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              child: Opacity(
                                opacity: past ? 0.5 : 1,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 15),
                                    ),
                                    if (width > 90)
                                      Text(
                                        '${_hm(p.start)}–${_hm(p.end)}',
                                        style: const TextStyle(fontSize: 12, color: Colors.white60),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      }(),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showProgramInfo(BuildContext context, LiveChannel channel, EpgProgram p, VoidCallback onPlay) {
  final days = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
  final day = p.start.day == DateTime.now().day ? 'Hoy' : '${days[p.start.weekday - 1]} ${p.start.day}';
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(p.title),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${channel.name} · $day ${_hm(p.start)}–${_hm(p.end)}', style: const TextStyle(color: Colors.white70)),
            if (p.description != null) ...[
              const SizedBox(height: 12),
              Text(p.description!, style: const TextStyle(height: 1.4)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cerrar')),
        FilledButton.icon(
          autofocus: true,
          onPressed: () {
            Navigator.pop(context);
            onPlay();
          },
          icon: const Icon(Icons.live_tv),
          label: const Text('Ver el canal'),
        ),
      ],
    ),
  );
}
