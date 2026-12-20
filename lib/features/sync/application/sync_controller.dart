import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/errors/vault_exceptions.dart';
import '../../../core/l10n/l10n.dart';
import '../../../services/sync/sync_engine.dart';
import '../../../services/sync/sync_transport.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/application/auto_lock_controller.dart';
import '../../settings/application/settings_controller.dart';

/// What the UI shows about the synchronisation.
@immutable
class SyncState {
  const SyncState({
    this.configured = false,
    this.syncing = false,
    this.host,
    this.lastSync,
    this.error,
  });

  final bool configured;
  final bool syncing;
  final String? host;
  final DateTime? lastSync;

  /// Message of the last failed run (cleared by the next success).
  final String? error;

  SyncState copyWith({
    bool? configured,
    bool? syncing,
    String? host,
    DateTime? lastSync,
    String? error,
    bool clearError = false,
  }) => SyncState(
    configured: configured ?? this.configured,
    syncing: syncing ?? this.syncing,
    host: host ?? this.host,
    lastSync: lastSync ?? this.lastSync,
    error: clearError ? null : (error ?? this.error),
  );
}

/// Runs the synchronisation automatically while the vault is unlocked:
/// right after unlocking, a few seconds after every change, every five
/// minutes and when the app comes back to the foreground.
class SyncController extends Notifier<SyncState> {
  static const _debounce = Duration(seconds: 4);
  static const _interval = Duration(minutes: 5);

  Timer? _debounceTimer;
  Timer? _periodic;
  final _subscriptions = <StreamSubscription<Object?>>[];
  AppLifecycleListener? _lifecycle;
  Future<String?>? _running;
  DateTime _quietUntil = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  SyncState build() {
    ref.listen(
      authControllerProvider.select((s) => s.status),
      (previous, next) {
        if (next == AuthStatus.unlocked) {
          unawaited(_start());
        } else if (previous == AuthStatus.unlocked) {
          _stop();
          state = const SyncState();
        }
      },
      fireImmediately: true,
    );
    ref.onDispose(_stop);
    return const SyncState();
  }

  SyncEngine get _engine => ref.read(syncEngineProvider);

  SyncTransport _transport(SyncConfig c) =>
      ref.read(syncTransportFactoryProvider)(c.url, c.username, c.password);

  Future<void> _start() async {
    final config = await _engine.loadConfig();
    if (config == null) return;
    state = SyncState(
      configured: true,
      host: config.host,
      lastSync: config.lastSync,
    );
    _listen();
    await syncNow();
  }

  void _listen() {
    _stop();
    final vault = ref.read(vaultRepositoryProvider);
    void changed(Object? _) {
      if (_running != null || DateTime.now().isBefore(_quietUntil)) return;
      _debounceTimer?.cancel();
      _debounceTimer = Timer(_debounce, () => unawaited(syncNow()));
    }

    // skip(1): the streams emit the current state right away.
    _subscriptions
      ..add(vault.watchItems().skip(1).listen(changed))
      ..add(vault.watchFolders().skip(1).listen(changed));
    _periodic = Timer.periodic(_interval, (_) => unawaited(syncNow()));
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(syncNow()));
  }

  void _stop() {
    _debounceTimer?.cancel();
    _periodic?.cancel();
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    _subscriptions.clear();
    _lifecycle?.dispose();
    _lifecycle = null;
  }

  /// Runs a synchronisation now. Returns an error message or `null`.
  Future<String?> syncNow() {
    return _running ??= _sync().whenComplete(() => _running = null);
  }

  Future<String?> _sync() async {
    if (!ref.read(authRepositoryProvider).isUnlocked) return null;
    final config = await _engine.loadConfig();
    if (config == null) return null;
    state = state.copyWith(syncing: true, configured: true, host: config.host);
    try {
      await ref
          .read(autoLockControllerProvider.notifier)
          .keepUnlocked(() => _engine.sync(_transport(config), config));
      _quietUntil = DateTime.now().add(const Duration(seconds: 2));
      state = state.copyWith(
        syncing: false,
        lastSync: DateTime.now(),
        clearError: true,
      );
      return null;
    } on Object catch (e) {
      final message = _message(e);
      debugPrint('Sync failed: $e');
      state = state.copyWith(syncing: false, error: message);
      return message;
    }
  }

  /// Sets up the synchronisation on this device (see [SyncEngine.connect]).
  Future<SyncResult> connect({
    required String url,
    required String username,
    required String password,
    String? masterPassword,
  }) async {
    final normalized = WebDavTransport.normalizeUrl(url).toString();
    final transport = ref.read(syncTransportFactoryProvider)(
      normalized,
      username,
      password,
    );
    final result = await ref
        .read(autoLockControllerProvider.notifier)
        .keepUnlocked(
          () => _engine.connect(
            transport,
            url: normalized,
            username: username,
            password: password,
            masterPassword: masterPassword,
          ),
        );
    await ref
        .read(settingsControllerProvider.notifier)
        .setSyncProvider('webdav', true);
    final config = await _engine.loadConfig();
    _quietUntil = DateTime.now().add(const Duration(seconds: 2));
    state = SyncState(
      configured: true,
      host: config?.host,
      lastSync: config?.lastSync,
    );
    _listen();
    return result;
  }

  /// Address of the connected server (null when not connected).
  Future<String?> serverUrl() async => (await _engine.loadConfig())?.url;

  /// Server login of this device (null when not connected).
  Future<({String username, String password})?> ownLogin() async {
    final c = await _engine.loadConfig();
    return c == null ? null : (username: c.username, password: c.password);
  }

  /// Persons the owner invited, kept encrypted on this device.
  Future<List<({String name, String password})>> loadPeople() =>
      _engine.loadPeople();

  Future<void> savePeople(List<({String name, String password})> people) =>
      _engine.savePeople(people);

  /// Stops the synchronisation on this device (server data is kept).
  Future<void> disconnect() async {
    _stop();
    await _engine.disconnect();
    await ref
        .read(settingsControllerProvider.notifier)
        .setSyncProvider('webdav', false);
    state = const SyncState();
  }

  static String _message(Object e) => switch (e) {
    SyncException() => e.message,
    VaultException() => e.message,
    _ => tr('Synchronisation fehlgeschlagen'),
  };
}

final syncControllerProvider = NotifierProvider<SyncController, SyncState>(
  SyncController.new,
);
