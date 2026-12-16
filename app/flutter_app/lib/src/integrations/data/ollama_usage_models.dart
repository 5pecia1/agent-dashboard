/// Ollama Cloud balance response models.
library;

import 'package:my_dashboard/src/integrations/data/account_period.dart';

const String kOllamaBalanceEndpoint = 'https://ollama.com/api/balance';

class OllamaConnection {
  const OllamaConnection._(this.apiKey);

  final String apiKey;

  factory OllamaConnection.parse(String value) {
    final apiKey = value.trim();
    if (apiKey.isEmpty || RegExp(r'[\r\n]').hasMatch(apiKey)) {
      throw const FormatException('ollama.invalid_key');
    }
    return OllamaConnection._(apiKey);
  }

  @override
  String toString() => 'OllamaConnection()';
}

class OllamaLegacyLimit {
  const OllamaLegacyLimit({
    required this.remainingPercent,
    required this.resetsAt,
  });

  final double remainingPercent;
  final DateTime resetsAt;
}

class OllamaBalance {
  const OllamaBalance._({
    required this.purchasedBalanceUsd,
    this.includedBalanceUsd,
    this.includedAllowanceUsd,
    this.periodFrom,
    this.periodUntil,
    this.session,
    this.weekly,
  });

  final double purchasedBalanceUsd;
  final double? includedBalanceUsd;
  final double? includedAllowanceUsd;
  final DateTime? periodFrom;
  final DateTime? periodUntil;
  final OllamaLegacyLimit? session;
  final OllamaLegacyLimit? weekly;

  bool get hasCreditPeriod =>
      includedBalanceUsd != null &&
      includedAllowanceUsd != null &&
      periodFrom != null &&
      periodUntil != null;

  bool get hasLegacyLimits => session != null && weekly != null;

  factory OllamaBalance.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('Invalid balance response');
    final included = json['included'];
    final purchased = json['purchased'];
    if (included is! Map || purchased is! Map) {
      throw const FormatException('Missing balance sections');
    }
    final purchasedBalance = _money(purchased['balance_usd']);
    if (purchasedBalance == null) {
      throw const FormatException('Invalid purchased balance');
    }

    final includedBalance = _money(included['balance_usd']);
    final allowance = _money(included['allowance_usd']);
    final period = included['period'];
    if (includedBalance != null || allowance != null || period != null) {
      if (includedBalance == null || allowance == null || period is! Map) {
        throw const FormatException('Incomplete included balance');
      }
      final from = _timestamp(period['from']);
      final until = _timestamp(period['until']);
      if (from == null || until == null || !until.isAfter(from)) {
        throw const FormatException('Invalid included period');
      }
      return OllamaBalance._(
        purchasedBalanceUsd: purchasedBalance,
        includedBalanceUsd: includedBalance,
        includedAllowanceUsd: allowance,
        periodFrom: from,
        periodUntil: until,
      );
    }

    final session = _legacyLimit(included['session']);
    final weekly = _legacyLimit(included['weekly']);
    if (session == null || weekly == null) {
      throw const FormatException('Missing included balance');
    }
    return OllamaBalance._(
      purchasedBalanceUsd: purchasedBalance,
      session: session,
      weekly: weekly,
    );
  }
}

double? _money(Object? value) =>
    value is num && value.isFinite && value >= 0 ? value.toDouble() : null;

OllamaLegacyLimit? _legacyLimit(Object? value) {
  if (value is! Map) return null;
  final remaining = value['remaining_percent'];
  final resetsAt = _timestamp(value['resets_at']);
  if (remaining is! num ||
      !remaining.isFinite ||
      remaining < 0 ||
      remaining > 100 ||
      resetsAt == null) {
    return null;
  }
  return OllamaLegacyLimit(
    remainingPercent: remaining.toDouble(),
    resetsAt: resetsAt,
  );
}

DateTime? _timestamp(Object? value) {
  return parseAccountPeriodEnd(value)?.toUtc();
}
