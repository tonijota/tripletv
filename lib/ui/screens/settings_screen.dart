import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/lang.dart';
import '../../core/vpn.dart';
import '../../state/app_state.dart';
import '../../state/catalog_index.dart';
import '../../core/updater.dart' show kRepoUrl;
import '../widgets/brand.dart';
import '../widgets/update_dialog.dart';
import 'content_filter_screen.dart';
import 'sync_screen.dart';
import 'vpn_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.settings;
    final exp = app.userInfo?['exp_date'];
    final expDate = int.tryParse('$exp');
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Ajustes', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        ListTile(
          leading: const Icon(Icons.record_voice_over),
          title: const Text('Idiomas de audio preferidos'),
          subtitle: Text(s.audioLangs.map(langName).join(', ')),
          onTap: () async {
            final r = await pickLanguages(context, 'Audio', s.audioLangs);
            if (r != null) app.updateSettings(s.copyWith(audioLangs: r));
          },
        ),
        ListTile(
          leading: const Icon(Icons.subtitles),
          title: const Text('Idiomas de subtítulos preferidos'),
          subtitle: Text(s.subtitleLangs.map(langName).join(', ')),
          onTap: () async {
            final r = await pickLanguages(context, 'Subtítulos', s.subtitleLangs);
            if (r != null) app.updateSettings(s.copyWith(subtitleLangs: r));
          },
        ),
        ListTile(
          leading: const Icon(Icons.speaker),
          title: const Text('Salida de audio'),
          subtitle: Text(
            '${kAudioOutputs[s.audioOutput]}\n'
            'Con equipos 2.0/2.1, usa Estéreo si en las pistas 5.1 no se oye la voz',
          ),
          isThreeLine: true,
          onTap: () {
            final keys = kAudioOutputs.keys.toList();
            app.updateSettings(s.copyWith(audioOutput: keys[(keys.indexOf(s.audioOutput) + 1) % keys.length]));
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.nightlight_round),
          title: const Text('Modo noche'),
          subtitle: const Text('Comprime el volumen en pistas Dolby (AC3/E-AC3): menos explosiones, voz más clara'),
          value: s.nightMode,
          onChanged: (v) => app.updateSettings(s.copyWith(nightMode: v)),
        ),
        if (Platform.isAndroid)
          SwitchListTile(
            secondary: const Icon(Icons.slow_motion_video),
            title: const Text('Ajustar la frecuencia de la pantalla al vídeo'),
            subtitle: const Text(
              'Cambia la tele a 23,976 / 25 / 50 Hz según el vídeo para que se vea fluido '
              '(la pantalla puede quedarse en negro un segundo al empezar)',
            ),
            value: s.matchFrameRate,
            onChanged: (v) => app.updateSettings(s.copyWith(matchFrameRate: v)),
          ),
        ListTile(
          leading: const Icon(Icons.wallpaper),
          title: const Text('Fondo'),
          subtitle: Text(s.background == 'none' ? 'Liso' : spaceStyle(s.background).name),
          onTap: () async {
            final r = await showDialog<String>(
              context: context,
              builder: (context) => SimpleDialog(
                title: const Text('Fondo'),
                children: [
                  for (final st in [...kSpaceStyles.map((e) => (e.id, e.name)), ('none', 'Liso')])
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(context, st.$1),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 96,
                            height: 54,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: SpaceBackground(styleId: st.$1),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Text(st.$2),
                          if (st.$1 == s.background)
                            const Padding(padding: EdgeInsets.only(left: 8), child: Icon(Icons.check)),
                        ],
                      ),
                    ),
                ],
              ),
            );
            if (r != null) app.updateSettings(s.copyWith(background: r));
          },
        ),
        ListTile(
          leading: const Icon(Icons.filter_alt),
          title: const Text('Filtros de contenido'),
          subtitle: const Text('Ocultar países, alfabetos, categorías o lo que coincida con un patrón'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ContentFilterScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.sync),
          title: const Text('Copia y sincronización'),
          subtitle: const Text('Pasa listas, ajustes, historial y favoritos a otro aparato con un código'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.vpn_lock),
          title: const Text('VPN (WireGuard)'),
          subtitle: Text(
            Vpn.instance.configured
                ? '${kVpnModes[s.vpnMode]} · ${Vpn.instance.configName ?? ''}'
                : 'Para cuando el operador bloquea o corta la lista: Cloudflare WARP, Proton VPN…',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const VpnScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.stream),
          title: const Text('Formato de los canales en directo'),
          subtitle: Text(s.liveFormat == 'ts' ? 'MPEG-TS (.ts)' : 'HLS (.m3u8)'),
          onTap: () => app.updateSettings(s.copyWith(liveFormat: s.liveFormat == 'ts' ? 'm3u8' : 'ts')),
        ),
        const Divider(height: 32),
        ListTile(
          leading: const Icon(Icons.account_circle),
          title: Text('Lista: ${app.active?.name ?? '-'}'),
          subtitle: Text(
            [
              if (app.userInfo?['username'] != null) 'Usuario: ${app.userInfo!['username']}',
              if (expDate != null)
                'Caduca: ${DateTime.fromMillisecondsSinceEpoch(expDate * 1000).toLocal().toString().split(' ').first}',
              if (app.userInfo?['max_connections'] != null) 'Conexiones: ${app.userInfo!['max_connections']}',
            ].join(' · '),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.refresh),
          title: const Text('Recargar listas'),
          subtitle: const Text('Las listas se guardan 12 h en el aparato; esto las vuelve a descargar ya'),
          onTap: () async {
            final index = context.read<CatalogIndex>();
            final messenger = ScaffoldMessenger.of(context);
            await app.client?.clearCache();
            index.invalidate();
            messenger.showSnackBar(const SnackBar(content: Text('Listas borradas: se descargarán de nuevo')));
          },
        ),
        ListTile(leading: const Icon(Icons.logout), title: const Text('Cambiar de lista'), onTap: app.disconnect),
        const Divider(height: 32),
        ListTile(
          leading: const Icon(Icons.system_update),
          title: const Text('$kAppName $kAppVersion'),
          subtitle: const Text('Buscar actualizaciones · código abierto (GPL-3.0) en $kRepoUrl'),
          onTap: () => checkForUpdatesNow(context),
        ),
      ],
    );
  }
}

/// Multi-select of languages; the order of selection is the priority.
Future<List<String>?> pickLanguages(BuildContext context, String title, List<String> current) {
  return showDialog<List<String>>(
    context: context,
    builder: (context) {
      final sel = [...current];
      return StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text('$title · por orden de preferencia'),
          content: SizedBox(
            width: 420,
            height: 480,
            child: ListView(
              children: [
                for (final l in kLanguages)
                  CheckboxListTile(
                    value: sel.contains(l.code1),
                    title: Text(l.name),
                    secondary: sel.contains(l.code1) ? Text('${sel.indexOf(l.code1) + 1}') : null,
                    onChanged: (v) => setState(() => v! ? sel.add(l.code1) : sel.remove(l.code1)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
            FilledButton(
              onPressed: sel.isEmpty ? null : () => Navigator.pop(context, sel),
              child: const Text('Aceptar'),
            ),
          ],
        ),
      );
    },
  );
}
