/// Same contract as the macOS Keychain store.
///
/// Ollama API keys are intentionally unavailable to the web build because the
/// browser cannot securely retain them and Ollama does not allow dashboard CORS.
abstract interface class OllamaApiKeyStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> remove();
}

class UnsupportedOllamaApiKeyStore implements OllamaApiKeyStore {
  const UnsupportedOllamaApiKeyStore();

  Never _unsupported() => throw UnsupportedError('Ollama Cloud is macOS-only');

  @override
  Future<String?> read() async => _unsupported();

  @override
  Future<void> write(String value) async => _unsupported();

  @override
  Future<void> remove() async => _unsupported();
}

const String kOllamaApiKeyChannelName =
    'io.github.5pecia1.mydashboard/ollama-api-key';

final OllamaApiKeyStore ollamaApiKeyStore = UnsupportedOllamaApiKeyStore();

Future<void> openOllamaAccountSettings() async {}
