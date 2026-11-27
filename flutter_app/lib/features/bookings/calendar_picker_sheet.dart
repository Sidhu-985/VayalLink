import 'package:flutter/material.dart';
import '../../config/app_state.dart';
import '../../config/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/skeleton.dart';
import '../../core/widgets/weather_widgets.dart';
import '../../l10n/strings.dart';
import '../../models/calendar_weather.dart';
import '../../models/provider.dart';

/// Month calendar for one provider's machine, coloured by real availability
/// (free / partly booked / full / closed) with a rain marker on risky days.
/// Pops with the chosen ISO date.
Future<String?> showCalendarPicker(
  BuildContext context, {
  required ProviderModel provider,
  required String equipment,
  required String district,
  String? selected,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _CalendarPicker(provider: provider, equipment: equipment, district: district, selected: selected),
  );
}

class _CalendarPicker extends StatefulWidget {
  const _CalendarPicker({required this.provider, required this.equipment, required this.district, this.selected});
  final ProviderModel provider;
  final String equipment;
  final String district;
  final String? selected;

  @override
  State<_CalendarPicker> createState() => _CalendarPickerState();
}

class _CalendarPickerState extends State<_CalendarPicker> {
  static const _horizonDays = 60;
  late final DateTime _today = _dateOnly(DateTime.now());
  late DateTime _month = DateTime(_today.year, _today.month);
  Map<String, CalendarDay> _days = {};
  Map<String, DayForecast> _weather = {};
  bool _loading = true;
  String? _error;

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
  static String _iso(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = AppState.instance.api;
    try {
      final results = await Future.wait([
        api.providerCalendar(widget.provider.id, widget.equipment,
            from: _iso(_today), to: _iso(_today.add(const Duration(days: _horizonDays)))),
        api.weatherForecast(district: widget.district, equipment: widget.equipment)
            .catchError((_) => <DayForecast>[]),
      ]);
      if (!mounted) return;
      setState(() {
        _days = {for (final d in results[0] as List<CalendarDay>) d.date: d};
        _weather = {for (final w in results[1] as List<DayForecast>) w.date: w};
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  ({Color bg, Color fg, Color border}) _style(String status) => switch (status) {
        'available' => (bg: AppColors.primaryLight, fg: AppColors.primary, border: AppColors.success),
        'partial' => (bg: AppColors.tint(AppColors.accent, 0.22), fg: AppColors.textPrimary, border: AppColors.accent),
        'full' => (bg: AppColors.tint(AppColors.error, 0.10), fg: AppColors.error, border: AppColors.tint(AppColors.error, 0.3)),
        _ => (bg: AppColors.background, fg: AppColors.textSecondary, border: AppColors.border),
      };

  String _statusWord(String status) => switch (status) {
        'available' => tr('ഒഴിവ്', 'Free'),
        'partial' => tr('കുറച്ച്', 'Some'),
        'full' => tr('ഫുൾ', 'Full'),
        'blocked' => tr('ഇല്ല', 'Off'),
        'closed' => tr('അവധി', 'Closed'),
        _ => '',
      };

  @override
  Widget build(BuildContext context) {
    final firstMonth = DateTime(_today.year, _today.month);
    final last = _today.add(const Duration(days: _horizonDays));
    final lastMonth = DateTime(last.year, last.month);
    final canBack = _month.isAfter(firstMonth);
    final canForward = _month.isBefore(lastMonth);
    const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
        'September', 'October', 'November', 'December'];

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (_, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.xl),
        children: [
          Text(tr('തീയതി തിരഞ്ഞെടുക്കുക', 'Pick a date'), style: AppTypography.h2),
          Text('${equipmentName(widget.equipment)} · ${widget.provider.nameEn}', style: AppTypography.supporting),
          AppSpacing.gapMd,
          Row(children: [
            IconButton(
              tooltip: tr('മുൻ മാസം', 'Previous month'),
              onPressed: canBack ? () => setState(() => _month = DateTime(_month.year, _month.month - 1)) : null,
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Expanded(
              child: Text('${months[_month.month - 1]} ${_month.year}',
                  textAlign: TextAlign.center, style: AppTypography.h3),
            ),
            IconButton(
              tooltip: tr('അടുത്ത മാസം', 'Next month'),
              onPressed: canForward ? () => setState(() => _month = DateTime(_month.year, _month.month + 1)) : null,
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ]),
          AppSpacing.gapXs,
          if (_loading)
            const SkeletonBox(height: 300, radius: AppRadius.large)
          else if (_error != null)
            InfoBanner(message: tr('കലണ്ടർ ലഭിച്ചില്ല.', "Couldn't load the calendar."),
                tone: AppColors.error, icon: Icons.error_outline_rounded)
          else
            _grid(),
          AppSpacing.gapMd,
          Wrap(spacing: AppSpacing.md, runSpacing: AppSpacing.xs, children: [
            _legend(_style('available'), tr('ഒഴിവുണ്ട്', 'Free')),
            _legend(_style('partial'), tr('ചില സമയം മാത്രം', 'Some slots')),
            _legend(_style('full'), tr('ഫുൾ', 'Fully booked')),
            _legend(_style('closed'), tr('ലഭ്യമല്ല', 'Not available')),
            Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.water_drop_rounded, size: 16, color: AppColors.info),
              AppSpacing.gapXxs,
              Text(tr('മഴ സാധ്യത', 'Rain likely'), style: AppTypography.caption),
            ]),
          ]),
        ],
      ),
    );
  }

  Widget _legend(({Color bg, Color fg, Color border}) s, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(color: s.bg, border: Border.all(color: s.border), borderRadius: AppRadius.smallAll),
          ),
          AppSpacing.gapXxs,
          Text(label, style: AppTypography.caption),
        ],
      );

  Widget _grid() {
    const heads = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    final first = DateTime(_month.year, _month.month);
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final leading = first.weekday - 1;
    final cells = <Widget>[
      for (final h in heads) Center(child: Text(h, style: AppTypography.caption)),
      for (var i = 0; i < leading; i++) const SizedBox.shrink(),
      for (var day = 1; day <= daysInMonth; day++) _cell(DateTime(_month.year, _month.month, day)),
    ];
    return GridView.count(
      crossAxisCount: 7,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: AppSpacing.xxs,
      crossAxisSpacing: AppSpacing.xxs,
      childAspectRatio: 0.78,
      children: cells,
    );
  }

  Widget _cell(DateTime d) {
    final iso = _iso(d);
    final info = _days[iso];
    final status = info?.status ?? (d.isBefore(_today) ? 'past' : 'beyond_horizon');
    final selectable = info?.selectable ?? false;
    final s = _style(status);
    final w = _weather[iso];
    final rainy = w != null && w.risk != 'low';
    final selected = iso == widget.selected;

    return Semantics(
      button: selectable,
      selected: selected,
      label: '${d.day}, ${_statusWord(status)}${rainy ? ', ${riskLabel(w.risk)}' : ''}',
      excludeSemantics: true,
      child: Material(
        color: selected ? AppColors.primary : s.bg,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.smallAll,
          side: BorderSide(color: selected ? AppColors.primary : s.border, width: selected ? 2 : 1),
        ),
        child: InkWell(
          borderRadius: AppRadius.smallAll,
          onTap: selectable ? () => Navigator.pop(context, iso) : null,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('${d.day}',
                  style: AppTypography.labelSmall.copyWith(color: selected ? AppColors.onPrimary : s.fg)),
              Text(_statusWord(status),
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: AppTypography.caption.copyWith(
                    fontSize: 10,
                    color: selected ? AppColors.onPrimary : s.fg,
                  )),
              SizedBox(
                height: 14,
                child: rainy
                    ? Icon(Icons.water_drop_rounded, size: 13,
                        color: selected ? AppColors.onPrimary : riskColor(w.risk))
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
