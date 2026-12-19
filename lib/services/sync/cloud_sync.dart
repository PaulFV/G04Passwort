import 'package:flutter/material.dart';

import '../../core/l10n/l10n.dart';

/// A place the encrypted vault can be synchronised through.
///
/// The synchronisation itself is done by `SyncEngine` over a
/// `SyncTransport`. To add a cloud: implement `SyncTransport` for its file
/// API (OAuth + upload/download), mark it [isAvailable] and offer its
/// set-up in the sync screen.
abstract interface class CloudSyncProvider {
  String get id;
  String get name;
  IconData get icon;

  /// Whether it can be used already.
  bool get isAvailable;
}

class _Provider implements CloudSyncProvider {
  const _Provider(this.id, this._name, this.icon, {this.isAvailable = false});

  @override
  final String id;
  final String _name;
  @override
  final IconData icon;
  @override
  final bool isAvailable;

  @override
  String get name => tr(_name);
}

/// Known providers. Own server via WebDAV (e.g. Synology) works; the big
/// clouds are prepared.
const List<CloudSyncProvider> kCloudSyncProviders = [
  _Provider(
    'webdav',
    'Synology / WebDAV',
    Icons.dns_rounded,
    isAvailable: true,
  ),
  _Provider('google_drive', 'Google Drive', Icons.add_to_drive_rounded),
  _Provider('onedrive', 'OneDrive', Icons.cloud_queue_rounded),
  _Provider('icloud', 'iCloud', Icons.cloud_rounded),
];
