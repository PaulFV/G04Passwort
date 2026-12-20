import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../app/routes.dart';
import '../../../core/di/providers.dart';
import '../../../core/extensions/context_x.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_colors.dart';
import '../../../widgets/common.dart';
import '../../../widgets/feature_icon.dart';
import '../../../widgets/g04_scaffold.dart';
import '../../../widgets/glass_card.dart';
import '../../../widgets/neon_button.dart';
import '../../settings/application/settings_controller.dart';
import '../application/sync_controller.dart';

/// Cloud-Synchronisation (design screen 13).
///
/// Zero knowledge: only encrypted data leaves the device. Working provider:
/// own server via WebDAV (e.g. Synology); the big clouds are prepared.
class CloudSyncScreen extends ConsumerWidget {
  const CloudSyncScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncControllerProvider);
    final providers = ref.watch(cloudSyncProvidersProvider);
    final owner = ref.watch(
      settingsControllerProvider.select((s) => s.syncOwner),
    );

    return G04Scaffold(
      title: tr('Cloud-Synchronisation'),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          GlassCard(
            child: Column(
              children: [
                const FeatureIconImage(FeatureIcon.cloud, size: 84),
                const SizedBox(height: 10),
                Text(
                  tr('Automatisch synchronisieren'),
                  style: context.text.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  tr(
                    'Deine Daten auf allen Geräten – Ende-zu-Ende verschlüsselt. '
                    'Der Server sieht nur verschlüsselte Daten.',
                  ),
                  textAlign: TextAlign.center,
                  style: context.text.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (sync.configured)
            _StatusCard(sync: sync, owner: owner)
          else ...[
            SectionHeader(tr('Anbieter')),
            for (final p in providers)
              GlassTile(
                icon: p.icon,
                title: p.name,
                subtitle: p.isAvailable
                    ? tr('Eigener Server, z. B. deine Synology – auch unterwegs')
                    : tr('In Vorbereitung'),
                onTap: p.isAvailable
                    ? () => context.push(Routes.syncSetup)
                    : null,
              ),
          ],
          GlassTile(
            icon: Icons.admin_panel_settings_outlined,
            title: tr('Ich bin der Besitzer der Synology'),
            subtitle: tr(
              'Zeigt die Server-Einrichtung und die Einladungen für weitere '
              'Personen. Nur nötig, wenn du den Server verwaltest.',
            ),
            trailing: Switch(
              value: owner,
              onChanged: ref
                  .read(settingsControllerProvider.notifier)
                  .setSyncOwner,
            ),
          ),
          SectionHeader(tr('So funktioniert es')),
          GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in [
                  tr(
                    'Einträge, Ordner und Anhänge werden auf dem Gerät mit '
                    'AES-256-GCM verschlüsselt, bevor sie den Server erreichen.',
                  ),
                  tr(
                    'Abgleich beim Entsperren, kurz nach jeder Änderung, alle '
                    '5 Minuten und beim Zurückkehren in die App.',
                  ),
                  tr(
                    'Wurde ein Eintrag auf zwei Geräten geändert, gewinnt die '
                    'neuere Änderung. Gelöschte Einträge verschwinden überall.',
                  ),
                  tr(
                    'Ein neues Gerät verbindest du einmalig mit dem '
                    'Master-Passwort deines Tresors.',
                  ),
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 2, right: 10),
                          child: Icon(
                            Icons.check_circle_outline_rounded,
                            size: 18,
                            color: AppColors.neonBlueLight,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            line,
                            style: context.text.bodySmall?.copyWith(
                              height: 1.45,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusCard extends ConsumerWidget {
  const _StatusCard({required this.sync, required this.owner});

  final SyncState sync;
  final bool owner;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final last = sync.lastSync;
    final ok = sync.error == null;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: GlassCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  ok ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                  color: ok ? AppColors.success : AppColors.danger,
                  size: 30,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Verbunden mit {host}', {'host': sync.host ?? ''}),
                        style: context.text.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        last == null
                            ? tr('Noch nicht synchronisiert')
                            : tr('Zuletzt synchronisiert: {time}', {
                                'time': DateFormat.yMd(
                                  L10n.intlLocale,
                                ).add_Hm().format(last),
                              }),
                        style: context.text.bodySmall?.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (!ok) ...[
              const SizedBox(height: 10),
              Text(
                sync.error!,
                style: context.text.bodySmall?.copyWith(
                  color: AppColors.danger,
                ),
              ),
            ],
            const SizedBox(height: 16),
            NeonButton(
              label: tr('Jetzt synchronisieren'),
              icon: Icons.sync_rounded,
              loading: sync.syncing,
              onPressed: () async {
                final error = await ref
                    .read(syncControllerProvider.notifier)
                    .syncNow();
                if (!context.mounted) return;
                if (error == null) {
                  context.showSnack(
                    tr('Synchronisation erfolgreich'),
                    icon: Icons.cloud_done_rounded,
                  );
                } else {
                  context.showError(error);
                }
              },
            ),
            const SizedBox(height: 8),
            if (owner)
              TextButton.icon(
                icon: const Icon(Icons.person_add_alt_1_rounded),
                label: Text(tr('Weitere Personen einladen')),
                onPressed: () => context.push(Routes.syncSetup),
              ),
            TextButton.icon(
              icon: const Icon(Icons.link_off_rounded),
              label: Text(tr('Synchronisation beenden')),
              onPressed: () async {
                final yes = await context.confirm(
                  title: tr('Synchronisation beenden?'),
                  message: tr(
                    'Dieses Gerät gleicht dann nicht mehr ab. Deine Einträge '
                    'bleiben hier und auf dem Server erhalten.',
                  ),
                  confirmLabel: tr('Beenden'),
                );
                if (yes) {
                  await ref.read(syncControllerProvider.notifier).disconnect();
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}
