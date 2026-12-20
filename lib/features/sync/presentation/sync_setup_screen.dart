import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/di/providers.dart';
import '../../../core/errors/vault_exceptions.dart';
import '../../../core/extensions/context_x.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_colors.dart';
import '../../../services/sync/sync_engine.dart';
import '../../../services/sync/sync_transport.dart';
import '../../../widgets/app_text_field.dart';
import '../../../widgets/common.dart';
import '../../../widgets/g04_scaffold.dart';
import '../../../widgets/glass_card.dart';
import '../../../widgets/neon_button.dart';
import '../../settings/application/settings_controller.dart';
import '../application/sync_controller.dart';
import '../sync_invite.dart';
import '../synology_setup.dart';

/// Connects this device with the sync server (e.g. the user's Synology).
///
/// Step 1 (once): create the server on the Synology with the generated
/// Docker Compose project. Step 2 (every device): enter address, user and
/// password and connect. A second device additionally confirms the master
/// password of the vault already on the server.
class SyncSetupScreen extends ConsumerStatefulWidget {
  const SyncSetupScreen({super.key});

  @override
  ConsumerState<SyncSetupScreen> createState() => _SyncSetupScreenState();
}

class _SyncSetupScreenState extends ConsumerState<SyncSetupScreen> {
  /// Form of "connect this device" (everybody).
  final _form = GlobalKey<FormState>();

  /// Form of "set up the server" (only the owner of the Synology).
  final _adminForm = GlobalKey<FormState>();
  final _url = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  final _adminUser = TextEditingController(text: 'g04sync');
  final _adminPassword = TextEditingController();
  final _extras = <_ExtraUser>[];
  final _inviteText = TextEditingController();

  /// Invitation the web app was opened with (pre-filled, never connected
  /// automatically).
  SyncInvite? _invite;

  /// This device is already connected: the screen only creates invitations.
  bool _connected = false;
  bool _busy = false;

  /// The saved persons were read (nothing is written before that).
  bool _peopleLoaded = false;

  @override
  void initState() {
    super.initState();
    // The name entered when the vault was created is the suggested login.
    _user.text = SynologySetup.suggestUser(
      ref.read(settingsControllerProvider).displayName,
    );
    final invite = SyncInvite.fromLaunch();
    SyncInvite.consume();
    if (invite != null) _applyInvite(invite);
    _connected = ref.read(syncControllerProvider).configured;
    _loadSaved();
    if (_connected) {
      // The invitations carry the address of the server this device uses.
      ref.read(syncControllerProvider.notifier).serverUrl().then((url) {
        if (mounted && url != null) {
          setState(() => _url.text = url.replaceAll(RegExp(r'/+$'), ''));
        }
      });
    }
  }

  /// Restores the invited persons (and the server login of this device as
  /// default for the main user) from the encrypted storage.
  Future<void> _loadSaved() async {
    final sync = ref.read(syncControllerProvider.notifier);
    try {
      final people = await sync.loadPeople();
      final login = await sync.ownLogin();
      if (!mounted) return;
      setState(() {
        for (final p in people) {
          if (_extras.length >= SynologySetup.maxExtraUsers) break;
          _extras.add(_newExtra(p.name, p.password));
        }
        _peopleLoaded = true;
        if (login != null &&
            _adminPassword.text.isEmpty &&
            login.username.toLowerCase() == _adminUser.text.trim().toLowerCase()) {
          _adminPassword.text = login.password;
        }
      });
    } on Object {
      if (mounted) setState(() => _peopleLoaded = true);
    }
  }

  _ExtraUser _newExtra(String name, String password) {
    final extra = _ExtraUser(
      TextEditingController(text: name),
      TextEditingController(text: password),
    );
    extra.name.addListener(_savePeople);
    return extra;
  }

  /// Keeps the list of persons on this device (encrypted).
  void _savePeople() {
    if (!_peopleLoaded) return;
    final people = [
      for (final e in _extras)
        (name: e.name.text.trim(), password: e.password.text),
    ];
    unawaited(
      ref.read(syncControllerProvider.notifier).savePeople(people).catchError(
        (Object _) {},
      ),
    );
  }

  void _applyInvite(SyncInvite invite) {
    _invite = invite;
    _url.text = invite.server;
    _user.text = invite.user;
    _password.text = invite.password ?? '';
  }

  /// A pasted invitation link (or a message containing one) fills the form.
  void _onInvitePasted(String text) {
    final invite = SyncInvite.tryParse(text);
    if (invite == null) return;
    setState(() => _applyInvite(invite));
    _inviteText.clear();
    context.showSnack(tr('Einladung übernommen'));
  }

  /// Copies the invitation of [extra] (without the password).
  Future<void> _copyInvite(_ExtraUser extra) async {
    final server = _url.text.trim();
    final name = extra.name.text.trim();
    try {
      WebDavTransport.normalizeUrl(server);
      if (server.isEmpty || !SynologySetup.isValidUser(name)) throw ArgumentError();
    } on Object {
      context.showError(
        tr('Trage zuerst unter „1. Dieses Gerät verbinden“ die Server-Adresse ein.'),
      );
      return;
    }
    final link = SyncInvite(server: server, user: name).toUri();
    await _copyText(
      tr(
        'Einladung zu G04Passwort für {name}:\n{link}\n'
        'Server-Passwort: {password}\n'
        'Füge diese ganze Nachricht in der App ein und lösche sie danach.',
        {'name': name, 'link': link, 'password': extra.password.text},
      ),
    );
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _password.clear();
    _password.dispose();
    _inviteText.dispose();
    _adminUser.dispose();
    _adminPassword.clear();
    _adminPassword.dispose();
    for (final extra in _extras) {
      extra.dispose();
    }
    super.dispose();
  }

  String? _validateUser(String? v) => SynologySetup.isValidUser(v ?? '')
      ? null
      : tr('3–32 Zeichen: Buchstaben, Ziffern, Punkt, Minus, Unterstrich');

  /// Name of an additional person: valid and unique (case-insensitive) among
  /// all server users of the project.
  String? _validateExtraName(_ExtraUser self, String? v) {
    final invalid = _validateUser(v);
    if (invalid != null) return invalid;
    final name = v!.trim().toLowerCase();
    final others = [
      _adminUser.text.trim(),
      for (final e in _extras)
        if (!identical(e, self)) e.name.text.trim(),
    ];
    return others.any((o) => o.toLowerCase() == name)
        ? tr('Dieser Benutzername wird schon verwendet')
        : null;
  }

  String? _validatePassword(String? v) =>
      (v ?? '').length < 12 ? tr('Mindestens 12 Zeichen') : null;

  /// 24 random letters and digits (≈ 143 bit) – easy to paste, no
  /// characters that need escaping in the server configuration.
  String _randomPassword() {
    const alphabet =
        'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
    final bytes = ref.read(cryptoServiceProvider).randomBytes(64);
    final out = StringBuffer();
    for (final b in bytes) {
      // Rejection sampling keeps the distribution uniform.
      if (b >= 256 - 256 % alphabet.length) continue;
      out.write(alphabet[b % alphabet.length]);
      if (out.length == 24) break;
    }
    return out.toString();
  }

  void _generatePassword() {
    _adminPassword.text = _randomPassword();
    setState(() {});
  }

  void _addExtra() {
    if (_extras.length >= SynologySetup.maxExtraUsers) return;
    var n = _extras.length + 1;
    final taken = {
      _adminUser.text.trim().toLowerCase(),
      for (final e in _extras) e.name.text.trim().toLowerCase(),
    };
    while (taken.contains('person$n')) {
      n++;
    }
    setState(() {
      _extras.add(_newExtra('person$n', _randomPassword()));
    });
    _savePeople();
  }

  void _removeExtra(_ExtraUser extra) {
    setState(() => _extras.remove(extra));
    _savePeople();
    // The field of the removed person is still in this frame's widget tree.
    WidgetsBinding.instance.addPostFrameCallback((_) => extra.dispose());
  }

  Future<void> _copyPassword(String value) => _copyText(value);

  Future<void> _copyText(String value) async {
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (mounted) context.showSnack(tr('Kopiert'));
    } on Object {
      if (mounted) context.showError(kCopyFailed);
    }
  }

  Future<void> _showCompose() async {
    if (!(_adminForm.currentState?.validate() ?? false)) return;
    final String compose;
    try {
      compose = SynologySetup.compose(
        username: _adminUser.text.trim(),
        password: _adminPassword.text,
        extraUsers: [
          for (final e in _extras)
            (username: e.name.text.trim(), password: e.password.text),
        ],
      );
    } on ArgumentError {
      _adminForm.currentState?.validate();
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Projekt für die Synology')),
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  'Container Manager › Projekt › Erstellen › „docker-compose.yml '
                  'erstellen“ und diesen Text einfügen.',
                ),
                style: dialogContext.text.bodySmall,
              ),
              const SizedBox(height: 10),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.glassBorder),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      compose,
                      style: const TextStyle(
                        fontFamily: 'RobotoMono',
                        fontSize: 11.5,
                        height: 1.35,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr('Schließen')),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: Text(tr('Kopieren')),
            onPressed: () async {
              try {
                await Clipboard.setData(ClipboardData(text: compose));
                if (dialogContext.mounted) {
                  dialogContext.showSnack(tr('Kopiert'));
                }
              } on Object {
                if (dialogContext.mounted) dialogContext.showError(kCopyFailed);
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _connect({String? masterPassword}) async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(syncControllerProvider.notifier)
          .connect(
            url: _url.text,
            username: _user.text.trim(),
            password: _password.text,
            masterPassword: masterPassword,
          );
      if (!mounted) return;
      context.showSnack(
        tr('Synchronisation eingerichtet – {n} Einträge geladen, {m} hochgeladen', {
          'n': result.downloaded,
          'm': result.uploaded,
        }),
        icon: Icons.cloud_done_rounded,
      );
      context.pop();
    } on SyncNeedsPasswordException {
      if (!mounted) return;
      setState(() => _busy = false);
      final password = await _askMasterPassword();
      if (password != null) await _connect(masterPassword: password);
    } on SyncException catch (e) {
      if (mounted) context.showError(e.message);
    } on VaultException catch (e) {
      if (mounted) context.showError(e.message);
    } on Object catch (e) {
      if (mounted) {
        context.showError(tr('Fehler: {e}', {'e': e}));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askMasterPassword() async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(
          Icons.key_rounded,
          size: 36,
          color: AppColors.neonBlueLight,
        ),
        title: Text(tr('Tresor auf dem Server gefunden')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              tr(
                'Gib das Master-Passwort des Tresors ein, der bereits '
                'synchronisiert wird (vom ersten Gerät). Das ist nur einmal '
                'nötig.',
              ),
              style: dialogContext.text.bodySmall,
            ),
            const SizedBox(height: 14),
            AppTextField(
              controller: controller,
              label: tr('Master-Passwort'),
              icon: Icons.lock_outline_rounded,
              isSecret: true,
              onSubmitted: (v) => Navigator.pop(dialogContext, v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr('Abbrechen')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: Text(tr('Verbinden')),
          ),
        ],
      ),
    );
    controller.dispose();
    return (result == null || result.isEmpty) ? null : result;
  }

  Widget _extraCard(_ExtraUser extra) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 6, 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.glassBorder),
      ),
      child: Column(
        children: [
          AppTextField(
            controller: extra.name,
            label: tr('Benutzername'),
            icon: Icons.person_outline_rounded,
            validator: (v) => _validateExtraName(extra, v),
          ),
          const SizedBox(height: 10),
          AppTextField(
            controller: extra.password,
            label: tr('Server-Passwort'),
            icon: Icons.password_rounded,
            readOnly: true,
            monospace: true,
            suffix: IconButton(
              tooltip: tr('Kopieren'),
              icon: const Icon(Icons.copy_rounded),
              onPressed: () => _copyPassword(extra.password.text),
            ),
          ),
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              TextButton.icon(
                icon: const Icon(Icons.link_rounded, size: 18),
                label: Text(tr('Einladung kopieren')),
                onPressed: () => _copyInvite(extra),
              ),
              TextButton.icon(
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: Text(tr('Entfernen')),
                onPressed: () => _removeExtra(extra),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final muted = context.text.bodySmall?.copyWith(
      height: 1.45,
      color: AppColors.textSecondary,
    );
    return G04Scaffold(
      title: _connected
          ? tr('Weitere Personen einladen')
          : tr('Synology verbinden'),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          if (_connected)
            GlassCard(
              child: Text(
                tr(
                  'Dieses Gerät ist bereits mit {host} verbunden. Hier '
                  'erzeugst du die Einladungen für weitere Personen.',
                  {'host': ref.watch(syncControllerProvider).host ?? ''},
                ),
                style: muted,
              ),
            )
          else ...[
          SectionHeader(tr('1. Dieses Gerät verbinden')),
          Form(
            key: _form,
            child: GlassCard(
              child: Column(
                children: [
                  Text(
                    tr(
                      'Gib Server-Adresse, Benutzername und Server-Passwort '
                      'ein, die du vom Besitzer der Synology bekommen hast. '
                      'Jede Person hat ihren eigenen Benutzernamen.',
                    ),
                    style: muted,
                  ),
                  const SizedBox(height: 14),
                  if (_invite != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.neonBlueLight),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.mark_email_read_outlined,
                            color: AppColors.neonBlueLight,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              tr(
                                'Einladung für {user} auf {host}. Gib das '
                                'Server-Passwort ein, das du bekommen hast. '
                                'Verbinde dich nur, wenn die Einladung von '
                                'jemandem kommt, dem du vertraust.',
                                {'user': _invite!.user, 'host': _invite!.host},
                              ) +
                                  (_invite!.password == null
                                      ? ''
                                      : ' ${tr('Das Server-Passwort ist schon eingetragen.')}'),
                              style: context.text.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ] else ...[
                    AppTextField(
                      controller: _inviteText,
                      label: tr('Einladungs-Link einfügen (optional)'),
                      icon: Icons.link_rounded,
                      keyboardType: TextInputType.url,
                      onChanged: _onInvitePasted,
                    ),
                    const SizedBox(height: 12),
                  ],
                  AppTextField(
                    controller: _url,
                    label: tr('Server-Adresse'),
                    hint: 'https://name.synology.me',
                    icon: Icons.dns_rounded,
                    keyboardType: TextInputType.url,
                    validator: (v) {
                      try {
                        WebDavTransport.normalizeUrl(v ?? '');
                        return null;
                      } on SyncException catch (e) {
                        return e.message;
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  AppTextField(
                    controller: _user,
                    label: tr('Benutzername'),
                    hint: tr('z. B. anna'),
                    icon: Icons.person_outline_rounded,
                    validator: _validateUser,
                  ),
                  const SizedBox(height: 12),
                  AppTextField(
                    controller: _password,
                    label: tr('Server-Passwort'),
                    icon: Icons.password_rounded,
                    isSecret: true,
                    validator: _validatePassword,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tr(
                      'Nicht dein Master-Passwort verwenden. Ein weiteres '
                      'Gerät derselben Person verbindest du mit denselben '
                      'Server-Zugangsdaten.',
                    ),
                    style: context.text.labelSmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 16),
                  NeonButton(
                    label: tr('Verbinden'),
                    icon: Icons.cloud_sync_rounded,
                    loading: _busy,
                    onPressed: _busy ? null : _connect,
                  ),
                  if (_busy) ...[
                    const SizedBox(height: 10),
                    Text(
                      tr(
                        'Verbinde und gleiche ab … beim ersten Mal auf einem '
                        'neuen Gerät kann das bis zu 30 Sekunden dauern.',
                      ),
                      textAlign: TextAlign.center,
                      style: context.text.labelSmall?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          ],
          if (ref.watch(settingsControllerProvider.select((s) => s.syncOwner))) ...[
          SectionHeader(
            _connected
                ? tr('Server und weitere Personen')
                : tr('2. Nur für den Besitzer der Synology'),
          ),
          GlassCard(
            child: Theme(
              data: context.theme.copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                initiallyExpanded: _connected,
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                shape: const Border(),
                collapsedShape: const Border(),
                title: Text(
                  tr('Server auf der Synology einrichten'),
                  style: context.text.titleSmall,
                ),
                subtitle: Text(
                  tr('Einmalig – und wenn weitere Personen dazukommen'),
                  style: context.text.labelSmall?.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
                children: [
                  Form(
                    key: _adminForm,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          tr(
                            'Lege Benutzername und Server-Passwort für dich '
                            'fest. Die App erzeugt daraus das Projekt für den '
                            'Container Manager deiner Synology. Die '
                            'vollständige Anleitung steht in '
                            'docs/SYNOLOGY_SYNC.md im Projekt.',
                          ),
                          style: muted,
                        ),
                        const SizedBox(height: 12),
                        AppTextField(
                          controller: _adminUser,
                          label: tr('Benutzername'),
                          icon: Icons.person_outline_rounded,
                          validator: _validateUser,
                        ),
                        const SizedBox(height: 12),
                        AppTextField(
                          controller: _adminPassword,
                          label: tr('Server-Passwort'),
                          icon: Icons.password_rounded,
                          isSecret: true,
                          validator: _validatePassword,
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            icon: const Icon(
                              Icons.auto_awesome_rounded,
                              size: 18,
                            ),
                            label: Text(tr('Sicheres Passwort erzeugen')),
                            onPressed: _generatePassword,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          tr('Weitere Personen (optional)'),
                          style: context.text.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          tr(
                            'Jede Person bekommt einen eigenen Zugang und '
                            'einen getrennten Tresor. Niemand sieht die Daten '
                            'der anderen. Gib jeder Person ihren '
                            'Benutzernamen und ihr Server-Passwort. Die Liste '
                            'wird verschlüsselt auf diesem Gerät gespeichert.',
                          ),
                          style: muted,
                        ),
                        for (final extra in _extras) ...[
                          const SizedBox(height: 12),
                          _extraCard(extra),
                        ],
                        if (_extras.length < SynologySetup.maxExtraUsers)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              icon: const Icon(
                                Icons.person_add_alt_1_rounded,
                                size: 18,
                              ),
                              label: Text(tr('Person hinzufügen')),
                              onPressed: _addExtra,
                            ),
                          ),
                        const SizedBox(height: 8),
                        NeonButton.outline(
                          label: tr('Projekt für die Synology anzeigen'),
                          icon: Icons.integration_instructions_outlined,
                          onPressed: _showCompose,
                        ),
                        const SizedBox(height: 8),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          ],
        ],
      ),
    );
  }
}

/// An additional person of the sync server: user name and generated password.
class _ExtraUser {
  _ExtraUser(this.name, this.password);

  final TextEditingController name;
  final TextEditingController password;

  void dispose() {
    name.dispose();
    password.clear();
    password.dispose();
  }
}
