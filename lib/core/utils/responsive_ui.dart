import 'package:flutter/material.dart';

/// Universal responsive layout helpers to prevent overflows across all Android/iOS screen sizes
/// and system font-size settings.
class ResponsiveUI {
  ResponsiveUI._();

  static double screenWidth(BuildContext context) => MediaQuery.sizeOf(context).width;

  static bool isCompact(BuildContext context) => screenWidth(context) < 360;

  static bool isTablet(BuildContext context) => screenWidth(context) >= 600;

  static int gridColumns(
    BuildContext context, {
    int compact = 2,
    int normal = 2,
    int tablet = 3,
  }) {
    final width = screenWidth(context);
    if (width >= 600) return tablet;
    if (width < 360) return compact;
    return normal;
  }

  /// Safe aspect ratio for 2-column property listing cards (taller on narrow screens)
  static double propertyCardAspectRatio(BuildContext context) {
    final width = screenWidth(context);
    if (width < 340) return 0.54;
    if (width < 380) return 0.58;
    return 0.63;
  }

  /// Safe aspect ratio for Property Overview spec cards
  static double specGridAspectRatio(BuildContext context) {
    final width = screenWidth(context);
    if (width < 360) return 0.92;
    return 0.86;
  }

  /// Safe aspect ratio for sub-category selection tiles in Post Property Wizard
  static double subCategoryAspectRatio(BuildContext context) {
    final width = screenWidth(context);
    if (width < 360) return 1.85;
    return 2.15;
  }
}
