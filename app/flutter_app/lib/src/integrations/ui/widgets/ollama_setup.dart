import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:my_dashboard/src/i18n/t.dart';
import 'package:my_dashboard/src/integrations/platform/ollama_api_key.dart';
import 'package:my_dashboard/src/integrations/state/ollama_usage_provider.dart';

bool ollamaUsageHostSupported() =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

class OllamaSetup extends ConsumerStatefulWidget {
  const OllamaSetup({super.key});

  @override
  ConsumerState<OllamaSetup> createState() => _OllamaSetupState();
}

class _OllamaSetupState extends ConsumerState<OllamaSetup> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _message;

  Future<void> _save({bool disconnect = false}) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (disconnect) {
        await ref.read(ollamaUsageControllerProvider.notifier).disconnect();
      } else {
        await ref
            .read(ollamaUsageControllerProvider.notifier)
            .connect(_key.text);
      }
      if (!mounted) return;
      setState(() {
        _key.clear();
        _message = disconnect ? 'ollama.disconnected' : 'ollama.saved';
      });
    } on FormatException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } catch (_) {
      if (mounted) setState(() => _message = 'setup.save_error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final supported = ollamaUsageHostSupported();
    final ollamaState = ref.watch(ollamaUsageControllerProvider);
    final connected = ollamaState.connection != null;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(t(ref, 'ollama.title')),
      subtitle: Text(
        t(ref, supported ? 'ollama.setup_hint' : 'ollama.macos_only'),
      ),
      children: [
        if (!supported)
          Align(
            alignment: Alignment.centerLeft,
            child: Text(t(ref, 'ollama.macos_only_body')),
          )
        else ...[
          TextField(
            key: const ValueKey('ollama-key'),
            controller: _key,
            enabled: !_busy,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: t(ref, 'ollama.key'),
              helperText: t(ref, 'ollama.key_hint'),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: _busy ? null : () => _save(),
                child: Text(
                  t(ref, connected ? 'ollama.replace' : 'ollama.connect'),
                ),
              ),
              if (connected)
                TextButton(
                  onPressed: _busy ? null : () => _save(disconnect: true),
                  child: Text(t(ref, 'ollama.disconnect')),
                ),
              TextButton(
                onPressed: _busy ? null : openOllamaAccountSettings,
                child: Text(t(ref, 'ollama.account_settings')),
              ),
            ],
          ),
        ],
        if (ollamaState.errorKey == 'ollama.keychain_error')
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(t(ref, ollamaState.errorKey!)),
          ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(t(ref, _message!)),
          ),
      ],
    );
  }
}
