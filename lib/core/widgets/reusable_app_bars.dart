import 'package:flutter/material.dart';
import '../router/app_router.dart';
import '../theme/app_colors.dart';
import '../theme/app_dimensions.dart';
import '../theme/app_text_styles.dart';

/// Centralized AppBar builders enforcing uniform toolbar height, safe back navigation,
/// clean avatar placement, ellipsis overflow protection, and consistent spacing.
class ReusableAppBars {
  ReusableAppBars._();

  /// Standard screen AppBar with optional subtitle, safe back button, and bottom hairline.
  static PreferredSizeWidget standard({
    required BuildContext context,
    required String title,
    String? subtitle,
    bool showBackButton = false,
    VoidCallback? onBack,
    List<Widget>? actions,
    PreferredSizeWidget? bottom,
    Color? backgroundColor,
    Color? foregroundColor,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = backgroundColor ??
        (isDark ? AppColors.darkSurface : AppColors.lightSurface);
    final fg = foregroundColor ??
        (isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary);

    return AppBar(
      toolbarHeight: AppDimensions.appBarHeight,
      elevation: 0,
      scrolledUnderElevation: 0.5,
      backgroundColor: bg,
      foregroundColor: fg,
      centerTitle: false,
      automaticallyImplyLeading: false,
      leading: showBackButton
          ? IconButton(
              icon: Icon(Icons.arrow_back_rounded, color: fg),
              tooltip: 'Back',
              onPressed: onBack ?? () => AppNavigation.safePop(context),
            )
          : null,
      titleSpacing: showBackButton ? 4 : AppDimensions.space16,
      title: subtitle != null && subtitle.isNotEmpty
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: AppTextStyles.appBarTitle(context, color: fg),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  subtitle,
                  style: AppTextStyles.appBarSubtitle(
                    context,
                    color: foregroundColor?.withValues(alpha: 0.72),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            )
          : Text(
              title,
              style: AppTextStyles.appBarTitle(context, color: fg),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
      actions: actions != null && actions.isNotEmpty
          ? [...actions, const SizedBox(width: AppDimensions.space4)]
          : null,
      bottom: bottom ??
          PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Divider(
              height: 1,
              thickness: 1,
              color: (isDark ? AppColors.darkBorder : AppColors.lightBorder)
                  .withValues(alpha: 0.6),
            ),
          ),
    );
  }

  /// Modern WhatsApp/Telegram-style conversation AppBar with avatar, title, live status, and safe back.
  static PreferredSizeWidget chat({
    required BuildContext context,
    required Widget avatar,
    required String title,
    required String subtitle,
    bool highlightSubtitle = false,
    VoidCallback? onTitleTap,
    VoidCallback? onBack,
    List<Widget>? actions,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppColors.darkSurface : AppColors.lightSurface;
    final fg = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;

    return AppBar(
      toolbarHeight: AppDimensions.appBarHeight,
      elevation: 0,
      scrolledUnderElevation: 0.5,
      backgroundColor: bg,
      foregroundColor: fg,
      automaticallyImplyLeading: false,
      titleSpacing: 0,
      leading: IconButton(
        icon: Icon(Icons.arrow_back_rounded, color: fg),
        tooltip: 'Back',
        onPressed: onBack ?? () => AppNavigation.safePop(context),
      ),
      title: InkWell(
        onTap: onTitleTap,
        borderRadius: BorderRadius.circular(AppDimensions.radiusSm),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Row(
            children: [
              avatar,
              const SizedBox(width: AppDimensions.space10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: AppTextStyles.chatAppBarTitle(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      subtitle,
                      style: AppTextStyles.appBarSubtitle(
                        context,
                        highlight: highlightSubtitle,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: actions != null && actions.isNotEmpty
          ? [...actions, const SizedBox(width: AppDimensions.space4)]
          : null,
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Divider(
          height: 1,
          thickness: 1,
          color: (isDark ? AppColors.darkBorder : AppColors.lightBorder)
              .withValues(alpha: 0.6),
        ),
      ),
    );
  }

  /// Inline search AppBar for filtering messages inside a conversation.
  static PreferredSizeWidget search({
    required BuildContext context,
    required TextEditingController controller,
    required String hintText,
    required String query,
    required VoidCallback onClose,
    required ValueChanged<String> onChanged,
    required VoidCallback onClear,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppColors.darkSurface : AppColors.lightSurface;
    final fg = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;

    return AppBar(
      toolbarHeight: AppDimensions.appBarHeight,
      elevation: 0,
      backgroundColor: bg,
      foregroundColor: fg,
      automaticallyImplyLeading: false,
      leading: IconButton(
        icon: Icon(Icons.arrow_back_rounded, color: fg),
        tooltip: 'Close search',
        onPressed: onClose,
      ),
      titleSpacing: 0,
      title: TextField(
        controller: controller,
        autofocus: true,
        style: TextStyle(color: fg, fontSize: 15.5),
        decoration: InputDecoration(
          hintText: hintText,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
        ),
        onChanged: onChanged,
      ),
      actions: [
        if (query.isNotEmpty)
          IconButton(
            icon: Icon(Icons.clear_rounded, color: fg),
            tooltip: 'Clear search',
            onPressed: onClear,
          ),
        const SizedBox(width: AppDimensions.space4),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Divider(
          height: 1,
          thickness: 1,
          color: (isDark ? AppColors.darkBorder : AppColors.lightBorder)
              .withValues(alpha: 0.6),
        ),
      ),
    );
  }
}
