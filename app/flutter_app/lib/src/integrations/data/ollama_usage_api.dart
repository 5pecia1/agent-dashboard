import 'dart:async';
import 'dart:convert';

import 'package:my_dashboard/src/data/dashboard_api.dart';
import 'package:my_dashboard/src/integrations/data/ollama_usage_models.dart';

const Duration kOllamaUsageTimeout = Duration(seconds: 10);

class OllamaUsageFailure implements Exception {
  const OllamaUsageFailure(this.labelKey, {this.statusCode, this.retryAfter});

  final String labelKey;
  final int? statusCode;
  final Duration? retryAfter;

  @override
  String toString() => labelKey;
}

class OllamaUsageApi {
  const OllamaUsageApi(this.send, {this.timeout = kOllamaUsageTimeout});

  final HttpSendFn send;
  final Duration timeout;

  Future<OllamaBalance> balance(OllamaConnection connection) async {
    try {
      final response = await send(
        ApiRequest(
          method: 'GET',
          url: Uri.parse(kOllamaBalanceEndpoint),
          headers: {'Authorization': 'Bearer ${connection.apiKey}'},
          followRedirects: false,
        ),
      ).timeout(timeout);
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const OllamaUsageFailure('ollama.unauthorized');
      }
      if (response.statusCode == 429) {
        throw OllamaUsageFailure(
          'ollama.rate_limited',
          statusCode: response.statusCode,
          retryAfter: _retryAfter(response.headers),
        );
      }
      if (!response.isSuccess) {
        throw OllamaUsageFailure(
          'ollama.server_error',
          statusCode: response.statusCode,
        );
      }
      return OllamaBalance.fromJson(jsonDecode(response.body));
    } on OllamaUsageFailure {
      rethrow;
    } on TimeoutException {
      throw const OllamaUsageFailure('ollama.timeout');
    } on FormatException {
      throw const OllamaUsageFailure('ollama.invalid_response');
    } catch (_) {
      throw const OllamaUsageFailure('ollama.network_error');
    }
  }

  static Duration? _retryAfter(Map<String, String> headers) {
    String? value;
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'retry-after') value = entry.value;
    }
    final seconds = int.tryParse(value?.trim() ?? '');
    return seconds == null || seconds < 0 ? null : Duration(seconds: seconds);
  }
}
