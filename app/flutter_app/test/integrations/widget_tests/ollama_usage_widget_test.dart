import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_dashboard/src/i18n/t.dart';
import 'package:my_dashboard/src/integrations/data/ollama_usage_models.dart';
import 'package:my_dashboard/src/integrations/state/ollama_usage_provider.dart';
import 'package:my_dashboard/src/integrations/ui/widgets/ollama_quota_panel.dart';
import 'package:my_dashboard/src/integrations/ui/widgets/ollama_setup.dart';
import 'package:my_dashboard/src/theme/app_tokens.dart';

void main() {
  testWidgets('월간 포함 및 구매 크레딧과 리셋을 표시한다', (tester) async {
    await _pump(
      tester,
      OllamaUsageState(
        connection: OllamaConnection.parse('private-key'),
        balance: OllamaBalance.fromJson({
          'included': {
            'balance_usd': 72.5,
            'allowance_usd': 100,
            'period': {
              'from': '2026-09-15T09:30:00Z',
              'until': '2099-10-15T09:30:00Z',
            },
          },
          'purchased': {'balance_usd': 0},
        }),
      ),
    );
    expect(find.text('ollama.title'), findsOneWidget);
    expect(find.text('ollama.balance \$72.50'), findsOneWidget);
    expect(find.text('ollama.balance \$0.00'), findsOneWidget);
    expect(find.textContaining('ollama.period_started'), findsOneWidget);
    expect(find.textContaining('ollama.reset_days'), findsOneWidget);
  });

  testWidgets('legacy 세션과 주간 잔여율을 표시한다', (tester) async {
    await _pump(
      tester,
      OllamaUsageState(
        connection: OllamaConnection.parse('private-key'),
        balance: OllamaBalance.fromJson({
          'included': {
            'session': {
              'remaining_percent': 75,
              'resets_at': '2099-10-01T07:00:00Z',
            },
            'weekly': {
              'remaining_percent': 40,
              'resets_at': '2099-10-05T00:00:00Z',
            },
          },
          'purchased': {'balance_usd': 25},
        }),
      ),
    );
    expect(find.text('ollama.percent 75'), findsOneWidget);
    expect(find.text('ollama.percent 40'), findsOneWidget);
    expect(find.text('ollama.balance \$25.00'), findsOneWidget);
  });

  testWidgets('Ollama 설정은 지원 플랫폼 상태를 따른다', (tester) async {
    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      await _pumpSetup(tester);
      expect(find.text('ollama.macos_only'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await _pumpSetup(tester);
      await tester.tap(find.text('ollama.title'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ollama-key')), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

Future<void> _pump(WidgetTester tester, OllamaUsageState state) =>
    tester.pumpWidget(
      ProviderScope(
        overrides: [
          i18nTranslateOverride.overrideWithValue((key, locale) => key),
          i18nTranslateArgsOverride.overrideWithValue(
            (key, locale, names, values) => '$key ${values.join(' ')}',
          ),
          ollamaUsageControllerProvider.overrideWith(() => _FixedOllama(state)),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: OllamaQuotaPanel()),
        ),
      ),
    );

class _FixedOllama extends OllamaUsageController {
  _FixedOllama(this.initial);
  final OllamaUsageState initial;

  @override
  OllamaUsageState build() => initial;

  @override
  void setActive(bool active) {}
}

Future<void> _pumpSetup(WidgetTester tester) =>
    tester.pumpWidget(
      ProviderScope(
        overrides: [
          i18nTranslateOverride.overrideWithValue((key, locale) => key),
          i18nTranslateArgsOverride.overrideWithValue(
            (key, locale, names, values) => '$key ${values.join(' ')}',
          ),
          ollamaUsageControllerProvider.overrideWith(
            () => _FixedOllama(const OllamaUsageState()),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: OllamaSetup())),
      ),
    );
