import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../config/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/primary_button.dart';
import '../../core/widgets/service_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../l10n/strings.dart';
import '../../models/booking.dart';

/// Success state after a booking is created: an animated check that draws
/// itself, the booking reference, and a short summary.
class BookingSuccessView extends StatefulWidget {
  const BookingSuccessView({super.key, required this.booking, required this.onDone, this.warning});
  final BookingModel booking;
  final VoidCallback onDone;
  final String? warning;

  @override
  State<BookingSuccessView> createState() => _BookingSuccessViewState();
}

class _BookingSuccessViewState extends State<BookingSuccessView> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..forward();
  late final Animation<double> _circle = CurvedAnimation(parent: _c, curve: const Interval(0, 0.55, curve: Curves.easeOutBack));
  late final Animation<double> _check = CurvedAnimation(parent: _c, curve: const Interval(0.4, 0.85, curve: Curves.easeOut));
  late final Animation<double> _content = CurvedAnimation(parent: _c, curve: const Interval(0.6, 1, curve: Curves.easeOut));

  @override
  void initState() {
    super.initState();
    HapticFeedback.mediumImpact();
  }

  bool get _pending => widget.booking.isPending;
  Color get _tone => _pending ? AppColors.warning : AppColors.success;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.booking;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.onDone();
      },
      child: Scaffold(
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              AppSpacing.gapXl,
              Center(
                child: AnimatedBuilder(
                  animation: _c,
                  builder: (_, __) => Transform.scale(
                    scale: _circle.value,
                    child: Container(
                      width: 112,
                      height: 112,
                      decoration: BoxDecoration(
                        color: _tone,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: _tone.withValues(alpha: 0.25),
                            blurRadius: 32,
                            spreadRadius: 8 * _check.value,
                          ),
                        ],
                      ),
                      // Pending: an hourglass (not a tick) until the provider accepts.
                      child: _pending
                          ? Opacity(
                              opacity: _check.value,
                              child: const Icon(Icons.hourglass_top_rounded, size: 56, color: AppColors.surface),
                            )
                          : CustomPaint(painter: _CheckPainter(_check.value)),
                    ),
                  ),
                ),
              ),
              AppSpacing.gapLg,
              FadeTransition(
                opacity: _content,
                child: SlideTransition(
                  position: Tween(begin: const Offset(0, 0.08), end: Offset.zero).animate(_content),
                  child: Column(
                    children: [
                      Semantics(
                        liveRegion: true,
                        child: Text(
                            _pending
                                ? tr('അഭ്യർത്ഥന അയച്ചു', 'Request sent')
                                : tr('ബുക്കിങ് ഉറപ്പായി!', 'Booking confirmed!'),
                            style: AppTypography.h1,
                            textAlign: TextAlign.center),
                      ),
                      AppSpacing.gapXs,
                      Text(
                        _pending
                            ? tr('${widget.booking.providerDisplay ?? 'ദാതാവ്'} സ്വീകരിക്കുമ്പോൾ ബുക്കിങ് ഉറപ്പാകും. "എന്റെ ബുക്കിങ്ങുകൾ"-ൽ നില കാണാം.',
                                'Your booking is confirmed once ${widget.booking.providerDisplay ?? 'the provider'} accepts. Track it in My Bookings.')
                            : tr('ദാതാവിനെ അറിയിച്ചിട്ടുണ്ട്.', 'The provider has been notified.'),
                        style: AppTypography.supporting,
                        textAlign: TextAlign.center,
                      ),
                      AppSpacing.gapLg,
                      // Reference number
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: AppColors.primaryLight,
                          borderRadius: AppRadius.largeAll,
                        ),
                        child: Column(
                          children: [
                            Text(tr('ബുക്കിങ് നമ്പർ', 'Booking reference'), style: AppTypography.caption),
                            AppSpacing.gapXxs,
                            SelectableText(
                              b.id,
                              style: AppTypography.display.copyWith(color: AppColors.primary, letterSpacing: 2),
                            ),
                            TextButton.icon(
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: b.id));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(tr('പകർത്തി', 'Reference copied'))),
                                );
                              },
                              icon: const Icon(Icons.copy_rounded, size: 18),
                              label: Text(tr('പകർത്തുക', 'Copy')),
                            ),
                          ],
                        ),
                      ),
                      AppSpacing.gapMd,
                      AppCard(
                        child: Column(
                          children: [
                            Row(children: [
                              Expanded(child: Text(equipmentName(b.equipmentType), style: AppTypography.h3)),
                              StatusChip(status: b.status),
                            ]),
                            AppSpacing.gapXs,
                            DetailRow(icon: Icons.storefront_outlined, label: tr('ദാതാവ്', 'Provider'), value: b.providerDisplay ?? '—'),
                            DetailRow(
                              icon: Icons.event_rounded,
                              label: tr('തീയതി', 'Date & time'),
                              value: '${dateName(b.date)} · ${timeName(b.time)}',
                            ),
                            if (b.location != null)
                              DetailRow(icon: Icons.place_outlined, label: tr('സ്ഥലം', 'Location'), value: b.location!),
                            DetailRow(
                              icon: Icons.payments_outlined,
                              label: tr('ഏകദേശ തുക', 'Estimated total'),
                              value: rupees(b.price),
                              valueColor: AppColors.primary,
                            ),
                          ],
                        ),
                      ),
                      if (widget.warning != null) ...[
                        AppSpacing.gapMd,
                        InfoBanner(message: widget.warning!, tone: AppColors.warning, icon: Icons.warning_amber_rounded),
                      ],
                      AppSpacing.gapLg,
                      AppButton(label: tr('ശരി', 'Done'), icon: Icons.check_rounded, onPressed: widget.onDone),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CheckPainter extends CustomPainter {
  _CheckPainter(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size s) {
    if (t <= 0) return;
    final path = Path()
      ..moveTo(s.width * 0.28, s.height * 0.52)
      ..lineTo(s.width * 0.44, s.height * 0.67)
      ..lineTo(s.width * 0.73, s.height * 0.37);
    final metric = path.computeMetrics().first;
    final partial = metric.extractPath(0, metric.length * t);
    canvas.drawPath(
      partial,
      Paint()
        ..color = AppColors.surface
        ..style = PaintingStyle.stroke
        ..strokeWidth = s.width * 0.08
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _CheckPainter old) => old.t != t;
}
