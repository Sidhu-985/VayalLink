import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../l10n/strings.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';

/// The six conversational states. Every state is communicated with text,
/// never colour alone.
enum VoiceState { idle, listening, processing, speaking, confirmation, error }

extension VoiceStateText on VoiceState {
  String get label => switch (this) {
        VoiceState.idle => tr('സംസാരിക്കാൻ അമർത്തുക', 'Tap to speak', 'Speak cheyyan tap cheyyu'),
        VoiceState.listening => tr('ഞാൻ കേൾക്കുന്നു...', 'Listening to you...', 'Kelkkunnu...'),
        VoiceState.processing =>
          tr('നിങ്ങളുടെ ആവശ്യം മനസ്സിലാക്കുന്നു...', 'Understanding your request...', 'Manassilakkunnu...'),
        VoiceState.speaking => tr('വയൽലിങ്ക് സംസാരിക്കുന്നു...', 'VayalLink is speaking...', 'VayalLink parayunnu...'),
        VoiceState.confirmation => tr('ഈ ആവശ്യം ശരിയാണോ?', 'Is this request correct?', 'Ith correct aano?'),
        VoiceState.error => tr('ക്ഷമിക്കണം, മനസ്സിലായില്ല. വീണ്ടും ശ്രമിക്കുക.',
            "Sorry, I couldn't understand. Please try again.", 'Sorry, manassilayilla. Veendum try cheyyu.'),
      };

  /// Secondary hint shown under the label.
  String? get hint => switch (this) {
        VoiceState.listening => tr('നിർത്താൻ വീണ്ടും അമർത്തുക', 'Tap again when you finish', 'Theernnal veendum tap cheyyu'),
        VoiceState.speaking => tr('നിർത്താൻ അമർത്തുക', 'Tap to stop', 'Nirthan tap cheyyu'),
        _ => null,
      };
}

/// The most important component in VayalLink: an 88px circular microphone.
///
/// * idle / confirmation – clear microphone symbol, subtle outer ring.
/// * listening – outer ring pulses gently (scaled by live mic [level]).
/// * processing – small progress arc around the button.
/// * speaking – waveform replaces the icon.
/// * error – ring switches to the error tone and the label explains.
class VoiceButton extends StatefulWidget {
  const VoiceButton({
    super.key,
    required this.state,
    required this.onTap,
    this.size = 88,
    this.level = 0,
    this.showLabel = true,
    this.labelOverride,
  });

  final VoiceState state;
  final VoidCallback? onTap;
  final double size;

  /// Live input level 0..1 while listening (drives the pulse amplitude).
  final double level;
  final bool showLabel;
  final String? labelOverride;

  @override
  State<VoiceButton> createState() => _VoiceButtonState();
}

class _VoiceButtonState extends State<VoiceButton> with TickerProviderStateMixin {
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
  late final AnimationController _spin =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant VoiceButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) _sync();
  }

  void _sync() {
    if (widget.state == VoiceState.listening) {
      _pulse.repeat();
    } else {
      _pulse
        ..stop()
        ..reset();
    }
    if (widget.state == VoiceState.processing) {
      _spin.repeat();
    } else {
      _spin
        ..stop()
        ..reset();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    _spin.dispose();
    super.dispose();
  }

  IconData get _icon => switch (widget.state) {
        VoiceState.listening => Icons.stop_rounded,
        _ => Icons.mic_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final ringColor = widget.state == VoiceState.error ? AppColors.error : AppColors.secondary;
    final busy = widget.state == VoiceState.processing;
    final label = widget.labelOverride ?? widget.state.label;

    final button = SizedBox(
      width: s * 1.6,
      height: s * 1.6,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Pulse rings (listening)
          if (widget.state == VoiceState.listening)
            AnimatedBuilder(
              animation: _pulse,
              builder: (_, __) {
                return Stack(alignment: Alignment.center, children: [
                  for (final offset in [0.0, 0.5])
                    Builder(builder: (_) {
                      final t = (_pulse.value + offset) % 1.0;
                      final amp = 0.28 + widget.level.clamp(0, 1) * 0.25;
                      return Container(
                        width: s * (1 + t * amp * 2),
                        height: s * (1 + t * amp * 2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppColors.secondary.withValues(alpha: 0.35 * (1 - t)),
                        ),
                      );
                    }),
                ]);
              },
            ),
          // Static outer ring
          AnimatedContainer(
            duration: AppMotion.normal,
            width: s + 16,
            height: s + 16,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppColors.surface,
              border: Border.all(color: ringColor.withValues(alpha: 0.6), width: 2),
              boxShadow: AppShadows.strong,
            ),
          ),
          // Processing arc
          if (busy)
            AnimatedBuilder(
              animation: _spin,
              builder: (_, __) => Transform.rotate(
                angle: _spin.value * 2 * math.pi,
                child: SizedBox(
                  width: s + 16,
                  height: s + 16,
                  child: const CircularProgressIndicator(
                    value: 0.28,
                    strokeWidth: 3,
                    strokeCap: StrokeCap.round,
                    color: AppColors.accent,
                    backgroundColor: Colors.transparent,
                  ),
                ),
              ),
            ),
          // Core button
          AnimatedScale(
            scale: _pressed ? 0.94 : 1,
            duration: AppMotion.fast,
            child: Material(
              color: AppColors.primary,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: widget.onTap,
                onHighlightChanged: (v) => setState(() => _pressed = v),
                child: SizedBox(
                  width: s,
                  height: s,
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: AppMotion.normal,
                      child: widget.state == VoiceState.speaking
                          ? VoiceWaveform(
                              key: const ValueKey('wave'),
                              color: AppColors.onPrimary,
                              height: s * 0.36,
                              barCount: 5,
                            )
                          : Icon(
                              _icon,
                              key: ValueKey(_icon),
                              size: s * 0.42,
                              color: busy
                                  ? AppColors.onPrimary.withValues(alpha: 0.6)
                                  : AppColors.onPrimary,
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    return Semantics(
      button: true,
      label: label,
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: button),
          if (widget.showLabel) ...[
            AnimatedSwitcher(
              duration: AppMotion.normal,
              child: Text(
                label,
                key: ValueKey(label),
                textAlign: TextAlign.center,
                style: AppTypography.h3.copyWith(
                  color: widget.state == VoiceState.error ? AppColors.error : AppColors.textPrimary,
                ),
              ),
            ),
            if (widget.state.hint != null) ...[
              AppSpacing.gapXxs,
              Text(widget.state.hint!, style: AppTypography.supporting, textAlign: TextAlign.center),
            ],
          ],
        ],
      ),
    );
  }
}

/// Animated audio waveform bars. Driven either by a live [level] (0..1,
/// while listening) or self-animating (while VayalLink is speaking).
class VoiceWaveform extends StatefulWidget {
  const VoiceWaveform({
    super.key,
    this.level,
    this.color = AppColors.primary,
    this.height = 32,
    this.barCount = 7,
  });

  final double? level;
  final Color color;
  final double height;
  final int barCount;

  @override
  State<VoiceWaveform> createState() => _VoiceWaveformState();
}

class _VoiceWaveformState extends State<VoiceWaveform> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final barW = math.max(3.0, widget.height / 7);
    return SizedBox(
      height: widget.height,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, __) => Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: List.generate(widget.barCount, (i) {
            final phase = _c.value * 2 * math.pi + i * 0.9;
            final wave = (math.sin(phase) + 1) / 2; // 0..1
            final base = widget.level == null ? 0.25 + wave * 0.75 : 0.15 + widget.level!.clamp(0, 1) * (0.4 + wave * 0.6);
            return Padding(
              padding: EdgeInsets.symmetric(horizontal: barW * 0.35),
              child: Container(
                width: barW,
                height: widget.height * base.clamp(0.12, 1.0),
                decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(barW)),
              ),
            );
          }),
        ),
      ),
    );
  }
}
