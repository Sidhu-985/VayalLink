import 'package:flutter/material.dart';
import 'config/app_state.dart';
import 'core/theme/app_spacing.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/app_bottom_navigation.dart';
import 'features/bookings/my_bookings_screen.dart';
import 'features/home/home_screen.dart';
import 'features/machinery_search/machinery_search_screen.dart';
import 'features/profile/profile_screen.dart';
import 'features/voice_assistant/voice_assistant_screen.dart';

class VayalLinkApp extends StatelessWidget {
  const VayalLinkApp({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) => MaterialApp(
        title: 'VayalLink',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        // Respect the user's text scaling, but cap it so layouts stay usable.
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(textScaler: mq.textScaler.clamp(minScaleFactor: 1, maxScaleFactor: 1.6)),
            child: child!,
          );
        },
        home: const MainShell(),
      ),
    );
  }
}

/// Farmer app shell: Home · Find Services · My Bookings · Profile.
/// The voice assistant and provider dashboard are full-screen experiences
/// pushed on top of this shell.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  static MainShellState? of(BuildContext context) => context.findAncestorStateOfType<MainShellState>();

  @override
  MainShellState createState() => MainShellState();
}

class MainShellState extends State<MainShell> {
  static const home = 0, find = 1, bookings = 2, profile = 3;

  /// Currently visible tab; screens listen to refresh when they appear.
  final ValueNotifier<int> tab = ValueNotifier(home);

  /// Equipment filter preset for Find Services (set by quick categories).
  final ValueNotifier<String?> findEquipment = ValueNotifier(null);

  /// Bumped whenever a booking is created/changed anywhere in the app.
  final ValueNotifier<int> bookingsVersion = ValueNotifier(0);

  final _homeKey = GlobalKey(), _findKey = GlobalKey(), _bookingsKey = GlobalKey(), _profileKey = GlobalKey();

  void goTo(int index) => tab.value = index;

  void openFind({String? equipment}) {
    findEquipment.value = equipment;
    tab.value = find;
  }

  void bookingsChanged() => bookingsVersion.value++;

  Future<void> openVoice({String? prefill}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => VoiceAssistantScreen(prefill: prefill, shell: this)),
    );
  }

  @override
  void dispose() {
    tab.dispose();
    findEquipment.dispose();
    bookingsVersion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild on tab changes AND on settings changes (e.g. language), so
    // every kept-alive tab re-renders its strings.
    return AnimatedBuilder(
      animation: Listenable.merge([tab, AppState.instance]),
      builder: (context, _) => _buildShell(tab.value),
    );
  }

  Widget _buildShell(int index) {
    return Builder(
      builder: (context) => Scaffold(
        // IndexedStack keeps each tab's state; _TabFade adds a subtle
        // fade-and-rise whenever a tab becomes active.
        body: IndexedStack(
          index: index,
          children: [
            // Non-const on purpose: a new instance forces a rebuild on
            // language change while State is preserved.
            _TabFade(active: index == home, child: HomeScreen(key: _homeKey)),
            _TabFade(active: index == find, child: MachinerySearchScreen(key: _findKey)),
            _TabFade(active: index == bookings, child: MyBookingsScreen(key: _bookingsKey)),
            _TabFade(active: index == profile, child: ProfileScreen(key: _profileKey)),
          ],
        ),
        bottomNavigationBar: AppBottomNavigation(
          items: farmerNavItems(),
          currentIndex: index,
          onSelected: goTo,
        ),
      ),
    );
  }
}

class _TabFade extends StatefulWidget {
  const _TabFade({required this.active, required this.child});
  final bool active;
  final Widget child;

  @override
  State<_TabFade> createState() => _TabFadeState();
}

class _TabFadeState extends State<_TabFade> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: AppMotion.normal, value: widget.active ? 1 : 0);
  late final Animation<double> _curve = CurvedAnimation(parent: _c, curve: AppMotion.curve);

  @override
  void didUpdateWidget(covariant _TabFade old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _curve,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.015), end: Offset.zero).animate(_curve),
        child: widget.child,
      ),
    );
  }
}
