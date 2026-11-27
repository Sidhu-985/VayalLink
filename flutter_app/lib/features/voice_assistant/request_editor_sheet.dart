import 'package:flutter/material.dart';
import '../../config/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/primary_button.dart';
import '../../core/widgets/status_chip.dart';
import '../../l10n/strings.dart';
import '../../models/intent.dart';

/// Manual "Edit" for the voice request — every field the intent engine
/// extracts can be corrected by tapping, no typing required.
Future<IntentResult?> showRequestEditor(BuildContext context, IntentResult draft) {
  return showModalBottomSheet<IntentResult>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _RequestEditor(draft: draft),
  );
}

class _RequestEditor extends StatefulWidget {
  const _RequestEditor({required this.draft});
  final IntentResult draft;

  @override
  State<_RequestEditor> createState() => _RequestEditorState();
}

class _RequestEditorState extends State<_RequestEditor> {
  late String? _eq = widget.draft.equipment;
  late String? _date = widget.draft.date;
  late String _time = widget.draft.time ?? 'any';
  late double _acres = widget.draft.fieldSize ?? 0;
  late String? _loc = widget.draft.location;

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (_, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.xl),
        children: [
          Text(tr('ആവശ്യം തിരുത്തുക', 'Edit your request'), style: AppTypography.h2),
          AppSpacing.gapLg,
          _section(tr('യന്ത്രം', 'Machine'), [
            for (final k in equipmentKeys) AppChip(label: equipmentName(k), selected: _eq == k, onTap: () => setState(() => _eq = k)),
          ]),
          _section(tr('തീയതി', 'Date'), [
            for (final d in const ['today', 'tomorrow', 'day_after_tomorrow'])
              AppChip(label: dateName(d), selected: _date == d, onTap: () => setState(() => _date = d)),
          ]),
          _section(tr('സമയം', 'Time'), [
            for (final t in const ['morning', 'afternoon', 'evening', 'any'])
              AppChip(label: timeName(t), selected: _time == t, onTap: () => setState(() => _time = t)),
          ]),
          Text(tr('വയലിന്റെ വലിപ്പം', 'Field size'), style: AppTypography.label),
          AppSpacing.gapXs,
          Row(children: [
            IconButton.filledTonal(
              tooltip: tr('കുറയ്ക്കുക', 'Decrease'),
              onPressed: _acres > 0 ? () => setState(() => _acres = (_acres - 0.5).clamp(0, 1000).toDouble()) : null,
              icon: const Icon(Icons.remove_rounded),
            ),
            Expanded(
              child: Text(
                _acres == 0 ? tr('പറഞ്ഞിട്ടില്ല', 'Not given') : acresLabel(_acres),
                textAlign: TextAlign.center,
                style: AppTypography.h3,
              ),
            ),
            IconButton.filledTonal(
              tooltip: tr('കൂട്ടുക', 'Increase'),
              onPressed: () => setState(() => _acres += 0.5),
              icon: const Icon(Icons.add_rounded),
            ),
          ]),
          AppSpacing.gapLg,
          DropdownButtonFormField<String>(
            initialValue: keralaLocations.contains(_loc) ? _loc : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: tr('സ്ഥലം', 'Location'),
              prefixIcon: const Icon(Icons.place_outlined, color: AppColors.textSecondary),
            ),
            items: [for (final l in keralaLocations) DropdownMenuItem(value: l, child: Text(l))],
            onChanged: (v) => setState(() => _loc = v),
          ),
          AppSpacing.gapXl,
          AppButton(
            label: tr('സേവ് ചെയ്യുക', 'Save changes'),
            icon: Icons.check_rounded,
            onPressed: () => Navigator.pop(
              context,
              widget.draft.copyWith(
                action: 'book',
                equipment: _eq,
                date: _date,
                time: _time,
                fieldSize: _acres,
                location: _loc,
              ),
            ),
          ),
          AppSpacing.gapSm,
          AppButton.secondary(label: tr('റദ്ദാക്കുക', 'Discard'), onPressed: () => Navigator.pop(context)),
        ],
      ),
    );
  }

  Widget _section(String title, List<Widget> chips) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: AppTypography.label),
            AppSpacing.gapXs,
            Wrap(spacing: AppSpacing.xs, runSpacing: AppSpacing.xs, children: chips),
          ],
        ),
      );
}
