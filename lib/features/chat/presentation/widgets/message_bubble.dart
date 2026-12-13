import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/widgets/base64_avatar.dart';
import '../../domain/models/channel_model.dart';
import 'media_viewer/document_bubble_widget.dart';
import 'media_viewer/image_bubble_widget.dart';
import 'media_viewer/video_bubble_widget.dart';
import 'media_viewer/voice_note_bubble_widget.dart';

class MessageBubble extends StatelessWidget {
  final ChatMessageModel message;
  final bool isMe;
  final bool showSenderName;
  final int? currentPartnerId;
  final VoidCallback? onReply;
  final VoidCallback? onForward;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onPin;
  final VoidCallback? onStar;
  final VoidCallback? onRetry;
  final VoidCallback? onTapReplyQuote;
  final Function(String emoji)? onReact;

  const MessageBubble({
    super.key,
    required this.message,
    required this.isMe,
    this.showSenderName = false,
    this.currentPartnerId,
    this.onReply,
    this.onForward,
    this.onEdit,
    this.onDelete,
    this.onPin,
    this.onStar,
    this.onRetry,
    this.onTapReplyQuote,
    this.onReact,
  });

  void _showContextMenu(BuildContext context) {
    HapticFeedback.mediumImpact();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canInteract = !message.isDeleted && !message.isFailed;

    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Quick Emoji Reactions Row (highlights user's active reactions)
              if (canInteract && onReact != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: ['👍', '❤️', '😂', '😮', '😢', '🙏', '🔥'].map((
                      emoji,
                    ) {
                      final detail = message.reactionDetails[emoji];
                      final isSelected =
                          detail != null &&
                          detail.hasReacted(currentPartnerId);
                      return InkWell(
                        onTap: () {
                          Navigator.pop(ctx);
                          onReact?.call(emoji);
                        },
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? AppColors.primary.withValues(alpha: 0.18)
                                : Colors.transparent,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            emoji,
                            style: const TextStyle(fontSize: 24),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const Divider(height: 1),
              ],

              if (message.isFailed && onRetry != null)
                ListTile(
                  leading: const Icon(
                    Icons.refresh_rounded,
                    color: AppColors.primary,
                  ),
                  title: const Text('Retry Send'),
                  onTap: () {
                    Navigator.pop(ctx);
                    onRetry?.call();
                  },
                ),

              if (canInteract && onReply != null)
                ListTile(
                  leading: const Icon(
                    Icons.reply_rounded,
                    color: AppColors.primary,
                  ),
                  title: const Text('Reply'),
                  onTap: () {
                    Navigator.pop(ctx);
                    onReply?.call();
                  },
                ),

              if (!message.isDeleted && message.cleanBody.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.copy_rounded),
                  title: const Text('Copy Text'),
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: message.cleanBody));
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Message copied to clipboard'),
                      ),
                    );
                  },
                ),

              if (canInteract && onForward != null)
                ListTile(
                  leading: const Icon(Icons.forward_rounded),
                  title: const Text('Forward'),
                  onTap: () {
                    Navigator.pop(ctx);
                    onForward?.call();
                  },
                ),

              if (canInteract &&
                  isMe &&
                  message.cleanBody.isNotEmpty &&
                  message.id > 0 &&
                  onEdit != null)
                ListTile(
                  leading: const Icon(
                    Icons.edit_outlined,
                    color: AppColors.accentTeal,
                  ),
                  title: const Text('Edit Message'),
                  onTap: () {
                    Navigator.pop(ctx);
                    onEdit?.call();
                  },
                ),

              if (canInteract && message.id > 0 && onPin != null)
                ListTile(
                  leading: Icon(
                    message.isPinned
                        ? Icons.push_pin_rounded
                        : Icons.push_pin_outlined,
                    color: AppColors.accentOrange,
                  ),
                  title: Text(message.isPinned ? 'Unpin Message' : 'Pin Message'),
                  onTap: () {
                    Navigator.pop(ctx);
                    onPin?.call();
                  },
                ),

              if (canInteract && message.id > 0 && onStar != null)
                ListTile(
                  leading: Icon(
                    message.isStarred
                        ? Icons.star_rounded
                        : Icons.star_outline_rounded,
                    color: Colors.amber,
                  ),
                  title: Text(
                    message.isStarred ? 'Remove Star' : 'Star Message',
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    onStar?.call();
                  },
                ),

              if (isMe && !message.isDeleted && onDelete != null)
                ListTile(
                  leading: const Icon(
                    Icons.delete_outline_rounded,
                    color: AppColors.error,
                  ),
                  title: Text(
                    message.isFailed ? 'Remove Failed Message' : 'Delete Message',
                    style: const TextStyle(color: AppColors.error),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    onDelete?.call();
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  void _showReactorsSheet(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reactions = message.effectiveReactions;
    if (reactions.isEmpty) return;

    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.lightBorder,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const Text(
                  'Reactions',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                ...reactions.entries.map((entry) {
                  final detail = message.reactionDetails[entry.key];
                  final names = detail?.partnerNames ?? const <String>[];
                  final hasMe =
                      detail != null && detail.hasReacted(currentPartnerId);
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Text(
                      entry.key,
                      style: const TextStyle(fontSize: 24),
                    ),
                    title: Text(
                      names.isNotEmpty
                          ? names.join(', ')
                          : '${entry.value} ${entry.value == 1 ? 'reaction' : 'reactions'}',
                      style: const TextStyle(fontSize: 14),
                    ),
                    subtitle: hasMe
                        ? const Text(
                            'Tap to remove your reaction',
                            style: TextStyle(fontSize: 11),
                          )
                        : null,
                    trailing: Text(
                      '${entry.value}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      onReact?.call(entry.key);
                    },
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildStatusIcon() {
    switch (message.deliveryStatus) {
      case 'sending':
        return const Icon(
          Icons.access_time_rounded,
          size: 13,
          color: Colors.white70,
        );
      case 'failed':
        return const Icon(
          Icons.error_outline_rounded,
          size: 14,
          color: Colors.amberAccent,
        );
      case 'sent':
        return const Icon(Icons.check_rounded, size: 14, color: Colors.white70);
      case 'delivered':
        return const Icon(
          Icons.done_all_rounded,
          size: 14,
          color: Colors.white70,
        );
      case 'read':
        return const Icon(
          Icons.done_all_rounded,
          size: 14,
          color: Colors.lightBlueAccent,
        );
      default:
        return const Icon(Icons.check_rounded, size: 14, color: Colors.white70);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cleanBody = message.cleanBody;
    final reactions = message.effectiveReactions;
    final maxBubbleWidth = math.min(
      MediaQuery.of(context).size.width * 0.78,
      520.0,
    );

    final bubbleRow = Padding(
      padding: EdgeInsets.only(
        top: 3,
        bottom: reactions.isNotEmpty ? 16 : 3,
      ),
      child: GestureDetector(
        onLongPress: () => _showContextMenu(context),
        child: Row(
          mainAxisAlignment: isMe
              ? MainAxisAlignment.end
              : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (!isMe && showSenderName) ...[
              Base64Avatar(
                base64String: message.author.avatar,
                fallbackText: message.author.name,
                radius: 14,
              ),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    constraints: BoxConstraints(maxWidth: maxBubbleWidth),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      gradient: isMe ? AppColors.buttonGradient : null,
                      color: isMe
                          ? null
                          : (isDark
                                ? AppColors.darkSurfaceElevated
                                : AppColors.lightSurfaceElevated),
                      borderRadius: BorderRadius.only(
                        topLeft: const Radius.circular(16),
                        topRight: const Radius.circular(16),
                        bottomLeft: Radius.circular(isMe ? 16 : 4),
                        bottomRight: Radius.circular(isMe ? 4 : 16),
                      ),
                      border: isMe
                          ? null
                          : Border.all(
                              color: isDark
                                  ? AppColors.darkBorder
                                  : AppColors.lightBorder,
                            ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: isDark ? 0.2 : 0.04,
                          ),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: isMe
                          ? CrossAxisAlignment.end
                          : CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Forwarded label
                        if (message.isForwarded && !message.isDeleted) ...[
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.shortcut_rounded,
                                size: 13,
                                color: isMe ? Colors.white70 : AppColors.grey,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Forwarded',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontStyle: FontStyle.italic,
                                  color: isMe ? Colors.white70 : AppColors.grey,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                        ],

                        // Group Sender Name
                        if (!isMe && showSenderName) ...[
                          Text(
                            message.author.name,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primary,
                            ),
                          ),
                          const SizedBox(height: 4),
                        ],

                        // Reply Quote Box
                        if (!message.isDeleted &&
                            message.replyToText != null &&
                            message.replyToText!.isNotEmpty) ...[
                          GestureDetector(
                            onTap: onTapReplyQuote,
                            child: Container(
                              padding: const EdgeInsets.all(8),
                              margin: const EdgeInsets.only(bottom: 6),
                              decoration: BoxDecoration(
                                color: isMe
                                    ? Colors.black.withValues(alpha: 0.16)
                                    : (isDark
                                          ? Colors.black26
                                          : Colors.black.withValues(
                                              alpha: 0.05,
                                            )),
                                borderRadius: BorderRadius.circular(8),
                                border: Border(
                                  left: BorderSide(
                                    color: isMe
                                        ? Colors.white
                                        : AppColors.primary,
                                    width: 3,
                                  ),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (message.replyToAuthor != null)
                                    Text(
                                      message.replyToAuthor!,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: isMe
                                            ? Colors.white
                                            : AppColors.primary,
                                      ),
                                    ),
                                  Text(
                                    message.replyToText!,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: isMe
                                          ? Colors.white70
                                          : AppColors.grey,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],

                        // Deleted Placeholder OR Attachments + Body
                        if (message.isDeleted)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.block_rounded,
                                size: 14,
                                color: isMe ? Colors.white70 : AppColors.grey,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'This message was deleted',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontStyle: FontStyle.italic,
                                  color: isMe ? Colors.white70 : AppColors.grey,
                                ),
                              ),
                            ],
                          )
                        else ...[
                          if (message.attachments.isNotEmpty) ...[
                            ...message.attachments.map((att) {
                              if (att.isImage) {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: ImageBubbleWidget(
                                    attachment: att,
                                    isMe: isMe,
                                    uploadProgress: message.uploadProgress,
                                  ),
                                );
                              } else if (att.isVideo) {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: VideoBubbleWidget(
                                    attachment: att,
                                    isMe: isMe,
                                    uploadProgress: message.uploadProgress,
                                  ),
                                );
                              } else if (att.isAudio) {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: VoiceNoteBubbleWidget(
                                    attachment: att,
                                    isMe: isMe,
                                  ),
                                );
                              } else {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: DocumentBubbleWidget(
                                    attachment: att,
                                    isMe: isMe,
                                    uploadProgress: message.uploadProgress,
                                  ),
                                );
                              }
                            }),
                          ],
                          if (cleanBody.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                cleanBody,
                                style: TextStyle(
                                  fontSize: 15,
                                  color: isMe
                                      ? Colors.white
                                      : (isDark
                                            ? AppColors.darkTextPrimary
                                            : AppColors.lightTextPrimary),
                                  height: 1.35,
                                ),
                              ),
                            ),
                        ],

                        const SizedBox(height: 4),

                        // Metadata Footer: Pin/Star/Edited + Timestamp + Status Ticks
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (message.isPinned && !message.isDeleted) ...[
                              Icon(
                                Icons.push_pin_rounded,
                                size: 11,
                                color: isMe ? Colors.white70 : AppColors.grey,
                              ),
                              const SizedBox(width: 3),
                            ],
                            if (message.isStarred && !message.isDeleted) ...[
                              Icon(
                                Icons.star_rounded,
                                size: 12,
                                color: isMe ? Colors.amberAccent : Colors.amber,
                              ),
                              const SizedBox(width: 3),
                            ],
                            if (message.isEdited && !message.isDeleted) ...[
                              Text(
                                'edited ',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontStyle: FontStyle.italic,
                                  color: isMe
                                      ? Colors.white70
                                      : AppColors.grey,
                                ),
                              ),
                            ],
                            Text(
                              DateTimeUtils.formatMessageTime(message.date),
                              style: TextStyle(
                                fontSize: 11,
                                color: isMe
                                    ? Colors.white.withValues(alpha: 0.78)
                                    : (isDark
                                          ? AppColors.darkTextSecondary
                                          : AppColors.lightTextSecondary),
                              ),
                            ),
                            if (isMe) ...[
                              const SizedBox(width: 4),
                              _buildStatusIcon(),
                            ],
                          ],
                        ),

                        // Inline Retry tap bar for failed sends
                        if (message.isFailed && onRetry != null) ...[
                          const SizedBox(height: 4),
                          GestureDetector(
                            onTap: onRetry,
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.refresh_rounded,
                                  size: 13,
                                  color: Colors.amberAccent,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  'Failed — Tap to retry',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.amberAccent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  // Interactive Reactions Pill (properly spaced via bottom padding above)
                  if (reactions.isNotEmpty && !message.isDeleted)
                    Positioned(
                      bottom: -14,
                      right: isMe ? 8 : null,
                      left: isMe ? null : 8,
                      child: GestureDetector(
                        onTap: () => _showReactorsSheet(context),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkSurface
                                : Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isDark
                                  ? AppColors.darkBorder
                                  : AppColors.lightBorder,
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Colors.black12,
                                blurRadius: 3,
                                offset: Offset(0, 1),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: reactions.entries.map((entry) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                child: Text(
                                  '${entry.key}${entry.value > 1 ? ' ${entry.value}' : ''}',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    // Swipe right to reply (WhatsApp gesture)
    if (onReply == null || message.isDeleted || message.isFailed) {
      return bubbleRow;
    }

    return Dismissible(
      key: ValueKey('swipe_reply_${message.id}'),
      direction: DismissDirection.startToEnd,
      confirmDismiss: (_) async {
        HapticFeedback.lightImpact();
        onReply?.call();
        return false; // Snap back without removing message
      },
      background: Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 16),
        child: const Icon(
          Icons.reply_rounded,
          color: AppColors.primary,
          size: 22,
        ),
      ),
      child: bubbleRow,
    );
  }
}
