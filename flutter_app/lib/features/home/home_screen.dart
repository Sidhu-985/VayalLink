import 'package:flutter/material.dart';
import '../../app.dart';
import '../../config/app_state.dart';
import '../../config/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/booking_card.dart';
import '../../core/widgets/brand_mark.dart';
import '../../core/widgets/equipment_visual.dart';
import '../../core/widgets/language_selector.dart';
import '../../core/widgets/service_card.dart';
import '../../core/widgets/skeleton.dart';
import '../../core/widgets/voice_button.dart';
import '../../l10n/strings.dart';
import '../../models/booking.dart';
import '../../models/provider.dart';
import '../machinery_search/provider_details_sheet.dart';

/// Screen 1 — Farmer Home. The voice card dominates; everything else is a
/// shortcut into Find Services or My Bookings.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  MainShellState? _shell;
  BookingModel? _recent;
  List<ProviderModel> _nearby = [];
  bool _loading = true;
  String? _error;
  final _typeCtrl = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_shell == null) {
      _shell = MainShell.of(context);
      _shell?.bookingsVersion.addListener(_load);
      _shell?.tab.addListener(_onTab);
      _load();
    }
  }

  void _onTab() {
    if (_shell?.tab.value == MainShellState.home) _load();
  }

  @override
  void dispose() {
    _shell?.bookingsVersion.removeListener(_load);
    _shell?.tab.removeListener(_onTab);
    _typeCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final api = AppState.instance.api;
    try {
      final results = await Future.wait([
        api.listBookings(farmerName: AppState.instance.farmerName),
        api.listProviders(date: 'today', limit: 3),
      ]);
      final bookings = results[0] as List<BookingModel>;
      _recent = bookings.isEmpty ? null : bookings.first;
      _nearby = results[1] as List<ProviderModel>;
    } catch (e) {
      _error = '$e';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _greeting() {
    final h = DateTime.now().hour;
    final name = AppState.instance.farmerName;
    final part = h < 12
        ? tr('സുപ്രഭാതം', 'Good morning')
        : h < 17
            ? tr('നമസ്കാരം', 'Good afternoon')
            : tr('ശുഭ സായാഹ്നം', 'Good evening');
    return name.isEmpty ? part : '$part, $name';
  }

  void _voice({String? prefill}) => _shell?.openVoice(prefill: prefill);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.xl),
            children: [
              const Row(
                children: [
                  BrandMark(size: 36),
                  Spacer(),
                  LanguageSelector(compact: true),
                ],
              ),
              AppSpacing.gapLg,
              Text(_greeting(), style: AppTypography.h1),
              AppSpacing.gapXxs,
              Row(children: [
                const Icon(Icons.place_outlined, size: 18, color: AppColors.textSecondary),
                AppSpacing.gapXxs,
                Text(AppState.instance.defaultLocation, style: AppTypography.supporting),
              ]),
              AppSpacing.gapLg,
              _VoiceCard(onSpeak: () => _voice(), onSubmitText: (t) => _voice(prefill: t), controller: _typeCtrl),
              AppSpacing.gapXl,
              SectionHeader(
                title: tr('സേവനങ്ങൾ', 'Quick services'),
                actionLabel: tr('എല്ലാം', 'See all'),
                onAction: () => _shell?.openFind(),
              ),
              _QuickCategories(onTap: (k) => _shell?.openFind(equipment: k)),
              AppSpacing.gapXl,
              SectionHeader(
                title: tr('അവസാന ബുക്കിങ്', 'Recent booking'),
                actionLabel: _recent == null ? null : tr('എല്ലാം', 'See all'),
                onAction: () => _shell?.goTo(MainShellState.bookings),
              ),
              if (_loading)
                const SkeletonCard()
              else if (_error != null)
                _ConnectionCard(onRetry: _load)
              else if (_recent == null)
                AppCard(
                  child: Row(children: [
                    const Icon(Icons.event_note_outlined, color: AppColors.textSecondary),
                    AppSpacing.gapSm,
                    Expanded(
                      child: Text(
                        tr('ഇതുവരെ ബുക്കിങ് ഇല്ല. മുകളിലെ മൈക്കിൽ അമർത്തി തുടങ്ങാം.',
                            'No bookings yet. Tap the microphone above to start.'),
                        style: AppTypography.supporting,
                      ),
                    ),
                  ]),
                )
              else
                BookingCard(booking: _recent!),
              AppSpacing.gapLg,
              SectionHeader(
                title: tr('ഇന്ന് സമീപത്ത് ലഭ്യം', 'Available near you today'),
                actionLabel: tr('എല്ലാം', 'See all'),
                onAction: () => _shell?.openFind(),
              ),
              if (_loading)
                const SkeletonList(count: 2)
              else if (_error == null && _nearby.isEmpty)
                AppCard(
                  child: Text(
                    tr('ഇന്ന് ലഭ്യമായ യന്ത്രങ്ങളില്ല.', 'No machinery is listed as available today.'),
                    style: AppTypography.supporting,
                  ),
                )
              else if (_error == null)
                AppCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (var i = 0; i < _nearby.length; i++) ...[
                        if (i > 0) const Divider(indent: AppSpacing.md, endIndent: AppSpacing.md),
                        _NearbyRow(
                          provider: _nearby[i],
                          onTap: () => showProviderDetails(context, _nearby[i], shell: _shell),
                        ),
                      ],
                    ],
                  ),
                ),
              AppSpacing.gapLg,
              InfoBanner(
                title: tr('പ്രദർശന ഡാറ്റ', 'Demonstration data'),
                message: tr(
                  'യന്ത്ര ദാതാക്കളും ലഭ്യതയും പ്രദർശനത്തിനുള്ളതാണ്. ബുക്കിങ്ങുകൾ സെർവറിൽ സേവ് ആകും, പക്ഷേ യഥാർത്ഥ സേവനം നടക്കില്ല.',
                  'Providers and availability are demo data. Bookings are saved on the server, but no real service is delivered.',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VoiceCard extends StatelessWidget {
  const _VoiceCard({required this.onSpeak, required this.onSubmitText, required this.controller});
  final VoidCallback onSpeak;
  final ValueChanged<String> onSubmitText;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    final samples = [
      tr('നാളെ രാവിലെ ഒരു ട്രാക്ടർ വേണം', 'I need a tractor tomorrow morning'),
      tr('എന്റെ ബുക്കിങ് സ്റ്റാറ്റസ്?', 'What is my booking status?'),
      'Nale oru power tiller venam, Palakkad',
    ];
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.xLargeAll,
        border: Border.all(color: AppColors.border),
        boxShadow: AppShadows.medium,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          // Field-furrow backdrop: subtle, sits behind the mic.
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 220,
            child: CustomPaint(painter: _FieldBackdropPainter()),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.lg, AppSpacing.md, AppSpacing.md),
            child: Column(
              children: [
                Text(
                  tr('ഇന്ന് ഏത് കാർഷിക സേവനമാണ് വേണ്ടത്?', 'What farm service do you need today?'),
                  textAlign: TextAlign.center,
                  style: AppTypography.h2,
                ),
                AppSpacing.gapXs,
                Text(
                  tr('യന്ത്രം, തീയതി, സ്ഥലം — പറഞ്ഞാൽ മതി.', 'Just say the machine, the day and the place.'),
                  textAlign: TextAlign.center,
                  style: AppTypography.supporting,
                ),
                AppSpacing.gapMd,
                VoiceButton(state: VoiceState.idle, onTap: onSpeak, size: 96),
                AppSpacing.gapLg,
                TextField(
                  controller: controller,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (v) {
                    if (v.trim().isEmpty) return;
                    controller.clear();
                    onSubmitText(v.trim());
                  },
                  decoration: InputDecoration(
                    hintText: tr('അല്ലെങ്കിൽ ഇവിടെ ടൈപ്പ് ചെയ്യുക', 'Or type your request'),
                    prefixIcon: const Icon(Icons.keyboard_outlined, color: AppColors.textSecondary),
                    suffixIcon: IconButton(
                      tooltip: tr('അയയ്ക്കുക', 'Send'),
                      icon: const Icon(Icons.send_rounded, color: AppColors.primary),
                      onPressed: () {
                        final v = controller.text.trim();
                        if (v.isEmpty) return;
                        controller.clear();
                        onSubmitText(v);
                      },
                    ),
                  ),
                ),
                AppSpacing.gapSm,
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(tr('ഇങ്ങനെ പറയാം', 'Try saying'), style: AppTypography.caption),
                ),
                AppSpacing.gapXs,
                SizedBox(
                  height: AppSpacing.minTouch,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: samples.length,
                    separatorBuilder: (_, __) => AppSpacing.gapXs,
                    itemBuilder: (_, i) => ActionChip(
                      onPressed: () => onSubmitText(samples[i]),
                      avatar: const Icon(Icons.format_quote_rounded, size: 18, color: AppColors.primary),
                      label: Text(samples[i], style: AppTypography.labelSmall),
                      backgroundColor: AppColors.background,
                      side: const BorderSide(color: AppColors.border),
                      shape: RoundedRectangleBorder(borderRadius: AppRadius.smallAll),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FieldBackdropPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = AppColors.primaryLight.withValues(alpha: 0.6);
    canvas.drawRect(Offset.zero & size, fill);
    final line = Paint()
      ..color = AppColors.secondary.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (var i = 0; i < 6; i++) {
      final y = size.height * (0.45 + i * 0.11);
      canvas.drawPath(
        Path()
          ..moveTo(0, y)
          ..quadraticBezierTo(size.width / 2, y - 36, size.width, y),
        line,
      );
    }
    // Fade into the white card.
    final fade = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x00FFFFFF), AppColors.surface],
        stops: [0.55, 1],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, fade);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _QuickCategories extends StatelessWidget {
  const _QuickCategories({required this.onTap});
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 112,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: equipmentKeys.length,
        separatorBuilder: (_, __) => AppSpacing.gapSm,
        itemBuilder: (_, i) {
          final k = equipmentKeys[i];
          return Semantics(
            button: true,
            label: equipmentName(k),
            excludeSemantics: true,
            child: InkWell(
              onTap: () => onTap(k),
              borderRadius: AppRadius.largeAll,
              child: Container(
                width: 96,
                padding: const EdgeInsets.all(AppSpacing.xs),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: AppRadius.largeAll,
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    EquipmentVisual(type: k, size: 52),
                    AppSpacing.gapXs,
                    Text(
                      equipmentName(k),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption.copyWith(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _NearbyRow extends StatelessWidget {
  const _NearbyRow({required this.provider, required this.onTap});
  final ProviderModel provider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final eq = provider.equipment.isEmpty ? null : provider.equipment.first;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            EquipmentVisual(type: eq?.type, size: 48),
            AppSpacing.gapSm,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(equipmentName(eq?.type), style: AppTypography.label),
                  Text(
                    '${providerDisplayName(provider)} · ${provider.distanceKm.toStringAsFixed(1)} km',
                    style: AppTypography.supporting,
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (eq != null) Text(rupees(eq.pricePerHour), style: AppTypography.label),
                Text(tr('/മണിക്കൂർ', '/hour'), style: AppTypography.caption),
              ],
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.textSecondary),
          ],
        ),
      ),
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Row(
        children: [
          const Icon(Icons.cloud_off_rounded, color: AppColors.error),
          AppSpacing.gapSm,
          Expanded(
            child: Text(
              tr('സെർവറുമായി ബന്ധിപ്പിക്കാനായില്ല. പ്രൊഫൈലിൽ സെർവർ വിലാസം പരിശോധിക്കുക.',
                  "Couldn't reach the server. Check the server address in Profile."),
              style: AppTypography.supporting.copyWith(color: AppColors.textPrimary),
            ),
          ),
          TextButton(onPressed: onRetry, child: Text(tr('വീണ്ടും', 'Retry'))),
        ],
      ),
    );
  }
}
