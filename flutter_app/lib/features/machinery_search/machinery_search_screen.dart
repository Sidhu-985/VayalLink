import 'package:flutter/material.dart';
import '../../app.dart';
import '../../config/app_state.dart';
import '../../config/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/service_card.dart';
import '../../core/widgets/skeleton.dart';
import '../../core/widgets/status_chip.dart';
import '../../core/widgets/voice_header_button.dart';
import '../../l10n/strings.dart';
import '../../models/provider.dart';
import 'provider_details_sheet.dart';

/// Screen 3 — Find Machinery. Filters map 1:1 to GET /api/providers query
/// parameters; every availability shown comes from the backend.
class MachinerySearchScreen extends StatefulWidget {
  const MachinerySearchScreen({super.key});

  @override
  State<MachinerySearchScreen> createState() => _MachinerySearchScreenState();
}

class _MachinerySearchScreenState extends State<MachinerySearchScreen> {
  MainShellState? _shell;
  String? _equipment;
  String? _location;
  String? _date;
  String _sort = 'distance';
  List<ProviderModel> _results = [];
  bool _loading = true;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_shell == null) {
      _shell = MainShell.of(context);
      _equipment = _shell?.findEquipment.value;
      _shell?.findEquipment.addListener(_onPreset);
      _load();
    }
  }

  @override
  void dispose() {
    _shell?.findEquipment.removeListener(_onPreset);
    super.dispose();
  }

  void _onPreset() {
    setState(() => _equipment = _shell?.findEquipment.value);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await AppState.instance.api
          .listProviders(equipment: _equipment, location: _location, date: _date, limit: 50);
      _sortList(list);
      _results = list;
    } catch (e) {
      _error = '$e';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  int _rate(ProviderModel p) =>
      (_equipment != null ? p.equipmentOfType(_equipment!) : p.equipment.first).pricePerHour;

  void _sortList(List<ProviderModel> list) {
    list.sort((a, b) => _sort == 'price' ? _rate(a).compareTo(_rate(b)) : a.distanceKm.compareTo(b.distanceKm));
  }

  void _setSort(String s) {
    setState(() {
      _sort = s;
      _sortList(_results);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: _load,
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, 0),
                sliver: SliverList.list(children: [
                  Row(
                    children: [
                      Expanded(child: Text(tr('സേവനങ്ങൾ തിരയുക', 'Find Services'), style: AppTypography.h1)),
                      VoiceHeaderButton(onTap: () => _shell?.openVoice()),
                    ],
                  ),
                  Text(
                    tr('സമീപത്തുള്ള യന്ത്രങ്ങളും വാടകയും', 'Machinery near you, with clear rental prices'),
                    style: AppTypography.supporting,
                  ),
                  AppSpacing.gapMd,
                  // Equipment categories
                  SizedBox(
                    height: AppSpacing.minTouch,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        AppChip(
                          label: tr('എല്ലാം', 'All'),
                          selected: _equipment == null,
                          onTap: () {
                            setState(() => _equipment = null);
                            _load();
                          },
                        ),
                        for (final k in equipmentKeys) ...[
                          AppSpacing.gapXs,
                          AppChip(
                            label: equipmentName(k),
                            selected: _equipment == k,
                            onTap: () {
                              setState(() => _equipment = k);
                              _load();
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                  AppSpacing.gapSm,
                  Row(
                    children: [
                      Expanded(child: _locationField()),
                      AppSpacing.gapSm,
                      Expanded(child: _dateField()),
                    ],
                  ),
                  AppSpacing.gapSm,
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _loading
                              ? tr('തിരയുന്നു...', 'Searching...')
                              : tr('${_results.length} ദാതാക്കൾ', '${_results.length} provider${_results.length == 1 ? '' : 's'} found'),
                          style: AppTypography.labelSmall,
                        ),
                      ),
                      AppChip(
                        label: tr('അടുത്തത്', 'Nearest'),
                        icon: Icons.near_me_outlined,
                        selected: _sort == 'distance',
                        onTap: () => _setSort('distance'),
                      ),
                      AppSpacing.gapXs,
                      AppChip(
                        label: tr('വില കുറവ്', 'Lowest price'),
                        icon: Icons.sell_outlined,
                        selected: _sort == 'price',
                        onTap: () => _setSort('price'),
                      ),
                    ],
                  ),
                  AppSpacing.gapMd,
                ]),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.xl),
                sliver: _body(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) return const SliverToBoxAdapter(child: SkeletonList());
    if (_error != null) {
      return SliverToBoxAdapter(
        child: EmptyState(
          icon: Icons.cloud_off_rounded,
          title: tr('സെർവറുമായി ബന്ധമില്ല', "Couldn't reach the server"),
          message: tr('ഇന്റർനെറ്റും പ്രൊഫൈലിലെ സെർവർ വിലാസവും പരിശോധിക്കുക.',
              'Check your connection and the server address in Profile.'),
          actionLabel: tr('വീണ്ടും ശ്രമിക്കുക', 'Try again'),
          onAction: _load,
        ),
      );
    }
    if (_results.isEmpty) {
      return SliverToBoxAdapter(
        child: EmptyState(
          icon: Icons.search_off_rounded,
          title: tr('യന്ത്രങ്ങളൊന്നും കണ്ടെത്തിയില്ല', 'No machinery found'),
          message: tr('ഫിൽട്ടറുകൾ മാറ്റി നോക്കുക.', 'Try another district, date or machine type.'),
          actionLabel: tr('ഫിൽട്ടറുകൾ മായ്ക്കുക', 'Clear filters'),
          actionIcon: Icons.filter_alt_off_outlined,
          onAction: () {
            setState(() {
              _equipment = null;
              _location = null;
              _date = null;
            });
            _load();
          },
        ),
      );
    }
    return SliverList.separated(
      itemCount: _results.length + 1,
      separatorBuilder: (_, __) => AppSpacing.gapSm,
      itemBuilder: (context, i) {
        if (i == _results.length) {
          return InfoBanner(
            message: tr('ദാതാക്കളും ലഭ്യതയും പ്രദർശന ഡാറ്റയാണ്.', 'Providers and availability shown are demonstration data.'),
          );
        }
        final p = _results[i];
        return ServiceCard(
          provider: p,
          equipmentType: _equipment,
          onDetails: () => showProviderDetails(context, p, equipmentType: _equipment, shell: _shell),
          onBook: () => startBooking(context, p, equipmentType: _equipment, date: _date, shell: _shell),
        );
      },
    );
  }

  Widget _locationField() => DropdownButtonFormField<String?>(
        key: ValueKey('loc-$_location'),
        initialValue: _location,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: tr('ജില്ല', 'District'),
          prefixIcon: const Icon(Icons.place_outlined, color: AppColors.textSecondary),
        ),
        items: [
          DropdownMenuItem(value: null, child: Text(tr('എല്ലാ ജില്ലകളും', 'All districts'))),
          for (final l in keralaLocations) DropdownMenuItem(value: l, child: Text(l)),
        ],
        onChanged: (v) {
          setState(() => _location = v);
          _load();
        },
      );

  Widget _dateField() => DropdownButtonFormField<String?>(
        key: ValueKey('date-$_date'),
        initialValue: _date,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: tr('തീയതി', 'Date'),
          prefixIcon: const Icon(Icons.event_outlined, color: AppColors.textSecondary),
        ),
        items: [
          DropdownMenuItem(value: null, child: Text(tr('ഏത് ദിവസവും', 'Any day'))),
          for (final d in const ['today', 'tomorrow', 'day_after_tomorrow'])
            DropdownMenuItem(value: d, child: Text(dateName(d))),
        ],
        onChanged: (v) {
          setState(() => _date = v);
          _load();
        },
      );
}
