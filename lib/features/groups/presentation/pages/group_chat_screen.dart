import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/storage/storage_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/widgets/empty_state_widget.dart';
import '../../../call/data/models/call_model.dart';
import '../../../chat/data/providers/conversations_provider.dart';
import '../../../chat/domain/models/channel_model.dart';
import '../../../chat/presentation/pages/shared_media_screen.dart';
import '../../../chat/presentation/widgets/chat_input.dart';
import '../../../chat/presentation/widgets/forward_message_sheet.dart';
import '../../../chat/presentation/widgets/message_bubble.dart';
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
          replyToText: reply?.cleanBody.isNotEmpty == true
              ? reply!.cleanBody
              : reply?.attachments.firstOrNull?.filename,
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
          replyToText: reply?.cleanBody,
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
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _cleanupOnExit();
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
                      ? const Center(
                          child: CircularProgressIndicator(
                            color: AppColors.primary,
                          ),
                        )
                      : messagesState.error != null && chatMessages.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.error_outline_rounded,
                                  size: 48,
                                  color: AppColors.error,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  messagesState.error!,
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 14),
                                ElevatedButton.icon(
                                  onPressed: () => ref
                                      .read(groupMessagesProvider.notifier)
                                      .loadMessages(widget.group.channelId),
                                  icon: const Icon(Icons.refresh_rounded),
                                  label: const Text('Retry'),
                                ),
                              ],
                            ),
                          ),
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
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 6,
                    ),
                    alignment: Alignment.centerLeft,
                    child: Text(
                      messagesState.typingNames.length == 1
                          ? '${messagesState.typingNames.first} is typing...'
                          : '${messagesState.typingNames.take(2).join(', ')} are typing...',
                      style: const TextStyle(
                        fontSize: 12,
                        fontStyle: FontStyle.italic,
                        color: AppColors.online,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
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

  PreferredSizeWidget _buildAppBar(
    GroupModel liveGroup,
    GroupMessagesState messagesState,
    bool isDark,
  ) {
    if (_isSearching) {
      return AppBar(
        elevation: 0,
        backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () {
            setState(() {
              _isSearching = false;
              _searchQuery = '';
              _searchController.clear();
            });
          },
        ),
        title: TextField(
          controller: _searchController,
          autofocus: true,
          style: TextStyle(
            color: isDark
                ? AppColors.darkTextPrimary
                : AppColors.lightTextPrimary,
            fontSize: 16,
          ),
          decoration: const InputDecoration(
            hintText: 'Search in group...',
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
          ),
          onChanged: (val) => setState(() => _searchQuery = val),
        ),
        actions: [
          if (_searchQuery.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear_rounded),
              onPressed: () {
                _searchController.clear();
                setState(() => _searchQuery = '');
              },
            ),
        ],
      );
    }

    return AppBar(
      elevation: 0,
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_rounded),
        onPressed: () => Navigator.of(context).pop(),
      ),
      titleSpacing: 0,
      title: InkWell(
        onTap: () async {
          final leftGroup = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => ViewMembersScreen(
                group: liveGroup,
                messages: messagesState.messages,
              ),
            ),
          );
          if (leftGroup == true && mounted) {
            Navigator.of(context).pop();
          }
        },
        child: Row(
          children: [
            Container(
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
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    liveGroup.name,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: isDark
                          ? AppColors.darkTextPrimary
                          : AppColors.lightTextPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    messagesState.typingNames.isNotEmpty
                        ? '${messagesState.typingNames.first} is typing...'
                        : '${liveGroup.memberCount} members',
                    style: TextStyle(
                      fontSize: 12,
                      color: messagesState.typingNames.isNotEmpty
                          ? AppColors.online
                          : (isDark
                                ? AppColors.darkTextSecondary
                                : AppColors.lightTextSecondary),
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
      actions: [
        IconButton(
          icon: const Icon(Icons.videocam_outlined, size: 23),
          color: AppColors.accentTeal,
          tooltip: 'Group Call',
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
                Navigator.of(context).pop();
              }
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'search', child: Text('Search Messages')),
            PopupMenuItem(
              value: 'media',
              child: Text('Shared Media, Docs & Starred'),
            ),
            PopupMenuItem(value: 'info', child: Text('Group Info & Members')),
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
            MessageBubble(
              message: message,
              isMe: isMe,
              showSenderName: true,
              currentPartnerId: _myPartnerId,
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
              onReact: (emoji) => ref
                  .read(groupMessagesProvider.notifier)
                  .toggleReaction(message.id, emoji),
            ),
          ],
        );
      },
    );
  }
}
