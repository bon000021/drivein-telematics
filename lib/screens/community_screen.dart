// Community safety map. Renders a full-bleed GoogleMap with a header pill
// and legend. Pre-launch state: the header carries a "COMING SOON" badge
// matching the insurance screen's treatment, and the legend names the
// feature without implying it's already live (was previously a green
// "Live" dot + "waiting for the backend" copy, which over-promised).
//
// Depends on ThemeNotifier (via context.watch) so the map restyles when the
// user flips light/dark mode without needing to rebuild the shell.

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:provider/provider.dart';

import '../core/menu_button.dart';
import '../core/theme.dart';

class CommunityScreen extends StatelessWidget {
  final VoidCallback? onMenuTap;
  const CommunityScreen({super.key, this.onMenuTap});

  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    return Scaffold(
      backgroundColor: appBg,
      body: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(children: [
              GoogleMap(
                initialCameraPosition: const CameraPosition(
                    target: LatLng(20.5937, 78.9629), zoom: 5),
                style: activeMapStyle,
                myLocationEnabled: false,
                myLocationButtonEnabled: false,
                zoomControlsEnabled: false,
                mapToolbarEnabled: false,
                onMapCreated: (_) {},
              ),
              // Header pill (offset right of the hamburger)
              Positioned(
                top: 18, left: 68, right: 16,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: Colors.white.withValues(alpha: 0.10),
                        width: 0.5),
                  ),
                  child: Row(children: [
                    Icon(Icons.people_rounded, color: primaryText, size: 18),
                    const SizedBox(width: 8),
                    Text('Community Safety Map',
                        style: TextStyle(color: primaryText, fontSize: 14,
                            fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text('COMING SOON',
                          style: TextStyle(color: Colors.white, fontSize: 10,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.2)),
                    ),
                  ]),
                ),
              ),
              // Legend row at bottom
              Positioned(
                bottom: 20, left: 16, right: 16,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: Colors.white.withValues(alpha: 0.10),
                        width: 0.5),
                  ),
                  child: Text(
                    'Coming soon — see safety reports from other DriveIn users on this map.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: labelText, fontSize: 11, height: 1.5),
                  ),
                ),
              ),
              // Hamburger menu — top-left, opens MainShell drawer
              Positioned(top: 12, left: 12, child: MenuFab(onTap: onMenuTap)),
            ]),
          ),
        ),
      ),
    );
  }
}
