/// Web builds do not support Ollama Cloud usage.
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
