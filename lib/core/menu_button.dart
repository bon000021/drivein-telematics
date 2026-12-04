// Hamburger menu button shown in the top-left of every primary screen.
// Tapping it opens MainShell's drawer (the callback is wired by MainShell
// when constructing each page). Designed as a Positioned-friendly child:
// callers wrap it in a Positioned or Align as needed.

import 'package:flutter/material.dart';

class MenuFab extends StatelessWidget {
  final VoidCallback? onTap;
  const MenuFab({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    if (onTap == null) return const SizedBox.shrink();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Container(
          width: 44, height: 44,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.62),
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.18),
              width: 0.5,
            ),
          ),
          child: const Icon(Icons.menu_rounded,
              color: Colors.white, size: 22),
        ),
      ),
    );
  }
}
