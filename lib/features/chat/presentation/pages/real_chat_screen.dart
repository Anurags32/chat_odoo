import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/network/websocket_service.dart';
import '../../../../core/storage/storage_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/widgets/empty_state_widget.dart';
import '../../../../core/widgets/user_avatar_widget.dart';
import '../../../auth/data/providers/auth_api_provider.dart';
import '../../../auth/domain/models/api_user_model.dart';
import '../../../call/data/models/call_model.dart';
import '../../../call/data/providers/call_provider.dart';
import '../../data/providers/chat_api_provider.dart';
import '../../data/providers/conversations_provider.dart';
import '../../data/providers/websocket_provider.dart';
import '../../domain/models/channel_model.dart';
import '../widgets/chat_input.dart';
import '../widgets/forward_message_sheet.dart';
import '../widgets/message_bubble.dart';
import 'shared_media_screen.dart';

class RealChatScreen extends ConsumerStatefulWidget {
  final ApiUserModel user;

  const RealChatScreen({super.key, required this.user});

  @override
  ConsumerState<RealChatScreen> createState() => _RealChatScreenState();
}

class _RealChatScreenState extends ConsumerState<RealChatScreen> {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();

  bool _isSearching = false;
  String _searchQuery = '';
  bool _showScrollToBottom = false;
  int _unreadCountScrolledUp = 0;
  ChatMessageModel? _replyingToMessage;
  ChatMessageModel? _editingMessage;
  int? _myPartnerId;
  int _previousMsgCount = 0;

  String get _convKey =>
      ConversationsMetaState.directKey(widget.user.partnerId);

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);

    Future.microtask(() async {
      _myPartnerId = await StorageService.instance.getPartnerId();
      if (!mounted) return;

      final knownUnread =
          ref.read(conversationsMetaProvider).unreadCounts[_convKey] ?? 0;

      await ref
          .read(chatApiProvider.notifier)
          .createChannel(
            widget.user.partnerId,
            channelId: widget.user.channelId,
            knownUnreadCount: knownUnread,
          );

      if (!mounted) return;
      final chatState = ref.read(chatApiProvider);
      if (chatState.channel != null) {
        final latestId = chatState.messages.isNotEmpty
            ? chatState.messages.last.id
            : 0;
        ref
            .read(conversationsMetaProvider.notifier)
            .setActiveChannel(
              chatState.channel!.id,
              convKey: _convKey,
              lastMessageId: latestId > 0 ? latestId : null,
            );
        if (chatState.messages.isNotEmpty) {
          final last = chatState.messages.last;
          ref
              .read(conversationsMetaProvider.notifier)
              .recordSummary(
                convKey: _convKey,
                preview: last.cleanBody.isNotEmpty
                    ? last.cleanBody
                    : (last.attachments.isNotEmpty
                          ? '📎 ${last.attachments.first.filename}'
                          : 'Message'),
                timestamp: last.parsedDate ?? DateTime.now(),
                senderName: last.author.name,
                channelId: chatState.channel!.id,
              );
        }
        await ref
            .read(webSocketProvider.notifier)
            .connect(channelId: chatState.channel!.id, lastMessageId: latestId);
      }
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
    ref.read(chatApiProvider.notifier).clearChat();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;

    // Show scroll-to-bottom button
    final shouldShow = pos.pixels > 200;
    if (shouldShow != _showScrollToBottom) {
      setState(() {
        _showScrollToBottom = shouldShow;
        if (!shouldShow) _unreadCountScrolledUp = 0;
      });
    }

    // Infinite scroll upward (reverse: true => maxScrollExtent is top/oldest)
    if (pos.pixels >= pos.maxScrollExtent - 200 && pos.maxScrollExtent > 0) {
      ref.read(chatApiProvider.notifier).loadOlderMessages();
    }
  }

  void _scrollToBottom() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0.0,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
      );
      setState(() => _unreadCountScrolledUp = 0);
    }
  }

  Future<void> _handleSendOrEdit() async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;

    if (_editingMessage != null) {
      final targetId = _editingMessage!.id;
      _messageController.clear();
      setState(() => _editingMessage = null);
      await ref.read(chatApiProvider.notifier).editMessage(targetId, text);
      return;
    }

    final reply = _replyingToMessage;
    _messageController.clear();
    setState(() => _replyingToMessage = null);

    final ok = await ref
        .read(chatApiProvider.notifier)
        .sendMessage(
          text,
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
            preview: text,
            timestamp: DateTime.now(),
            senderName: 'You',
            channelId: ref.read(chatApiProvider).channel?.id,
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
        .read(chatApiProvider.notifier)
        .sendMessage(
          caption ?? '',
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
            preview: (caption != null && caption.isNotEmpty)
                ? caption
                : '📎 ${attachment.filename}',
            timestamp: DateTime.now(),
            senderName: 'You',
            channelId: ref.read(chatApiProvider).channel?.id,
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

  void _initiateCall(CallType type) {
    final chatState = ref.read(chatApiProvider);
    final channelId = chatState.channel?.id ?? widget.user.channelId;
    ref
        .read(callManagerProvider.notifier)
        .startCall(
          channelId: channelId,
          calleePartnerId: widget.user.partnerId,
          calleeName: widget.user.name,
          callType: type,
        );
    final route = type == CallType.video ? '/video-call' : '/audio-call';
    context.push(
      route,
      extra: {
        'callee_name': widget.user.name,
        'partner_id': widget.user.partnerId,
        'channel_id': channelId,
      },
    );
  }

  void _showContactInfoSheet(ApiUserModel liveUser) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final meta = ref.read(conversationsMetaProvider);
    final isMuted = meta.mutedKeys.contains(_convKey);
    final isPinned = meta.pinnedKeys.contains(_convKey);
    final channelId = ref.read(chatApiProvider).channel?.id ?? liveUser.channelId;

    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.darkBorder
                        : AppColors.lightBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                UserAvatarWidget(
                  user: liveUser,
                  radius: 38,
                  showOnlineIndicator: true,
                ),
                const SizedBox(height: 12),
                Text(
                  liveUser.name,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (liveUser.email != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    liveUser.email!,
                    style: const TextStyle(fontSize: 13, color: AppColors.grey),
                  ),
                ],
                const SizedBox(height: 6),
                Text(
                  liveUser.isOnline
                      ? 'Online now'
                      : (liveUser.isAway
                            ? 'Away'
                            : DateTimeUtils.formatLastSeen(
                                liveUser.lastMessageDate,
                              )),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: liveUser.isOnline
                        ? AppColors.online
                        : AppColors.grey,
                  ),
                ),
                const SizedBox(height: 16),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(
                    Icons.perm_media_outlined,
                    color: AppColors.primary,
                  ),
                  title: const Text('Shared Media, Docs & Starred'),
                  onTap: () {
                    Navigator.pop(ctx);
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SharedMediaScreen(
                          title: liveUser.name,
                          messages: ref.read(chatApiProvider).messages,
                        ),
                      ),
                    );
                  },
                ),
                ListTile(
                  leading: Icon(
                    isMuted
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_off_outlined,
                    color: AppColors.accentOrange,
                  ),
                  title: Text(
                    isMuted ? 'Unmute Notifications' : 'Mute Notifications',
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    ref
                        .read(conversationsMetaProvider.notifier)
                        .toggleMute(_convKey, channelId: channelId);
                  },
                ),
                ListTile(
                  leading: Icon(
                    isPinned
                        ? Icons.push_pin_rounded
                        : Icons.push_pin_outlined,
                    color: AppColors.accentTeal,
                  ),
                  title: Text(isPinned ? 'Unpin Chat' : 'Pin Chat'),
                  onTap: () {
                    Navigator.pop(ctx);
                    ref
                        .read(conversationsMetaProvider.notifier)
                        .togglePin(_convKey);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _confirmDelete(int messageId) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Message?'),
        content: const Text(
          'This will remove the message content in Odoo according to your user permissions.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              ref.read(chatApiProvider.notifier).deleteMessage(messageId);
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

  @override
  Widget build(BuildContext context) {
    final chatState = ref.watch(chatApiProvider);
    final wsState = ref.watch(webSocketProvider);
    final usersState = ref.watch(usersApiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Resolve live presence updates for this contact
    final liveUser = usersState.users.firstWhere(
      (u) => u.partnerId == widget.user.partnerId,
      orElse: () => widget.user,
    );

    // Surface errors & auto-scroll on new messages
    ref.listen<ChatState>(chatApiProvider, (previous, next) {
      if (next.error != null && next.error != previous?.error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(next.error!),
            backgroundColor: AppColors.error,
          ),
        );
        ref.read(chatApiProvider.notifier).clearError();
      }
      if (next.messages.length > _previousMsgCount && _previousMsgCount > 0) {
        final delta = next.messages.length - _previousMsgCount;
        if (_scrollController.hasClients && _scrollController.offset < 150) {
          _scrollToBottom();
        } else if (delta == 1 && next.messages.last.isMe == false) {
          setState(() => _unreadCountScrolledUp++);
        }
      }
      _previousMsgCount = next.messages.length;
    });

    final allMessages = chatState.messages;
    final pinned = chatState.pinnedMessages;

    final filteredMessages = _searchQuery.isEmpty
        ? allMessages
        : allMessages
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
        appBar: _buildAppBar(liveUser, wsState.status, chatState, isDark),
        body: Stack(
          children: [
            Column(
              children: [
                // Pinned Message Banner
                if (pinned.isNotEmpty && !_isSearching)
                  _buildPinnedBanner(pinned.last, isDark),

                Expanded(
                  child: chatState.isLoading && allMessages.isEmpty
                      ? const Center(
                          child: CircularProgressIndicator(
                            color: AppColors.primary,
                          ),
                        )
                      : chatState.error != null && allMessages.isEmpty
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
                                  chatState.error!,
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 14),
                                ElevatedButton.icon(
                                  onPressed: () => ref
                                      .read(chatApiProvider.notifier)
                                      .createChannel(
                                        widget.user.partnerId,
                                        channelId: widget.user.channelId,
                                      ),
                                  icon: const Icon(Icons.refresh_rounded),
                                  label: const Text('Retry'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : filteredMessages.isEmpty
                      ? EmptyStateWidget(
                          icon: Icons.chat_bubble_outline_rounded,
                          title: _searchQuery.isNotEmpty
                              ? 'No Messages Found'
                              : 'No Messages Yet',
                          subtitle: _searchQuery.isNotEmpty
                              ? 'No messages match "$_searchQuery"'
                              : 'Say hello to ${liveUser.name} and start your conversation!',
                        )
                      : _buildReverseMessagesList(
                          reversedMessages,
                          chatState,
                          isDark,
                        ),
                ),

                if (chatState.isPartnerTyping)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 6,
                    ),
                    alignment: Alignment.centerLeft,
                    child: Row(
                      children: [
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.6,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              AppColors.online,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${chatState.typingPartnerName ?? liveUser.name} is typing...',
                          style: const TextStyle(
                            fontSize: 12,
                            fontStyle: FontStyle.italic,
                            color: AppColors.online,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),

                ChatInput(
                  controller: _messageController,
                  enabled: !chatState.isLoading,
                  replyingToMessage: _replyingToMessage,
                  onCancelReply: () =>
                      setState(() => _replyingToMessage = null),
                  editingMessage: _editingMessage,
                  onCancelEdit: () {
                    _messageController.clear();
                    setState(() => _editingMessage = null);
                  },
                  onTypingChanged: (hasText) => ref
                      .read(chatApiProvider.notifier)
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
                  heroTag: 'scroll_to_bottom_fab',
                  backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
                  elevation: 4,
                  onPressed: _scrollToBottom,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      const Icon(
                        Icons.keyboard_double_arrow_down_rounded,
                        color: AppColors.primary,
                        size: 22,
                      ),
                      if (_unreadCountScrolledUp > 0)
                        Positioned(
                          top: -6,
                          right: -6,
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: const BoxDecoration(
                              color: AppColors.primary,
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              '$_unreadCountScrolledUp',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                    ],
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
                const Text(
                  'Pinned Message',
                  style: TextStyle(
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
    ApiUserModel liveUser,
    WsStatus wsStatus,
    ChatState chatState,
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
            hintText: 'Search in conversation...',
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

    final statusSubtitle = chatState.isPartnerTyping
        ? 'typing...'
        : wsStatus == WsStatus.connecting
        ? 'connecting...'
        : liveUser.isOnline
        ? 'online'
        : liveUser.isAway
        ? 'away'
        : DateTimeUtils.formatLastSeen(liveUser.lastMessageDate);

    return AppBar(
      elevation: 0,
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_rounded),
        onPressed: () => context.pop(),
      ),
      titleSpacing: 0,
      title: InkWell(
        onTap: () => _showContactInfoSheet(liveUser),
        borderRadius: BorderRadius.circular(10),
        child: Row(
          children: [
            UserAvatarWidget(
              user: liveUser,
              radius: 19,
              showOnlineIndicator: true,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    liveUser.name,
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
                    statusSubtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: (chatState.isPartnerTyping || liveUser.isOnline)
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
          icon: const Icon(Icons.phone_outlined, size: 22),
          color: AppColors.primary,
          tooltip: 'Audio Call',
          onPressed: () => _initiateCall(CallType.audio),
        ),
        IconButton(
          icon: const Icon(Icons.videocam_outlined, size: 24),
          color: AppColors.accentTeal,
          tooltip: 'Video Call',
          onPressed: () => _initiateCall(CallType.video),
        ),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert_rounded),
          onSelected: (value) {
            if (value == 'search') {
              setState(() => _isSearching = true);
            } else if (value == 'media') {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SharedMediaScreen(
                    title: liveUser.name,
                    messages: ref.read(chatApiProvider).messages,
                  ),
                ),
              );
            } else if (value == 'info') {
              _showContactInfoSheet(liveUser);
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'search', child: Text('Search Messages')),
            PopupMenuItem(
              value: 'media',
              child: Text('Shared Media, Docs & Starred'),
            ),
            PopupMenuItem(value: 'info', child: Text('Contact Info')),
          ],
        ),
      ],
    );
  }

  Widget _buildReverseMessagesList(
    List<ChatMessageModel> reversedMessages,
    ChatState chatState,
    bool isDark,
  ) {
    final totalCount =
        reversedMessages.length + (chatState.isLoadingMore ? 1 : 0);

    return ListView.builder(
      controller: _scrollController,
      reverse: true,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      itemCount: totalCount,
      itemBuilder: (context, index) {
        if (chatState.isLoadingMore && index == reversedMessages.length) {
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
            (_myPartnerId != null && _myPartnerId! > 0
                ? message.author.id == _myPartnerId
                : message.author.id != widget.user.partnerId);

        final msgDate = message.parsedDate;
        bool showDateHeader = false;
        if (msgDate != null) {
          if (index == reversedMessages.length - 1) {
            showDateHeader = true;
          } else {
            final olderMsgDate = reversedMessages[index + 1].parsedDate;
            if (olderMsgDate != null &&
                !DateTimeUtils.isSameDay(msgDate, olderMsgDate)) {
              showDateHeader = true;
            }
          }
        }

        final showUnreadDivider =
            chatState.firstUnreadMessageId != null &&
            message.id == chatState.firstUnreadMessageId;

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
            if (showUnreadDivider)
              Container(
                margin: const EdgeInsets.symmetric(vertical: 10),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Text(
                  'Unread Messages',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
              ),
            MessageBubble(
              message: message,
              isMe: isMe,
              currentPartnerId: _myPartnerId,
              onReply: () => setState(() {
                _editingMessage = null;
                _replyingToMessage = message;
              }),
              onForward: () => ForwardMessageSheet.show(context, message),
              onEdit: () {
                setState(() {
                  _replyingToMessage = null;
                  _editingMessage = message;
                  _messageController.text = message.cleanBody;
                });
              },
              onDelete: () => _confirmDelete(message.id),
              onPin: () => ref
                  .read(chatApiProvider.notifier)
                  .togglePinMessage(message.id),
              onStar: () => ref
                  .read(chatApiProvider.notifier)
                  .toggleStarMessage(message.id),
              onRetry: message.isFailed
                  ? () => ref
                        .read(chatApiProvider.notifier)
                        .retryFailedMessage(message.id)
                  : null,
              onReact: (emoji) => ref
                  .read(chatApiProvider.notifier)
                  .toggleReaction(message.id, emoji),
            ),
          ],
        );
      },
    );
  }
}
