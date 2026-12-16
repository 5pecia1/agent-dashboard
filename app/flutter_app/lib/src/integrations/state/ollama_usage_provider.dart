import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:my_dashboard/src/data/dashboard_api.dart';
import 'package:my_dashboard/src/integrations/data/ollama_usage_api.dart';
import 'package:my_dashboard/src/integrations/data/ollama_usage_models.dart';
import 'package:my_dashboard/src/integrations/platform/ollama_api_key.dart';

const Duration kOllamaUsagePollInterval = Duration(minutes: 1);

final ollamaUsageSupportedProvider = Provider<bool>(
  (ref) => !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS,
);
final ollamaUsageApiProvider = Provider<OllamaUsageApi>(
  (ref) => OllamaUsageApi(ref.watch(httpSendProvider)),
);
final ollamaApiKeyStoreProvider = Provider<OllamaApiKeyStore>(
  (ref) => ollamaApiKeyStore,
);

class OllamaUsageState {
  const OllamaUsageState({
    this.connection,
    this.balance,
    this.updatedAt,
    this.errorKey,
    this.loading = false,
  });

  final OllamaConnection? connection;
  final OllamaBalance? balance;
  final DateTime? updatedAt;
  final String? errorKey;
  final bool loading;
}

final ollamaUsageControllerProvider =
    NotifierProvider<OllamaUsageController, OllamaUsageState>(
      OllamaUsageController.new,
    );

class OllamaUsageController extends Notifier<OllamaUsageState> {
  Timer? _timer;
  int _generation = 0;
  int _pendingGeneration = -1;
  bool _active = true;
  bool _disposed = false;
  Future<void>? _pending;
  DateTime? _retryUntil;

  @override
  OllamaUsageState build() {
    ref.onDispose(() {
      _disposed = true;
      _generation++;
      _timer?.cancel();
    });
    if (!ref.read(ollamaUsageSupportedProvider)) {
      return const OllamaUsageState();
    }
    unawaited(load());
    return const OllamaUsageState();
  }

  /// Reads the Keychain through one injectable boundary. Setup widgets never
  /// need to read a credential themselves.
  Future<void> load() async {
    if (!ref.read(ollamaUsageSupportedProvider)) return;
    final generation = ++_generation;
    _timer?.cancel();
    try {
      final stored = await ref.read(ollamaApiKeyStoreProvider).read();
      if (_disposed || generation != _generation) return;
      if (stored == null || stored.trim().isEmpty) {
        state = const OllamaUsageState();
        return;
      }
      final connection = OllamaConnection.parse(stored);
      state = OllamaUsageState(connection: connection);
      unawaited(refresh());
    } on FormatException {
      if (!_disposed && generation == _generation) {
        state = const OllamaUsageState(errorKey: 'ollama.invalid_key');
      }
    } catch (_) {
      if (!_disposed && generation == _generation) {
        state = const OllamaUsageState(errorKey: 'ollama.keychain_error');
      }
    }
  }

  Future<void> connect(String apiKey) async {
    if (!ref.read(ollamaUsageSupportedProvider)) {
      state = const OllamaUsageState(errorKey: 'ollama.macos_only');
      return;
    }
    final connection = OllamaConnection.parse(apiKey);
    await ref.read(ollamaApiKeyStoreProvider).write(connection.apiKey);
    _configure(connection);
  }

  Future<void> disconnect() async {
    if (!ref.read(ollamaUsageSupportedProvider)) return;
    await ref.read(ollamaApiKeyStoreProvider).remove();
    _configure(null);
  }

  void _configure(OllamaConnection? connection) {
    if (!ref.read(ollamaUsageSupportedProvider)) return;
    _generation++;
    _retryUntil = null;
    _timer?.cancel();
    state = OllamaUsageState(connection: connection);
    if (connection != null) unawaited(refresh());
  }

  void setActive(bool active) {
    if (_active == active) return;
    _active = active;
    _timer?.cancel();
    if (active &&
        state.connection != null &&
        state.errorKey != 'ollama.unauthorized') {
      unawaited(refresh());
    }
  }

  Future<void> refresh() {
    if (_disposed ||
        !ref.read(ollamaUsageSupportedProvider) ||
        state.connection == null) {
      return Future<void>.value();
    }
    if (_pending != null && _pendingGeneration == _generation) return _pending!;
    _timer?.cancel();
    final now = DateTime.now();
    if (_retryUntil != null && now.isBefore(_retryUntil!)) {
      if (_active) _timer = Timer(_retryUntil!.difference(now), refresh);
      return Future<void>.value();
    }
    final generation = _generation;
    final connection = state.connection!;
    final previous = state;
    _pendingGeneration = generation;
    state = OllamaUsageState(
      connection: connection,
      balance: previous.balance,
      updatedAt: previous.updatedAt,
      errorKey: previous.errorKey,
      loading: true,
    );
    final pending = _fetch(connection, generation, previous);
    _pending = pending;
    return pending;
  }

  Future<void> _fetch(
    OllamaConnection connection,
    int generation,
    OllamaUsageState previous,
  ) async {
    Duration delay = kOllamaUsagePollInterval;
    var blockPolling = false;
    try {
      final balance = await ref
          .read(ollamaUsageApiProvider)
          .balance(connection);
      if (_disposed || generation != _generation) return;
      state = OllamaUsageState(
        connection: connection,
        balance: balance,
        updatedAt: DateTime.now(),
      );
    } catch (error) {
      if (_disposed || generation != _generation) return;
      final failure = error is OllamaUsageFailure
          ? error
          : const OllamaUsageFailure('ollama.network_error');
      blockPolling = failure.labelKey == 'ollama.unauthorized';
      if (failure.retryAfter != null && failure.retryAfter! > Duration.zero) {
        _retryUntil = DateTime.now().add(failure.retryAfter!);
        delay = failure.retryAfter!;
      } else {
        _retryUntil = null;
      }
      state = OllamaUsageState(
        connection: connection,
        balance: previous.balance,
        updatedAt: previous.updatedAt,
        errorKey: failure.labelKey,
      );
    } finally {
      if (_pendingGeneration == generation) {
        _pending = null;
        _pendingGeneration = -1;
      }
      if (!_disposed && generation == _generation && _active && !blockPolling) {
        _timer = Timer(delay, refresh);
      }
    }
  }
}
