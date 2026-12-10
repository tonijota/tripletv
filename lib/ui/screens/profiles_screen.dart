import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/app_state.dart';
import '../../xtream/models.dart';
import '../widgets/brand.dart';
import 'sync_screen.dart';
import '../widgets/focusable.dart';
import '../widgets/tv_text_field.dart';

/// List of Xtream accounts; pick one to connect, or add/edit/delete.
class ProfilesScreen extends StatefulWidget {
  const ProfilesScreen({super.key});

  @override
  State<ProfilesScreen> createState() => _ProfilesScreenState();
}

class _ProfilesScreenState extends State<ProfilesScreen> {
  bool _triedAuto = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_triedAuto) return;
    _triedAuto = true;
    final app = context.read<AppState>();
    final last = app.profiles.where((p) => p.id == app.lastProfileId).firstOrNull;
    if (last != null) WidgetsBinding.instance.addPostFrameCallback((_) => app.connect(last));
  }

  Future<void> _edit([XtreamProfile? p]) async {
    final r = await showDialog<XtreamProfile>(
      context: context,
      builder: (_) => _ProfileDialog(profile: p),
    );
    if (r != null && mounted) await context.read<AppState>().saveProfile(r);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final connecting = app.status == ConnectionStatus.connecting;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Wordmark(height: 64),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Text('Elige una lista Xtream'),
                  const SizedBox(width: 24),
                  OutlinedButton.icon(
                    autofocus: app.profiles.isEmpty,
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncScreen())),
                    icon: const Icon(Icons.sync),
                    label: const Text('Recibir de otro aparato'),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              if (connecting) const LinearProgressIndicator(),
              if (app.status == ConnectionStatus.error)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(app.error ?? 'Error', style: const TextStyle(color: Colors.redAccent)),
                ),
              Expanded(
                child: Wrap(
                  spacing: 20,
                  runSpacing: 20,
                  children: [
                    for (final (i, p) in app.profiles.indexed)
                      SizedBox(
                        width: 260,
                        height: 140,
                        child: FocusableCard(
                          autofocus: i == 0,
                          onTap: connecting ? null : () => app.connect(p),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.live_tv),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        p.name,
                                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  p.base,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white60),
                                ),
                                const Spacer(),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    IconButton(
                                      tooltip: 'Editar',
                                      icon: const Icon(Icons.edit),
                                      onPressed: () => _edit(p),
                                    ),
                                    IconButton(
                                      tooltip: 'Borrar',
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed: () => app.deleteProfile(p),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    SizedBox(
                      width: 260,
                      height: 140,
                      child: FocusableCard(
                        onTap: () => _edit(),
                        child: const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [Icon(Icons.add, size: 40), Text('Añadir lista')],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileDialog extends StatefulWidget {
  final XtreamProfile? profile;
  const _ProfileDialog({this.profile});

  @override
  State<_ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<_ProfileDialog> {
  late final _name = TextEditingController(text: widget.profile?.name);
  late final _server = TextEditingController(text: widget.profile?.server);
  late final _user = TextEditingController(text: widget.profile?.username);
  late final _pass = TextEditingController(text: widget.profile?.password);
  String? _error;

  void _save() {
    if (_server.text.trim().isEmpty || _user.text.trim().isEmpty) {
      setState(() => _error = 'Servidor y usuario son obligatorios');
      return;
    }
    Navigator.pop(
      context,
      XtreamProfile(
        id: widget.profile?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
        name: _name.text.trim().isEmpty ? Uri.tryParse(_server.text)?.host ?? 'Lista' : _name.text.trim(),
        server: _server.text.trim(),
        username: _user.text.trim(),
        password: _pass.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.profile == null ? 'Nueva lista Xtream' : 'Editar lista'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TvTextField(
            controller: _name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nombre'),
          ),
          TvTextField(
            controller: _server,
            decoration: const InputDecoration(labelText: 'Servidor', hintText: 'http://servidor.com:8080'),
            keyboardType: TextInputType.url,
          ),
          TvTextField(
            controller: _user,
            decoration: const InputDecoration(labelText: 'Usuario'),
          ),
          TvTextField(
            controller: _pass,
            decoration: const InputDecoration(labelText: 'Contraseña'),
            obscureText: true,
            onSubmitted: (_) => _save(),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
      FilledButton(onPressed: _save, child: const Text('Guardar')),
    ],
  );
}
