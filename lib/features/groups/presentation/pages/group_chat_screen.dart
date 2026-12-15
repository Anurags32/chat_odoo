import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/entitlements/premium_entitlement.dart';
import '../../../../core/entitlements/premium_upgrade_dialog.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/storage/storage_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/widgets/empty_state_widget.dart';
import '../../../../core/widgets/reusable_app_bars.dart';
import '../../../../core/widgets/reusable_error_widgets.dart';
import '../../../../core/widgets/reusable_loading_widgets.dart';
import '../../../call/data/models/call_model.dart';
import '../../../chat/data/providers/conversations_provider.dart';
import '../../../chat/domain/models/channel_model.dart';
import '../../../chat/presentation/pages/shared_media_screen.dart';
import '../../../chat/presentation/widgets/chat_input.dart';
import '../../../chat/presentation/widgets/forward_message_sheet.dart';
import '../../../chat/presentation/widgets/message_bubble.dart';
import '../../../chat/presentation/widgets/typing_indicator_bubble.dart';
import '../../data/providers/group_api_provider.dart';
import '../../domain/models/group_model.dart';
import 'view_members_screen.dart';

class GroupChatScreen extends ConsumerStatefulWidget {
  final GroupModel group;

  const GroupChatScreen({super.key, required this.group});

  @override
  ConsumerState<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends ConsumerState<GroupChatScreen> {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();

  bool _isSearching = false;
  String _searchQuery = '';
  bool _showScrollToBottom = false;
  ChatMessageModel? _replyingToMessage;
  ChatMessageModel? _editingMessage;
  int? _myPartnerId;
  int _prevCount = 0;
  int? _highlightedMessageId;
  Timer? _highlightTimer;
  final Map<int, GlobalKey> _messageKeys = {};

  String get _convKey =>
      ConversationsMetaState.groupKey(widget.group.channelId);

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);

    Future.microtask(() async {
      _myPartnerId = await StorageService.instance.getPartnerId();
      if (!mounted) return;
      await ref
          .read(groupMessagesProvider.notifier)
          .loadMessages(widget.group.channelId);
      if (!mounted) return;
      final refreshedPid = await StorageService.instance.getPartnerId();
      if (refreshedPid != null &&
          refreshedPid > 0 &&
          refreshedPid != _myPartnerId &&
          mounted) {
        setState(() => _myPartnerId = refreshedPid);
      }
      final msgs = ref.read(groupMessagesProvider).messages;
      final lastId = msgs.isNotEmpty ? msgs.last.id : null;
      ref
          .read(conversationsMetaProvider.notifier)
          .setActiveChannel(
            widget.group.channelId,
            convKey: _convKey,
            lastMessageId: (lastId != null && lastId > 0) ? lastId : null,
          );
      ref
          .read(groupApiProvider.notifier)
          .clearGroupUnread(widget.group.channelId);
    });
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _messageController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _cleanupOnExit() {
    ref.read(conversationsMetaProvider.notifier).setActiveChannel(null);
    ref.read(groupMessagesProvider.notifier).clearMessages();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final shouldShow = pos.pixels > 200;
    if (shouldShow != _showScrollToBottom) {
      setState(() => _showScrollToBottom = shouldShow);
    }
    if (pos.pixels >= pos.maxScrollExtent - 200 && pos.maxScrollExtent > 0) {
      ref.read(groupMessagesProvider.notifier).loadOlderMessages();
    }
  }

  void _scrollToBottom() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0.0,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
      );
    }
  }

  String? _replyPreviewText(ChatMessageModel? reply) {
    if (reply == null) return null;
    if (reply.cleanBody.isNotEmpty) return reply.cleanBody;
    if (reply.attachments.isNotEmpty) {
      return ChatMessageModel.describeAttachmentPreview(
        reply.attachments.first,
      );
    }
    return null;
  }

  void _scrollToRepliedMessage(
    int targetId,
    List<ChatMessageModel> reversedMessages,
  ) {
    final targetIdx = reversedMessages.indexWhere((m) => m.id == targetId);
    if (targetIdx == -1) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Original message is older — scroll up to load it.'),
            duration: Duration(seconds: 2),
          ),
        );
      }
      return;
    }

    final targetKey = _messageKeys[targetId];
    if (targetKey?.currentContext != null) {
      Scrollable.ensureVisible(
        targetKey!.currentContext!,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        alignment: 0.5,
      );
    } else if (_scrollController.hasClients && reversedMessages.length > 1) {
      final ratio = targetIdx / (reversedMessages.length - 1);
      final targetOffset =
          (ratio * _scrollController.position.maxScrollExtent).clamp(
            0.0,
            _scrollController.position.maxScrollExtent,
          );
      _scrollController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    }

    _highlightTimer?.cancel();
    setState(() => _highlightedMessageId = targetId);
    _highlightTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _highlightedMessageId = null);
    });
  }

  Future<void> _handleSendOrEdit() async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;

    if (_editingMessage != null) {
      final id = _editingMessage!.id;
      _messageController.clear();
      setState(() => _editingMessage = null);
      await ref.read(groupMessagesProvider.notifier).editMessage(id, text);
      return;
    }

    final reply = _replyingToMessage;
    _messageController.clear();
    setState(() => _replyingToMessage = null);

    final ok = await ref
        .read(groupMessagesProvider.notifier)
        .sendMessage(
          channelId: widget.group.channelId,
          body: text,
          replyToText: _replyPreviewText(reply),
          replyToAuthor: reply?.author.name,
          replyToId: reply?.id,
        );

    if (ok) {
      ref
          .read(conversationsMetaProvider.notifier)
          .recordSummary(
            convKey: _convKey,
            preview: 'You: $text',
            timestamp: DateTime.now(),
            senderName: 'You',
            channelId: widget.group.channelId,
          );
      _scrollToBottom();
    }
  }

  Future<void> _sendAttachment(
    MessageAttachment attachment, {
    String? caption,
  }) async {
    final reply = _replyingToMessage;
    setState(() => _replyingToMessage = null);

    final ok = await ref
        .read(groupMessagesProvider.notifier)
        .sendMessage(
          channelId: widget.group.channelId,
          body: caption ?? '',
          attachments: [attachment],
          replyToText: _replyPreviewText(reply),
          replyToAuthor: reply?.author.name,
          replyToId: reply?.id,
        );
    if (ok) {
      ref
          .read(conversationsMetaProvider.notifier)
          .recordSummary(
            convKey: _convKey,
            preview: 'You: 📎 ${attachment.filename}',
            timestamp: DateTime.now(),
            senderName: 'You',
            channelId: widget.group.channelId,
          );
      _scrollToBottom();
    }
  }

  Future<void> _sendMultipleAttachments(
    List<MessageAttachment> attachments,
  ) async {
    for (final att in attachments) {
      await _sendAttachment(att);
    }
  }

  void _confirmDelete(int messageId) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Message?'),
        content: const Text(
          'This will remove the message in Odoo according to group permissions.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              ref.read(groupMessagesProvider.notifier).deleteMessage(messageId);
            },
            child: const Text(
              'Delete',
              style: TextStyle(color: AppColors.error),
            ),
          ),
        ],
      ),
    );
  }

  void _startGroupCall(GroupModel liveGroup, CallType type) {
    final entitlement = ref.read(premiumEntitlementProvider);
    if (!entitlement.canUseGroupCalls) {
      PremiumUpgradeDialog.show(context, featureName: 'Group Calling');
      return;
    }

    final memberNames =
        liveGroup.members?.map((m) => m.name).toList() ?? <String>[];
    context.push(
      AppRouter.groupCall,
      extra: {
        'channel_id': liveGroup.channelId,
        'channel_name': liveGroup.name,
        'call_type': type,
        'members': memberNames,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final messagesState = ref.watch(groupMessagesProvider);
    final groupsState = ref.watch(groupApiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final liveGroup = groupsState.groups.firstWhere(
      (g) => g.channelId == widget.group.channelId,
      orElse: () => widget.group,
    );

    ref.listen<GroupMessagesState>(groupMessagesProvider, (prev, next) {
      if (next.error != null && next.error != prev?.error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(next.error!),
            backgroundColor: AppColors.error,
          ),
        );
        ref.read(groupMessagesProvider.notifier).clearError();
      }
      if (next.messages.length > _prevCount && _prevCount > 0) {
        if (_scrollController.hasClients && _scrollController.offset < 150) {
          _scrollToBottom();
        }
      }
      _prevCount = next.messages.length;
    });

    final chatMessages = messagesState.messages;
    final pinned = messagesState.pinnedMessages;

    final filteredMessages = _searchQuery.isEmpty
        ? chatMessages
        : chatMessages
              .where(
                (m) => m.cleanBody.toLowerCase().contains(
                  _searchQuery.toLowerCase(),
                ),
              )
              .toList();

    final reversedMessages = filteredMessages.reversed.toList();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _cleanupOnExit();
          return;
        }
        if (_isSearching) {
          setState(() {
            _isSearching = false;
            _searchQuery = '';
            _searchController.clear();
          });
          return;
        }
        _cleanupOnExit();
        AppNavigation.safePop(context);
      },
      child: Scaffold(
        backgroundColor: isDark ? AppColors.darkBg : AppColors.lightBg,
        appBar: _buildAppBar(liveGroup, messagesState, isDark),
        body: Stack(
          children: [
            Column(
              children: [
                if (pinned.isNotEmpty && !_isSearching)
                  _buildPinnedBanner(pinned.last, isDark),
                Expanded(
                  child: messagesState.isLoading && chatMessages.isEmpty
                      ? ReusableLoadingWidgets.centeredSpinner(
                          context: context,
                          message: 'Loading group messages...',
                        )
                      : messagesState.error != null && chatMessages.isEmpty
                      ? ReusableErrorWidgets.errorState(
                          context: context,
                          title: 'Unable to Load Group Chat',
                          message: messagesState.error!,
                          onRetry: () => ref
                              .read(groupMessagesProvider.notifier)
                              .loadMessages(widget.group.channelId),
                        )
                      : filteredMessages.isEmpty
                      ? EmptyStateWidget(
                          icon: Icons.group_outlined,
                          title: _searchQuery.isNotEmpty
                              ? 'No Messages Found'
                              : 'No Group Messages Yet',
                          subtitle: _searchQuery.isNotEmpty
                              ? 'No messages match "$_searchQuery"'
                              : 'Send the first message to ${liveGroup.name}!',
                        )
                      : _buildReverseMessagesList(
                          reversedMessages,
                          messagesState,
                          isDark,
                        ),
                ),

                if (messagesState.typingNames.isNotEmpty)
                  TypingIndicatorBubble(
                    label: messagesState.typingNames.length == 1
                        ? '${messagesState.typingNames.first} is typing'
                        : '${messagesState.typingNames.take(2).join(', ')} are typing',
                  ),

                ChatInput(
                  controller: _messageController,
                  enabled: !messagesState.isLoading,
                  replyingToMessage: _replyingToMessage,
                  onCancelReply: () =>
                      setState(() => _replyingToMessage = null),
                  editingMessage: _editingMessage,
                  onCancelEdit: () {
                    _messageController.clear();
                    setState(() => _editingMessage = null);
                  },
                  onTypingChanged: (hasText) => ref
                      .read(groupMessagesProvider.notifier)
                      .onUserTypingChanged(hasText),
                  onSend: _handleSendOrEdit,
                  onSendAttachment: _sendAttachment,
                  onSendMultipleAttachments: _sendMultipleAttachments,
                ),
              ],
            ),
            if (_showScrollToBottom)
              Positioned(
                right: 16,
                bottom: 84,
                child: FloatingActionButton.small(
                  heroTag: 'group_scroll_to_bottom_fab',
                  backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
                  elevation: 4,
                  onPressed: _scrollToBottom,
                  child: const Icon(
                    Icons.keyboard_double_arrow_down_rounded,
                    color: AppColors.primary,
                    size: 22,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPinnedBanner(ChatMessageModel pinnedMsg, bool isDark) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        border: Border(
          bottom: BorderSide(
            color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
          ),
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.push_pin_rounded, size: 16, color: AppColors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Pinned by ${pinnedMsg.author.name}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
                Text(
                  pinnedMsg.cleanBody.isNotEmpty
                      ? pinnedMsg.cleanBody
                      : (pinnedMsg.attachments.isNotEmpty
                            ? '📎 ${pinnedMsg.attachments.first.filename}'
                            : ''),
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.lightTextSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmClearChat() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Group Chat'),
        content: const Text(
          'Hide all current messages in this group on this device? Messages on Odoo for other group members will not be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear Chat'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await ref.read(groupMessagesProvider.notifier).clearChatHistoryLocally();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Group chat cleared on this device')),
        );
      }
    }
  }

  PreferredSizeWidget _buildAppBar(
    GroupModel liveGroup,
    GroupMessagesState messagesState,
    bool isDark,
  ) {
    if (_isSearching) {
      return ReusableAppBars.search(
        context: context,
        controller: _searchController,
        hintText: 'Search in group...',
        query: _searchQuery,
        onClose: () {
          setState(() {
            _isSearching = false;
            _searchQuery = '';
            _searchController.clear();
          });
        },
        onChanged: (val) => setState(() => _searchQuery = val),
        onClear: () {
          _searchController.clear();
          setState(() => _searchQuery = '');
        },
      );
    }

    final subtitle = messagesState.typingNames.isNotEmpty
        ? '${messagesState.typingNames.first} is typing...'
        : '${liveGroup.memberCount} members';

    return ReusableAppBars.chat(
      context: context,
      avatar: Container(
        width: 38,
        height: 38,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: AppColors.buttonGradient,
        ),
        child: const Center(
          child: Icon(Icons.group_rounded, color: Colors.white, size: 20),
        ),
      ),
      title: liveGroup.name,
      subtitle: subtitle,
      highlightSubtitle: messagesState.typingNames.isNotEmpty,
      onBack: () {
        _cleanupOnExit();
        AppNavigation.safePop(context);
      },
      onTitleTap: () async {
        final leftGroup = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => ViewMembersScreen(
              group: liveGroup,
              messages: messagesState.messages,
            ),
          ),
        );
        if (leftGroup == true && mounted) {
          _cleanupOnExit();
          AppNavigation.safePop(context);
        }
      },
      actions: [
        PremiumCallIconButton(
          icon: Icons.videocam_outlined,
          iconSize: 23,
          activeColor: AppColors.accentTeal,
          tooltip: 'Group Call',
          isEntitled: ref.watch(premiumEntitlementProvider).canUseGroupCalls,
          onPressed: () => _startGroupCall(liveGroup, CallType.video),
        ),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert_rounded),
          onSelected: (val) async {
            if (val == 'search') {
              setState(() => _isSearching = true);
            } else if (val == 'media') {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SharedMediaScreen(
                    title: liveGroup.name,
                    messages: ref.read(groupMessagesProvider).messages,
                  ),
                ),
              );
            } else if (val == 'info') {
              final left = await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => ViewMembersScreen(
                    group: liveGroup,
                    messages: messagesState.messages,
                  ),
                ),
              );
              if (left == true && mounted) {
                _cleanupOnExit();
                AppNavigation.safePop(context);
              }
            } else if (val == 'clear') {
              await _confirmClearChat();
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'search', child: Text('Search Messages')),
            PopupMenuItem(
              value: 'media',
              child: Text('Shared Media, Docs & Starred'),
            ),
            PopupMenuItem(value: 'info', child: Text('Group Info & Members')),
            PopupMenuDivider(),
            PopupMenuItem(
              value: 'clear',
              child: Text(
                'Clear Chat',
                style: TextStyle(color: AppColors.error),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildReverseMessagesList(
    List<ChatMessageModel> reversedMessages,
    GroupMessagesState state,
    bool isDark,
  ) {
    final total = reversedMessages.length + (state.isLoadingMore ? 1 : 0);

    return ListView.builder(
      controller: _scrollController,
      reverse: true,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      itemCount: total,
      itemBuilder: (context, index) {
        if (state.isLoadingMore && index == reversedMessages.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.primary,
                ),
              ),
            ),
          );
        }

        final message = reversedMessages[index];
        final isMe =
            message.isMe ??
            (_myPartnerId != null &&
                _myPartnerId! > 0 &&
                message.author.id == _myPartnerId);

        final msgDate = message.parsedDate;
        bool showDateHeader = false;
        if (msgDate != null) {
          if (index == reversedMessages.length - 1) {
            showDateHeader = true;
          } else {
            final olderDate = reversedMessages[index + 1].parsedDate;
            if (olderDate != null &&
                !DateTimeUtils.isSameDay(msgDate, olderDate)) {
              showDateHeader = true;
            }
          }
        }

        return Column(
          children: [
            if (showDateHeader && msgDate != null)
              Container(
                margin: const EdgeInsets.symmetric(vertical: 12),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.darkSurfaceElevated
                      : Colors.black.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  DateTimeUtils.formatDateSeparator(msgDate),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.lightTextSecondary,
                  ),
                ),
              ),
            AnimatedContainer(
              key: _messageKeys.putIfAbsent(message.id, () => GlobalKey()),
              duration: const Duration(milliseconds: 300),
              decoration: BoxDecoration(
                color: _highlightedMessageId == message.id
                    ? AppColors.primary.withValues(alpha: 0.14)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              child: MessageBubble(
                message: message,
                isMe: isMe,
                showSenderName: true,
                currentPartnerId: _myPartnerId,
                onTapReplyQuote:
                    (message.replyToId != null && message.replyToId! > 0)
                    ? () => _scrollToRepliedMessage(
                        message.replyToId!,
                        reversedMessages,
                      )
                    : null,
                onReply: () => setState(() {
                  _editingMessage = null;
                  _replyingToMessage = message;
                }),
                onForward: () => ForwardMessageSheet.show(context, message),
                onEdit: () => setState(() {
                  _replyingToMessage = null;
                  _editingMessage = message;
                  _messageController.text = message.cleanBody;
                }),
                onDelete: () => _confirmDelete(message.id),
                onPin: () => ref
                    .read(groupMessagesProvider.notifier)
                    .togglePinMessage(message.id),
                onStar: () => ref
                    .read(groupMessagesProvider.notifier)
                    .toggleStarMessage(message.id),
                onRetry: message.isFailed
                    ? () => ref
                          .read(groupMessagesProvider.notifier)
                          .retryFailedMessage(message.id)
                    : null,
                onCancelUpload:
                    (message.uploadProgress != null &&
                        message.uploadProgress! < 1.0 &&
                        message.id < 0)
                    ? () => ref
                          .read(groupMessagesProvider.notifier)
                          .cancelUpload(message.id)
                    : null,
                onReact: (emoji) => ref
                    .read(groupMessagesProvider.notifier)
                    .toggleReaction(message.id, emoji),
              ),
            ),
          ],
        );
      },
    );
  }
}
