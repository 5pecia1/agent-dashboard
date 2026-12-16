import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:my_dashboard/src/i18n/t.dart';
import 'package:my_dashboard/src/integrations/data/ollama_usage_models.dart';
import 'package:my_dashboard/src/integrations/state/ollama_usage_provider.dart';
import 'package:my_dashboard/src/integrations/ui/widgets/quota_widgets.dart';
import 'package:my_dashboard/src/theme/app_tokens.dart';

const double kOllamaMetricWidth = 136;

/// Ollama Cloud의 월간 포함 크레딧 또는 legacy 세션·주간 한도를 표시한다.
class OllamaQuotaPanel extends ConsumerStatefulWidget {
  const OllamaQuotaPanel({super.key});

  @override
  ConsumerState<OllamaQuotaPanel> createState() => _OllamaQuotaPanelState();
}

class _OllamaQuotaPanelState extends ConsumerState<OllamaQuotaPanel>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _setActivity(WidgetsBinding.instance.lifecycleState);
    });
  }

  void _setActivity(AppLifecycleState? value) => ref
      .read(ollamaUsageControllerProvider.notifier)
      .setActive(
        value == null ||
            value == AppLifecycleState.resumed ||
            value == AppLifecycleState.inactive,
      );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _setActivity(state);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ollamaUsageControllerProvider);
    if (state.connection == null) return const SizedBox.shrink();
    final balance = state.balance;
    final tokens = context.tokens;
    return Card(
      margin: const EdgeInsets.fromLTRB(
        kUsagePanelHorizontalMargin,
        12,
        kUsagePanelHorizontalMargin,
        4,
      ),
      color: tokens.surface,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  t(ref, 'ollama.title'),
                  style: TextStyle(
                    color: tokens.fg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (state.updatedAt != null)
                  Text(
                    t(ref, 'ollama.updated', {
                      'time': MaterialLocalizations.of(context).formatTimeOfDay(
                        TimeOfDay.fromDateTime(state.updatedAt!),
                        alwaysUse24HourFormat: true,
                      ),
                    }),
                    style: TextStyle(color: tokens.fg2, fontSize: 11),
                  ),
              ],
            ),
            if (state.loading && balance == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(t(ref, 'ollama.loading')),
              ),
            if (state.errorKey != null && balance == null)
              Text(
                t(ref, state.errorKey!),
                style: TextStyle(color: tokens.warn),
              ),
            if (state.errorKey != null && balance != null)
              Text(
                t(ref, 'ollama.stale'),
                style: TextStyle(color: tokens.warn, fontSize: 11),
              ),
            if (balance != null) _OllamaBalanceBody(balance: balance),
          ],
        ),
      ),
    );
  }
}

class _OllamaBalanceBody extends ConsumerWidget {
  const _OllamaBalanceBody({required this.balance});

  final OllamaBalance balance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final monthly = balance.includedBalanceUsd != null;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        children: [
          if (monthly)
            _CreditMetric(
              label: t(ref, 'ollama.included'),
              remaining: balance.includedBalanceUsd!,
              allowance: balance.includedAllowanceUsd,
              periodFrom: balance.periodFrom,
              resetAt: balance.periodUntil,
            ),
          _CreditMetric(
            label: t(ref, 'ollama.purchased'),
            remaining: balance.purchasedBalanceUsd,
          ),
          if (balance.session != null)
            _LegacyMetric(
              label: t(ref, 'ollama.session'),
              limit: balance.session!,
            ),
          if (balance.weekly != null)
            _LegacyMetric(
              label: t(ref, 'ollama.weekly'),
              limit: balance.weekly!,
            ),
        ],
      ),
    );
  }
}

class _CreditMetric extends ConsumerWidget {
  const _CreditMetric({
    required this.label,
    required this.remaining,
    this.allowance,
    this.periodFrom,
    this.resetAt,
  });

  final String label;
  final double remaining;
  final double? allowance;
  final DateTime? periodFrom;
  final DateTime? resetAt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ratio = allowance != null && allowance! > 0
        ? (1 - remaining / allowance!).clamp(0, 1).toDouble()
        : null;
    return SizedBox(
      width: kOllamaMetricWidth * 1.15,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(color: context.tokens.fg2, fontSize: 12),
          ),
          const SizedBox(height: 3),
          Text(
            t(ref, 'ollama.balance', {'amount': _usd(remaining)}),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: context.tokens.fg,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (allowance != null)
            Text(
              t(ref, 'ollama.allowance', {'amount': _usd(allowance!)}),
              style: TextStyle(color: context.tokens.fg2, fontSize: 11),
            ),
          if (periodFrom != null)
            Text(
              t(ref, 'ollama.period_started', {
                'date': formatDashboardDate(periodFrom!.toLocal()),
              }),
              style: TextStyle(color: context.tokens.fg2, fontSize: 10),
            ),
          if (allowance != null) ...[
            const SizedBox(height: 5),
            QuotaBar(ratio: ratio),
          ],
          if (resetAt != null) ...[
            QuotaResetTime(keyPrefix: 'ollama', reset: resetAt),
            _ResetAt(resetAt: resetAt!),
          ],
        ],
      ),
    );
  }
}

class _LegacyMetric extends ConsumerWidget {
  const _LegacyMetric({required this.label, required this.limit});

  final String label;
  final OllamaLegacyLimit limit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final remaining = limit.remainingPercent;
    return SizedBox(
      width: kOllamaMetricWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(color: context.tokens.fg2, fontSize: 12),
          ),
          const SizedBox(height: 3),
          Text(
            t(ref, 'ollama.percent', {'value': remaining.round().toString()}),
            style: TextStyle(
              color: context.tokens.fg,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 5),
          QuotaBar(ratio: (1 - remaining / 100).clamp(0, 1).toDouble()),
          QuotaResetTime(keyPrefix: 'ollama', reset: limit.resetsAt),
          _ResetAt(resetAt: limit.resetsAt),
        ],
      ),
    );
  }
}

String _usd(double value) => '\$${value.toStringAsFixed(2)}';

class _ResetAt extends ConsumerWidget {
  const _ResetAt({required this.resetAt});

  final DateTime resetAt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final local = resetAt.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatCompactDate(local);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: true,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        t(ref, 'ollama.resets_at', {'time': '$date $time'}),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: context.tokens.fg2, fontSize: 10),
      ),
    );
  }
}
