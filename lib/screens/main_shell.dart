import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/flags.dart';
import '../core/theme.dart';
import 'account_screen.dart';
import 'community_screen.dart';
import 'home_screen.dart';
import 'insurance_screen.dart';
import 'join_fleet_screen.dart';
import 'learn_screen.dart';
import 'permissions_screen.dart';
import 'trip_screen.dart';
import 'update_required_screen.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});
  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  // Default to Drive (TripScreen) — the app opens directly into the map.
  int _idx = 1;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  void setIndex(int i) => setState(() => _idx = i);

  void openDrawer() => _scaffoldKey.currentState?.openDrawer();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Permissions explainer fires post-frame so MainShell paints first;
    // the user sees the home dashboard in the background when the
    // translucent overlay fades in. The function itself is a no-op when
    // every required permission is already granted, so on subsequent
    // launches with everything in place this costs one async permission
    // check and nothing more.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      // Forced-update gate runs FIRST — an unsupported build must not
      // proceed into fleet join or recording. When triggered it blocks
      // forever (updating relaunches the app); in the up-to-date and
      // fail-open cases it resolves instantly.
      await showUpdateGateIfNeeded(context);
      if (!mounted) return;
      // Fleet join next — without a fleet_id, the upload pipeline
      // silently drops every trip (see lib/services/upload/
      // fleet_join.dart). Permissions overlay would otherwise hide
      // this until the user tried to drive. Both blockers serialise
      // cleanly because each guards on its own pref.
      await showJoinFleetScreenIfNeeded(context);
      if (!mounted) return;
      showPermissionsScreenIfNeeded(context);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Re-check permissions when the app returns to the foreground. If the
  /// user revoked a required permission in system Settings while the app
  /// was backgrounded, the overlay re-appears with the missing one
  /// re-marked Required. The internal `_permissionsDialogShowing` guard
  /// prevents stacking when the overlay is already on screen.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      () async {
        await showUpdateGateIfNeeded(context);
        if (!mounted) return;
        await showJoinFleetScreenIfNeeded(context);
        if (!mounted) return;
        showPermissionsScreenIfNeeded(context);
      }();
    }
  }

  // `_pages` can't be `const` because the children accept callback closures
  // (setIndex / openDrawer) that capture `this`. Built once in initState —
  // IndexedStack keeps the list stable, so the references are fine for the
  // life of the shell.
  late final List<Widget> _pages = [
    HomeScreen(onNavigateTab: setIndex, onMenuTap: openDrawer),
    TripScreen(onMenuTap: openDrawer),
    LearnScreen(onMenuTap: openDrawer),
    CommunityScreen(onMenuTap: openDrawer),
    InsuranceScreen(onMenuTap: openDrawer),
    AccountScreen(onMenuTap: openDrawer),
  ];

  Widget _drawerTile({
    required IconData icon,
    required String label,
    required int index,
  }) {
    final selected = _idx == index;
    return ListTile(
      leading: Icon(icon,
          color: selected ? brandSaffron : primaryText.withValues(alpha: 0.85)),
      title: Text(label,
          style: TextStyle(
              color: selected ? brandSaffron : primaryText,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
      selected: selected,
      onTap: () {
        Navigator.of(context).pop();
        setIndex(index);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    context.watch<LocaleNotifier>();
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: appBg,
      body: IndexedStack(index: _idx, children: _pages),
      drawer: Drawer(
        backgroundColor: cardBg,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                child: driveInLogo(fontSize: 28),
              ),
              Divider(color: primaryText.withValues(alpha: 0.08), height: 1),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  children: [
                    _drawerTile(
                        icon: Icons.home_rounded, label: t('Home'), index: 0),
                    _drawerTile(
                        icon: Icons.map_rounded, label: t('Drive'), index: 1),
                    // Learn / Community / Insurance are placeholder
                    // content — hidden in pilot mode so drivers never
                    // land in a dead end. Pages stay in the IndexedStack
                    // (indices stable); only the entry points vanish.
                    if (!kPilotMode) ...[
                      _drawerTile(
                          icon: Icons.school_rounded,
                          label: t('Learn'),
                          index: 2),
                      _drawerTile(
                          icon: Icons.people_rounded,
                          label: t('Community'),
                          index: 3),
                      _drawerTile(
                          icon: Icons.shield_rounded,
                          label: t('Insurance'),
                          index: 4),
                    ],
                    _drawerTile(
                        icon: Icons.person_rounded,
                        label: t('Profile'),
                        index: 5),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
