import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_dimensions.dart';
import '../../domain/models/channel_model.dart';

/// Standard reaction emoji set required across direct and group messages.
class ReactionEmojiConstants {
  ReactionEmojiConstants._();

  static const List<String> quickEmojis = <String>[
    '👍',
    '❤️',
    '😂',
    '😮',
    '😢',
    '🙏',
    '🔥',
    '👏',
    '🎉',
  ];
}

/// Modern horizontal emoji picker bar shown on long-press or quick-react trigger.
/// Highlights emojis already selected by the current user and scrolls smoothly on narrow devices.
class ReactionPickerBar extends StatelessWidget {
  final Map<String, MessageReactionDetail> reactionDetails;
  final int? currentPartnerId;
  final ValueChanged<String> onSelectEmoji;

  const ReactionPickerBar({
    super.key,
    required this.reactionDetails,
    required this.currentPartnerId,
    required this.onSelectEmoji,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimensions.space12,
        vertical: AppDimensions.space10,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: ReactionEmojiConstants.quickEmojis.map((emoji) {
          final detail = reactionDetails[emoji];
          final isSelected =
              detail != null && detail.hasReacted(currentPartnerId);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Semantics(
              button: true,
              selected: isSelected,
              label: isSelected ? 'Remove $emoji reaction' : 'React with $emoji',
              child: InkWell(
                onTap: () => onSelectEmoji(emoji),
                borderRadius: BorderRadius.circular(24),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutBack,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? AppColors.primary.withValues(alpha: isDark ? 0.30 : 0.16)
                        : Colors.transparent,
                    shape: BoxShape.circle,
                    border: isSelected
                        ? Border.all(color: AppColors.primary, width: 1.5)
                        : null,
                  ),
                  child: AnimatedScale(
                    scale: isSelected ? 1.12 : 1.0,
                    duration: const Duration(milliseconds: 180),
                    child: Text(
                      emoji,
                      style: const TextStyle(fontSize: 24),
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

/// Animated, aligned reaction chips displayed beneath a message bubble.
/// Highlights the current user's selected reactions and prevents duplicate chips.
class MessageReactionsRow extends StatelessWidget {
  final ChatMessageModel message;
  final bool isMe;
  final int? currentPartnerId;
  final ValueChanged<String>? onTapReaction;
  final VoidCallback? onLongPressReactions;

  const MessageReactionsRow({
    super.key,
    required this.message,
    required this.isMe,
    required this.currentPartnerId,
    this.onTapReaction,
    this.onLongPressReactions,
  });

  @override
  Widget build(BuildContext context) {
    final reactions = message.effectiveReactions;
    if (reactions.isEmpty || message.isDeleted) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final entries = reactions.entries
        .where((e) => e.key.trim().isNotEmpty && e.value > 0)
        .toList();
    if (entries.isEmpty) return const SizedBox.shrink();

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.only(
          top: 4,
          left: isMe ? 24 : 6,
          right: isMe ? 6 : 24,
        ),
        child: Wrap(
          alignment: isMe ? WrapAlignment.end : WrapAlignment.start,
          spacing: 5,
          runSpacing: 4,
          children: entries.map((entry) {
            final detail = message.reactionDetails[entry.key];
            final isSelected =
                detail != null && detail.hasReacted(currentPartnerId);

            return AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              transitionBuilder: (child, anim) =>
                  ScaleTransition(scale: anim, child: child),
              child: GestureDetector(
                key: ValueKey('rx_${message.id}_${entry.key}_${entry.value}_$isSelected'),
                onTap: () => onTapReaction?.call(entry.key),
                onLongPress: onLongPressReactions,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? AppColors.primary.withValues(alpha: isDark ? 0.28 : 0.14)
                        : (isDark
                              ? AppColors.darkSurfaceElevated
                              : AppColors.lightSurface),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isSelected
                          ? AppColors.primary
                          : (isDark
                                ? AppColors.darkBorder
                                : AppColors.lightBorder),
                      width: isSelected ? 1.25 : 1.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.22 : 0.05,
                        ),
                        blurRadius: 3,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        entry.key,
                        style: const TextStyle(fontSize: 13),
                      ),
                      if (entry.value > 0) ...[
                        const SizedBox(width: 4),
                        Text(
                          '${entry.value}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: isSelected
                                ? AppColors.primary
                                : (isDark
                                      ? AppColors.darkTextPrimary
                                      : AppColors.lightTextPrimary),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}
