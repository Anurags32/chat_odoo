import 'package:flutter/widgets.dart';

/// Centralized spacing, sizing, border radius, and responsive breakpoint tokens.
class AppDimensions {
  AppDimensions._();

  // ── Spacing Scale ────────────────────────────────────────────────────────
  static const double space2 = 2.0;
  static const double space4 = 4.0;
  static const double space6 = 6.0;
  static const double space8 = 8.0;
  static const double space10 = 10.0;
  static const double space12 = 12.0;
  static const double space14 = 14.0;
  static const double space16 = 16.0;
  static const double space20 = 20.0;
  static const double space24 = 24.0;
  static const double space32 = 32.0;

  // ── Radii ────────────────────────────────────────────────────────────────
  static const double radiusSm = 8.0;
  static const double radiusMd = 12.0;
  static const double radiusLg = 16.0;
  static const double radiusXl = 20.0;
  static const double radiusPill = 24.0;

  // ── Standard Component Dimensions ────────────────────────────────────────
  static const double appBarHeight = 56.0;
  static const double avatarSm = 16.0;
  static const double avatarMd = 20.0;
  static const double avatarLg = 26.0;
  static const double iconSm = 18.0;
  static const double iconMd = 22.0;
  static const double iconLg = 24.0;
  static const double minTouchTarget = 44.0;

  // ── Responsive Breakpoints ───────────────────────────────────────────────
  static const double compactPhoneMaxWidth = 380.0;
  static const double tabletMinWidth = 720.0;
  static const double desktopMinWidth = 1080.0;
  static const double maxChatBubbleWidth = 520.0;
  static const double maxFormWidth = 460.0;
  static const double maxContentWidth = 720.0;

  // ── Standard Padding Helpers ─────────────────────────────────────────────
  static const EdgeInsets screenPadding = EdgeInsets.symmetric(
    horizontal: space16,
    vertical: space12,
  );
  static const EdgeInsets cardPadding = EdgeInsets.all(space16);
  static const EdgeInsets listTilePadding = EdgeInsets.symmetric(
    horizontal: space16,
    vertical: space8,
  );
}
