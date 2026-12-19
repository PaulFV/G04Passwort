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
import '../application/sync_controller.dart';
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
  final _form = GlobalKey<FormState>();
  final _url = TextEditingController();
  final _user = TextEditingController(text: 'g04sync');
  final _password = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _password.clear();
    _password.dispose();
    super.dispose();
  }

  String? _validateUser(String? v) => SynologySetup.validUser.hasMatch(v ?? '')
      ? null
      : tr('3–32 Zeichen: Buchstaben, Ziffern, Punkt, Minus, Unterstrich');

  String? _validatePassword(String? v) =>
      (v ?? '').length < 12 ? tr('Mindestens 12 Zeichen') : null;

  /// 24 random letters and digits (≈ 143 bit) – easy to paste, no
  /// characters that need escaping in the server configuration.
  void _generatePassword() {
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
    _password.text = out.toString();
    setState(() {});
  }

  Future<void> _showCompose() async {
    if (_validateUser(_user.text) != null ||
        _validatePassword(_password.text) != null) {
      _form.currentState?.validate();
      return;
    }
    final compose = SynologySetup.compose(
      username: _user.text.trim(),
      password: _password.text,
    );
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

  @override
  Widget build(BuildContext context) {
    return G04Scaffold(
      title: tr('Synology verbinden'),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            SectionHeader(tr('1. Einmalig: Server auf der Synology')),
            GlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tr(
                      'Lege Benutzername und Server-Passwort fest. Die App '
                      'erzeugt daraus das Projekt für den Container Manager '
                      'deiner Synology. Die vollständige Anleitung steht in '
                      'docs/SYNOLOGY_SYNC.md im Projekt.',
                    ),
                    style: context.text.bodySmall?.copyWith(
                      height: 1.45,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  NeonButton.outline(
                    label: tr('Projekt für die Synology anzeigen'),
                    icon: Icons.integration_instructions_outlined,
                    onPressed: _showCompose,
                  ),
                ],
              ),
            ),
            SectionHeader(tr('2. Dieses Gerät verbinden')),
            GlassCard(
              child: Column(
                children: [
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
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                      label: Text(tr('Sicheres Passwort erzeugen')),
                      onPressed: _generatePassword,
                    ),
                  ),
                  Text(
                    tr(
                      'Nicht dein Master-Passwort verwenden. Auf jedem Gerät '
                      'dieselben Server-Zugangsdaten eingeben.',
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
          ],
        ),
      ),
    );
  }
}
