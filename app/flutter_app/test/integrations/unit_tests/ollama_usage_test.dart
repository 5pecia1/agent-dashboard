import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_dashboard/src/data/dashboard_api.dart';
import 'package:my_dashboard/src/integrations/data/ollama_usage_api.dart';
import 'package:my_dashboard/src/integrations/data/ollama_usage_models.dart';
import 'package:my_dashboard/src/integrations/platform/ollama_api_key.dart';
import 'package:my_dashboard/src/integrations/state/ollama_usage_provider.dart';

const _key = 'test-key';

Map<String, Object> creditFixture() => {
  'included': {
    'balance_usd': 72.5,
    'allowance_usd': 100,
    'period': {'from': '2026-09-15T09:30:00Z', 'until': '2026-10-15T09:30:00Z'},
  },
  'purchased': {'balance_usd': 25},
};

class _KeyStore implements OllamaApiKeyStore {
  String? value;
  int reads = 0;
  @override
  Future<String?> read() async {
    reads++;
    return value;
  }

  @override
  Future<void> remove() async => value = null;

  @override
  Future<void> write(String value) async => this.value = value;
}

void main() {
  test(
    'current credit balance keeps the included period and purchased balance',
    () {
      final balance = OllamaBalance.fromJson(creditFixture());
      expect(balance.includedBalanceUsd, 72.5);
      expect(balance.includedAllowanceUsd, 100);
      expect(balance.purchasedBalanceUsd, 25);
      expect(balance.periodFrom, DateTime.utc(2026, 9, 15, 9, 30));
      expect(balance.periodUntil, DateTime.utc(2026, 10, 15, 9, 30));
      expect(balance.hasCreditPeriod, isTrue);
      expect(balance.hasLegacyLimits, isFalse);
    },
  );

  test('legacy balance keeps both reset windows including zero remaining', () {
    final balance = OllamaBalance.fromJson({
      'included': {
        'session': {
          'remaining_percent': 0,
          'resets_at': '2026-10-01T07:00:00Z',
        },
        'weekly': {
          'remaining_percent': 40,
          'resets_at': '2026-10-05T00:00:00Z',
        },
      },
      'purchased': {'balance_usd': 0},
    });
    expect(balance.session?.remainingPercent, 0);
    expect(balance.weekly?.remainingPercent, 40);
    expect(balance.weekly?.resetsAt, DateTime.utc(2026, 10, 5));
    expect(balance.hasLegacyLimits, isTrue);
  });

  test(
    'rejects malformed money, periods, partial and timezone-free responses',
    () {
      for (final fixture in [
        {
          'included': creditFixture()['included'],
          'purchased': {'balance_usd': -1},
        },
        {
          'included': {
            'balance_usd': 1,
            'allowance_usd': 2,
            'period': {
              'from': '2026-10-01T00:00:00Z',
              'until': '2026-10-01T00:00:00Z',
            },
          },
          'purchased': {'balance_usd': 0},
        },
        {
          'included': {
            'session': {
              'remaining_percent': 1,
              'resets_at': '2026-02-30T07:00:00Z',
            },
            'weekly': {
              'remaining_percent': 1,
              'resets_at': '2026-10-05T00:00:00Z',
            },
          },
          'purchased': {'balance_usd': 0},
        },
        {
          'included': {
            'session': {
              'remaining_percent': 1,
              'resets_at': '2026-10-01T07:00:00',
            },
            'weekly': {
              'remaining_percent': 1,
              'resets_at': '2026-10-05T00:00:00Z',
            },
          },
          'purchased': {'balance_usd': 0},
        },
      ]) {
        expect(() => OllamaBalance.fromJson(fixture), throwsFormatException);
      }
    },
  );

  test(
    'connection rejects blank and multiline keys without rendering a key',
    () {
      expect(() => OllamaConnection.parse(''), throwsFormatException);
      expect(() => OllamaConnection.parse('a\nb'), throwsFormatException);
      expect(OllamaConnection.parse(_key).toString(), isNot(contains(_key)));
    },
  );

  test(
    'requests the fixed balance endpoint with Bearer auth and no redirects',
    () async {
      final requests = <ApiRequest>[];
      final api = OllamaUsageApi((request) async {
        requests.add(request);
        return ApiResponse(statusCode: 200, body: jsonEncode(creditFixture()));
      });
      await api.balance(OllamaConnection.parse(_key));
      expect(requests.single.method, 'GET');
      expect(requests.single.url.toString(), kOllamaBalanceEndpoint);
      expect(requests.single.headers, {'Authorization': 'Bearer $_key'});
      expect(requests.single.followRedirects, isFalse);
    },
  );

  test(
    'classifies authentication, rate limits, and malformed success responses',
    () async {
      Future<OllamaUsageFailure> failure(ApiResponse response) async {
        final api = OllamaUsageApi((_) async => response);
        try {
          await api.balance(OllamaConnection.parse(_key));
          throw StateError('Expected failure');
        } on OllamaUsageFailure catch (error) {
          return error;
        }
      }

      expect(
        (await failure(const ApiResponse(statusCode: 401))).labelKey,
        'ollama.unauthorized',
      );
      final rateLimit = await failure(
        const ApiResponse(statusCode: 429, headers: {'Retry-After': '17'}),
      );
      expect(rateLimit.labelKey, 'ollama.rate_limited');
      expect(rateLimit.retryAfter, const Duration(seconds: 17));
      expect(
        (await failure(
          const ApiResponse(statusCode: 200, body: '{}'),
        )).labelKey,
        'ollama.invalid_response',
      );
    },
  );

  test(
    'controller clears an obsolete in-flight response after disconnect',
    () async {
      final response = Completer<ApiResponse>();
      final requestStarted = Completer<void>();
      final store = _KeyStore()..value = _key;
      final container = ProviderContainer(
        overrides: [
          ollamaUsageSupportedProvider.overrideWithValue(true),
          ollamaApiKeyStoreProvider.overrideWithValue(store),
          httpSendProvider.overrideWithValue((_) {
            requestStarted.complete();
            return response.future;
          }),
        ],
      );
      addTearDown(container.dispose);
      final controller = container.read(ollamaUsageControllerProvider.notifier);
      await requestStarted.future;
      final refresh = controller.refresh();
      await controller.disconnect();
      response.complete(
        ApiResponse(statusCode: 200, body: jsonEncode(creditFixture())),
      );
      await refresh;
      final state = container.read(ollamaUsageControllerProvider);
      expect(state.connection, isNull);
      expect(state.balance, isNull);
      expect(state.updatedAt, isNull);
    },
  );

  test('controller is the single Keychain reader and writer', () async {
    final store = _KeyStore();
    final container = ProviderContainer(
      overrides: [
        ollamaUsageSupportedProvider.overrideWithValue(true),
        ollamaApiKeyStoreProvider.overrideWithValue(store),
        httpSendProvider.overrideWithValue(
          (_) async =>
              ApiResponse(statusCode: 200, body: jsonEncode(creditFixture())),
        ),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(ollamaUsageControllerProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    expect(store.reads, 1);
    await controller.connect(_key);
    expect(store.value, _key);
    expect(container.read(ollamaUsageControllerProvider).connection, isNotNull);
    await controller.disconnect();
    expect(store.value, isNull);
    expect(container.read(ollamaUsageControllerProvider).connection, isNull);
  });

  test('unsupported hosts never touch the injected Keychain store', () async {
    final store = _KeyStore()..value = _key;
    final container = ProviderContainer(
      overrides: [
        ollamaUsageSupportedProvider.overrideWithValue(false),
        ollamaApiKeyStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(ollamaUsageControllerProvider).connection, isNull);
    await Future<void>.delayed(Duration.zero);
    expect(store.reads, 0);
  });
}
