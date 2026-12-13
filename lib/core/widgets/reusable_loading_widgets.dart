import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../theme/app_dimensions.dart';
import '../theme/app_text_styles.dart';

/// Centralized reusable loading indicators and pagination footers.
class ReusableLoadingWidgets {
  ReusableLoadingWidgets._();

  static Widget centeredSpinner({BuildContext? context, String? message}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppDimensions.space24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 32,
              height: 32,
              child: CircularProgressIndicator(
                strokeWidth: 2.8,
                color: AppColors.primary,
              ),
            ),
            if (message != null && message.isNotEmpty) ...[
              const SizedBox(height: AppDimensions.space12),
              Text(
                message,
                style: context != null
                    ? AppTextStyles.tileSubtitle(context)
                    : const TextStyle(color: AppColors.grey, fontSize: 13),
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }

  static Widget paginationFooter({String label = 'Loading more...'}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppDimensions.space14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(width: AppDimensions.space8),
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: AppColors.grey),
          ),
        ],
      ),
    );
  }
}
