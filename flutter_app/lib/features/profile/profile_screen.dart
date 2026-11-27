import 'package:flutter/material.dart';
import '../../config/app_state.dart';
import '../../config/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/language_selector.dart';
import '../../core/widgets/primary_button.dart';
import '../../l10n/strings.dart';
import '../provider_dashboard/provider_dashboard_screen.dart';

/// Profile & settings: identity, language, voice, connection, provider mode.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _state = AppState.instance;
  late final _name = TextEditingController(text: _state.farmerName);
  late final _url = TextEditingController(text: _state.baseUrl);
  bool? _serverOk;
  bool _testing = false;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    await _state.setBaseUrl(_url.text.trim());
    setState(() {
      _testing = true;
      _serverOk = null;
    });
    final ok = await _state.api.health();
    if (mounted) {
      setState(() {
        _testing = false;
        _serverOk = ok;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.xl),
          children: [
            Text(tr('പ്രൊഫൈൽ', 'Profile'), style: AppTypography.h1),
            AppSpacing.gapLg,
            Row(children: [
              Container(
                width: 64,
                height: 64,
                decoration: const BoxDecoration(color: AppColors.primaryLight, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: _state.farmerName.isEmpty
                    ? const Icon(Icons.person_rounded, size: 32, color: AppColors.primary)
                    : Text(_state.farmerName.characters.first.toUpperCase(),
                        style: AppTypography.h1.copyWith(color: AppColors.primary)),
              ),
              AppSpacing.gapMd,
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_state.farmerName.isEmpty ? tr('അതിഥി കർഷകൻ', 'Guest farmer') : _state.farmerName, style: AppTypography.h3),
                  Text(_state.defaultLocation, style: AppTypography.supporting),
                ]),
              ),
            ]),
            AppSpacing.gapLg,
            _group(tr('എന്നെക്കുറിച്ച്', 'About me'), [
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: tr('നിങ്ങളുടെ പേര്', 'Your name'),
                  hintText: tr('ബുക്കിങ്ങുകൾ ഈ പേരിൽ', 'Bookings are saved under this name'),
                  prefixIcon: const Icon(Icons.badge_outlined, color: AppColors.textSecondary),
                ),
                onChanged: (v) => _state.setFarmerName(v.trim()),
              ),
              AppSpacing.gapSm,
              DropdownButtonFormField<String>(
                initialValue: keralaLocations.contains(_state.defaultLocation) ? _state.defaultLocation : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: tr('എന്റെ ജില്ല', 'My district'),
                  prefixIcon: const Icon(Icons.place_outlined, color: AppColors.textSecondary),
                ),
                items: [for (final l in keralaLocations) DropdownMenuItem(value: l, child: Text(l))],
                onChanged: (v) {
                  if (v != null) _state.setDefaultLocation(v);
                },
              ),
            ]),
            _group(tr('ഭാഷ', 'Language'), [
              const LanguageSelector(),
              AppSpacing.gapXs,
              Text(
                tr('Manglish: മലയാളവും English-ഉം ചേർന്ന സംസാരത്തിന്.', 'Manglish: for mixed Malayalam–English speech.'),
                style: AppTypography.caption,
              ),
            ]),
            _group(tr('ശബ്ദം', 'Voice'), [
              _switch(
                icon: Icons.record_voice_over_outlined,
                title: tr('ശബ്ദ മറുപടികൾ', 'Spoken replies'),
                subtitle: tr('വയൽലിങ്ക് മറുപടി ഉറക്കെ വായിക്കും', 'VayalLink reads its answers aloud'),
                value: _state.ttsEnabled,
                onChanged: (v) => _state.setTts(v).then((_) => setState(() {})),
              ),
              const Divider(),
              _switch(
                icon: Icons.wifi_rounded,
                title: tr('ഓൺലൈൻ മോഡ്', 'Online mode'),
                subtitle: tr('ഓഫ് ആയാൽ ബുക്കിങ്ങും ശബ്ദവും തടയും', 'When off, booking and voice are paused'),
                value: _state.online,
                onChanged: (v) => _state.setOnline(v).then((_) => setState(() {})),
              ),
            ]),
            _group(tr('യന്ത്ര ഉടമകൾക്ക്', 'For machinery owners'), [
              Row(children: [
                const Icon(Icons.storefront_rounded, color: AppColors.primary),
                AppSpacing.gapSm,
                Expanded(
                  child: Text(
                    tr('നിങ്ങളുടെ യന്ത്രങ്ങൾ, ലഭ്യത, ബുക്കിങ്ങുകൾ നിയന്ത്രിക്കുക.', 'Manage your machines, availability and booking requests.'),
                    style: AppTypography.supporting.copyWith(color: AppColors.textPrimary),
                  ),
                ),
              ]),
              AppSpacing.gapSm,
              AppButton(
                label: tr('ദാതാവ് മോഡ് തുറക്കുക', 'Open Provider mode'),
                icon: Icons.storefront_outlined,
                variant: AppButtonVariant.tonal,
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ProviderDashboardScreen()),
                ),
              ),
            ]),
            _group(tr('സെർവർ', 'Server connection'), [
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: tr('സെർവർ വിലാസം', 'Backend URL'),
                  hintText: 'http://192.168.1.50:8000',
                  prefixIcon: const Icon(Icons.dns_outlined, color: AppColors.textSecondary),
                ),
                onSubmitted: (_) => _test(),
              ),
              AppSpacing.gapSm,
              AppButton.secondary(
                label: tr('സേവ് ചെയ്ത് പരിശോധിക്കുക', 'Save & test connection'),
                icon: Icons.network_check_rounded,
                loading: _testing,
                onPressed: _test,
              ),
              if (_serverOk != null) ...[
                AppSpacing.gapSm,
                InfoBanner(
                  tone: _serverOk! ? AppColors.success : AppColors.error,
                  icon: _serverOk! ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                  message: _serverOk!
                      ? tr('സെർവർ പ്രവർത്തിക്കുന്നു.', 'Connected — the server is running.')
                      : tr('സെർവറിൽ എത്താനായില്ല. വിലാസം പരിശോധിക്കുക.', "Couldn't reach the server. Check the address."),
                ),
              ],
              AppSpacing.gapXs,
              Text(
                tr('Android എമുലേറ്റർ: http://10.0.2.2:8000 · ഫോൺ: കമ്പ്യൂട്ടറിന്റെ LAN IP.',
                    'Android emulator: http://10.0.2.2:8000 · Phone: your computer\'s LAN IP.'),
                style: AppTypography.caption,
              ),
            ]),
            InfoBanner(
              title: tr('പ്രോട്ടോടൈപ്പ്', 'Prototype'),
              message: tr(
                'ശബ്ദം തിരിച്ചറിയലും ബുക്കിങ്ങും യഥാർത്ഥ സെർവർ വഴിയാണ്. ദാതാക്കളുടെ വിവരം പ്രദർശന ഡാറ്റയാണ്.',
                'Speech recognition and bookings use the real server. Provider listings are demonstration data.',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _group(String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs, left: AppSpacing.xxs),
            child: Semantics(header: true, child: Text(title, style: AppTypography.labelSmall.copyWith(color: AppColors.textSecondary))),
          ),
          AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
        ]),
      );

  Widget _switch({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) =>
      MergeSemantics(
        child: InkWell(
          onTap: () => onChanged(!value),
          borderRadius: AppRadius.mediumAll,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppSpacing.controlHeight),
            child: Row(children: [
              Icon(icon, color: AppColors.primary),
              AppSpacing.gapSm,
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: AppTypography.label),
                  Text(subtitle, style: AppTypography.supporting),
                ]),
              ),
              Switch(value: value, onChanged: onChanged),
            ]),
          ),
        ),
      );
}
