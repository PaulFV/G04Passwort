import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/extensions/context_x.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_colors.dart';
import '../../../services/biometric_service.dart';
import '../application/auth_controller.dart';

/// Switches biometric unlock on/off. Must start the prompt synchronously –
/// the web app's passkey dialog needs the user's tap.
Future<void> runBiometricToggle(
  BuildContext context,
  WidgetRef ref,
  bool enabled,
) async {
  final auth = ref.read(authControllerProvider.notifier);
  var result = await auth.setBiometricEnabled(enabled);
  if (result.needsConfirmation) {
    if (!context.mounted) return auth.cancelBiometricSetup();
    result =
        await showDialog<BiometricSetup>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            icon: const Icon(
              Icons.face_retouching_natural_rounded,
              size: 40,
              color: AppColors.neonBlueLight,
            ),
            title: Text(tr('Fast fertig')),
            content: Text(
              tr('Der Passkey wurde angelegt. Bestätige jetzt einmal mit '
      'Face ID / Fingerabdruck, um das Entsperren zu aktivieren.'),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  auth.cancelBiometricSetup();
                  Navigator.pop(dialogContext);
                },
                child: Text(tr('Abbrechen')),
              ),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: () async {
                  final r = await auth.confirmBiometricSetup();
                  if (dialogContext.mounted) Navigator.pop(dialogContext, r);
                },
                child: Text(tr('Bestätigen')),
              ),
            ],
          ),
        ) ??
        const BiometricSetup.failed(null);
  }
  if (!context.mounted) return;
  if (result.ok) {
    if (enabled) {
      context.showSnack(
        kIsWeb ? tr('Face ID / Passkey aktiviert') : tr('Biometrie aktiviert'),
        icon: Icons.verified_user_rounded,
      );
    }
  } else if (result.error != null) {
    context.showError(result.error!);
  }
}

/// Wraps the app shell and, right after a new vault was created, asks once
/// whether Face ID / biometric unlock should be switched on.
class BiometricOfferHost extends ConsumerStatefulWidget {
  const BiometricOfferHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<BiometricOfferHost> createState() => _BiometricOfferHostState();
}

class _BiometricOfferHostState extends ConsumerState<BiometricOfferHost> {
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      authControllerProvider.select((s) => s.offerBiometric),
      (_, offer) {
        if (offer) _scheduleOffer();
      },
      fireImmediately: true,
    );
  }

  void _scheduleOffer() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _offer();
    });
  }

  Future<void> _offer() async {
    final auth = ref.read(authControllerProvider.notifier);
    if (_showing || !ref.read(authControllerProvider).offerBiometric) return;
    _showing = true;
    auth.consumeBiometricOffer();
    final kind = ref.read(authControllerProvider).biometricKind;
    final name = kIsWeb
        ? tr('Face ID / Fingerabdruck')
        : switch (kind) {
            BiometricKind.face => tr('Face ID'),
            BiometricKind.fingerprint => tr('Fingerabdruck'),
            _ => tr('Biometrie'),
          };
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(
          Icons.face_retouching_natural_rounded,
          size: 40,
          color: AppColors.neonBlueLight,
        ),
        title: Text(tr('{name} einschalten?', {'name': name})),
        content: Text(
          tr('Damit entsperrst du deinen Tresor künftig schneller – ohne das Master-Passwort einzutippen. Das Master-Passwort bleibt als Ersatz bestehen. Du kannst das jederzeit unter Mehr › Einstellungen ändern.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr('Später')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            // Must start synchronously from the tap: the web passkey dialog
            // only opens in direct response to a user gesture.
            onPressed: () {
              Navigator.pop(dialogContext);
              runBiometricToggle(context, ref, true);
            },
            child: Text(tr('Einschalten')),
          ),
        ],
      ),
    );
    _showing = false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
