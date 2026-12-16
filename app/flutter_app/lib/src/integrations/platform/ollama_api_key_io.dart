import 'package:flutter/services.dart';

/// Keeps the Ollama Cloud key outside the dashboard configuration store.
///
/// The macOS Runner backs this channel with a generic-password Keychain item.
/// Callers should inject [OllamaApiKeyStore] in tests instead of calling it.
abstract interface class OllamaApiKeyStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> remove();
}

class MacosOllamaApiKeyStore implements OllamaApiKeyStore {
  const MacosOllamaApiKeyStore({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(kOllamaApiKeyChannelName);

  final MethodChannel _channel;

  @override
  Future<String?> read() => _channel.invokeMethod<String>('read');

  @override
  Future<void> write(String value) =>
      _channel.invokeMethod<void>('write', {'value': value});

  @override
  Future<void> remove() => _channel.invokeMethod<void>('remove');
}

const String kOllamaApiKeyChannelName =
    'io.github.5pecia1.mydashboard/ollama-api-key';

final OllamaApiKeyStore ollamaApiKeyStore = MacosOllamaApiKeyStore();

/// Opens Ollama's account page without exposing API-key values to the browser.
Future<void> openOllamaAccountSettings() async {
  try {
    await const MethodChannel(
      kOllamaApiKeyChannelName,
    ).invokeMethod<void>('openSettings');
  } on MissingPluginException {
    // Ollama Cloud settings are available through the macOS Runner only.
  } on PlatformException {
    // Opening an external account page must not interrupt dashboard settings.
  }
}
