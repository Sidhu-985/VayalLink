import 'package:flutter/material.dart';
import '../../l10n/strings.dart';
import '../../models/calendar_weather.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import 'app_card.dart';

IconData weatherIcon(String icon) => switch (icon) {
      'sunny' => Icons.wb_sunny_rounded,
      'cloudy' => Icons.cloud_rounded,
      'fog' => Icons.foggy,
      'drizzle' => Icons.grain_rounded,
      'rain' => Icons.water_drop_rounded,
      'storm' => Icons.thunderstorm_rounded,
      _ => Icons.help_outline_rounded,
    };

Color riskColor(String risk) => switch (risk) {
      'high' => AppColors.error,
      'moderate' => AppColors.warning,
      'low' => AppColors.success,
      _ => AppColors.textSecondary,
    };

String riskLabel(String risk) => switch (risk) {
      'high' => tr('ശക്തമായ മഴ സാധ്യത', 'Heavy rain likely'),
      'moderate' => tr('മഴ സാധ്യത', 'Rain possible'),
      'low' => tr('ജോലിക്ക് അനുയോജ്യം', 'Good for field work'),
      _ => tr('പ്രവചനം ലഭ്യമല്ല', 'No forecast'),
    };

/// Weather for the chosen booking day, with a warning and a one-tap switch to
/// a nearby dry day when rain is expected.
class WeatherAdviceCard extends StatelessWidget {
  const WeatherAdviceCard({
    super.key,
    required this.advice,
    required this.loading,
    this.onUseSuggested,
    this.suggestedLabel,
  });

  final WeatherAdvice? advice;
  final bool loading;
  final VoidCallback? onUseSuggested;
  final String? suggestedLabel;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return AppCard(
        child: Row(children: [
          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          AppSpacing.gapSm,
          Text(tr('കാലാവസ്ഥ നോക്കുന്നു...', 'Checking the weather...'), style: AppTypography.supporting),
        ]),
      );
    }
    final a = advice;
    if (a == null || a.forecast == null) {
      if (a?.messageEn == null) return const SizedBox.shrink();
      return InfoBanner(message: tr(a!.messageMl ?? a.messageEn!, a.messageEn!), icon: Icons.cloud_off_rounded);
    }
    final f = a.forecast!;
    final tone = riskColor(a.risk);
    return Semantics(
      container: true,
      label: '${riskLabel(a.risk)}. ${tr(f.labelMl, f.labelEn)}',
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: AppColors.tint(tone, a.isWarning ? 0.10 : 0.06),
          borderRadius: AppRadius.largeAll,
          border: Border.all(color: AppColors.tint(tone, 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(weatherIcon(f.icon), size: 32, color: tone),
              AppSpacing.gapSm,
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(riskLabel(a.risk), style: AppTypography.label.copyWith(color: AppColors.textPrimary)),
                  Text(
                    '${tr(f.labelMl, f.labelEn)} · ${tr('മഴ', 'rain')} ${f.rainProbability}% · '
                    '${f.rainMm.toStringAsFixed(1)} mm · ${f.tempMaxC.round()}°C',
                    style: AppTypography.supporting,
                  ),
                ]),
              ),
            ]),
            if (a.isWarning && (a.messageEn ?? a.messageMl) != null) ...[
              AppSpacing.gapSm,
              Text(tr(a.messageMl ?? a.messageEn!, a.messageEn ?? a.messageMl!),
                  style: AppTypography.body.copyWith(color: AppColors.textPrimary)),
            ],
            if (onUseSuggested != null && suggestedLabel != null) ...[
              AppSpacing.gapSm,
              OutlinedButton.icon(
                onPressed: onUseSuggested,
                icon: const Icon(Icons.wb_sunny_outlined, size: 20),
                label: Text(tr('$suggestedLabel ആക്കുക', 'Switch to $suggestedLabel')),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primary,
                  minimumSize: const Size(0, AppSpacing.minTouch),
                  side: const BorderSide(color: AppColors.primary, width: 1.5),
                  shape: RoundedRectangleBorder(borderRadius: AppRadius.mediumAll),
                ),
              ),
            ],
            AppSpacing.gapXxs,
            Text(tr('പ്രവചനം: Open-Meteo', 'Forecast: Open-Meteo'), style: AppTypography.caption),
          ],
        ),
      ),
    );
  }
}
