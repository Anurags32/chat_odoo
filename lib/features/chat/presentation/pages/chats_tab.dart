import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/widgets/empty_state_widget.dart';
import '../../../../core/widgets/reusable_app_bars.dart';
import '../../../../core/widgets/reusable_error_widgets.dart';
import '../../../../core/widgets/reusable_loading_widgets.dart';
import '../../../../core/widgets/skeleton_loader.dart';
import '../../../../core/widgets/user_avatar_widget.dart';
import '../../../auth/data/providers/auth_api_provider.dart';
import '../../../auth/domain/models/api_user_model.dart';
import '../../../groups/data/providers/group_api_provider.dart';
import '../../../groups/domain/models/group_model.dart';
import '../../../groups/presentation/widgets/create_group_dialog.dart';
import '../../data/providers/conversations_provider.dart';

class _ConversationItem {
  final String key;
  final bool isGroup;
  final ApiUserModel? user;
  final GroupModel? group;
  final String title;
  final String subtitle;
  final DateTime? lastActivity;
  final int unreadCount;
  final bool isPinned;
  final bool isMuted;
  final bool isArchived;
  final String? typingName;
  final int? channelId;

  const _ConversationItem({
    required this.key,
    required this.isGroup,
    this.user,
    this.group,
    required this.title,
    required this.subtitle,
    this.lastActivity,
    required this.unreadCount,
    required this.isPinned,
    required this.isMuted,
    required this.isArchived,
    this.typingName,
    this.channelId,
  });
}

class ChatsTab extends ConsumerStatefulWidget {
  const ChatsTab({super.key});

  @override
  ConsumerState<ChatsTab> createState() => _ChatsTabState();
}

class _ChatsTabState extends ConsumerState<ChatsTab> {
  static const int _pageSize = 25;
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  String _searchQuery = '';
  int _selectedFilterIndex = 0; // 0: All, 1: Unread, 2: Direct, 3: Groups
  bool _viewingArchived = false;
  int _visibleLimit = _pageSize;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    Future.microtask(() {
      ref.read(usersApiProvider.notifier).fetchUsers();
      ref.read(groupApiProvider.notifier).fetchAllGroups();
    });
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final max = _scrollController.position.maxScrollExtent;
    if (max > 0 && _scrollController.offset >= max - 200) {
      setState(() => _visibleLimit += _pageSize);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _openUserChat(ApiUserModel user) {
    context.push('/chat', extra: user);
  }

  void _openGroupChat(GroupModel group) {
    context.push('/group-chat', extra: group);
  }

  void _showCreateGroupDialog() {
    showDialog(
      context: context,
      builder: (context) => const CreateGroupDialog(),
    );
  }

  void _showConversationOptions(_ConversationItem item) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final metaNotifier = ref.read(conversationsMetaProvider.notifier);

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
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(
                  item.isPinned
                      ? Icons.push_pin_rounded
                      : Icons.push_pin_outlined,
                  color: AppColors.primary,
                ),
                title: Text(item.isPinned ? 'Unpin Chat' : 'Pin Chat'),
                onTap: () {
                  Navigator.pop(ctx);
                  metaNotifier.togglePin(item.key);
                },
              ),
              ListTile(
                leading: Icon(
                  item.isMuted
                      ? Icons.notifications_active_outlined
                      : Icons.notifications_off_outlined,
                  color: AppColors.accentOrange,
                ),
                title: Text(
                  item.isMuted ? 'Unmute Notifications' : 'Mute Notifications',
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  metaNotifier.toggleMute(
                    item.key,
                    channelId: item.channelId,
                  );
                },
              ),
              ListTile(
                leading: Icon(
                  item.isArchived
                      ? Icons.unarchive_outlined
                      : Icons.archive_outlined,
                  color: AppColors.accentTeal,
                ),
                title: Text(item.isArchived ? 'Unarchive Chat' : 'Archive Chat'),
                onTap: () {
                  Navigator.pop(ctx);
                  metaNotifier.toggleArchive(item.key);
                },
              ),
              if (item.unreadCount > 0)
                ListTile(
                  leading: const Icon(
                    Icons.mark_chat_read_outlined,
                    color: AppColors.success,
                  ),
                  title: const Text('Mark as Read'),
                  onTap: () {
                    Navigator.pop(ctx);
                    metaNotifier.markConversationRead(
                      convKey: item.key,
                      channelId: item.channelId,
                    );
                    if (item.isGroup && item.group != null) {
                      ref
                          .read(groupApiProvider.notifier)
                          .clearGroupUnread(item.group!.channelId);
                    }
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  void _showNewChatDialog(List<ApiUserModel> users) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    var modalQuery = '';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final filtered = users
                .where(
                  (u) =>
                      u.name.toLowerCase().contains(modalQuery.toLowerCase()) ||
                      (u.email ?? '').toLowerCase().contains(
                        modalQuery.toLowerCase(),
                      ),
                )
                .toList();
            return DraggableScrollableSheet(
              initialChildSize: 0.7,
              maxChildSize: 0.92,
              minChildSize: 0.4,
              expand: false,
              builder: (_, scrollController) {
                return Column(
                  children: [
                    Container(
                      margin: const EdgeInsets.only(top: 12),
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: isDark
                            ? AppColors.darkBorder
                            : AppColors.lightBorder,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.chat_rounded,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'New Conversation',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: isDark
                                  ? AppColors.darkTextPrimary
                                  : AppColors.lightTextPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: TextField(
                        onChanged: (v) => setModalState(() => modalQuery = v),
                        decoration: const InputDecoration(
                          hintText: 'Search contact...',
                          prefixIcon: Icon(Icons.search_rounded, size: 20),
                          isDense: true,
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: ListView.builder(
                        controller: scrollController,
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final u = filtered[index];
                          return ListTile(
                            leading: UserAvatarWidget(user: u, radius: 20),
                            title: Text(
                              u.name,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: isDark
                                    ? AppColors.darkTextPrimary
                                    : AppColors.lightTextPrimary,
                              ),
                            ),
                            subtitle: Text(
                              u.isOnline
                                  ? 'Online now'
                                  : (u.email ?? 'Offline'),
                              style: TextStyle(
                                color: u.isOnline
                                    ? AppColors.online
                                    : (isDark
                                          ? AppColors.darkTextSecondary
                                          : AppColors.lightTextSecondary),
                              ),
                            ),
                            trailing: const Icon(
                              Icons.arrow_forward_ios_rounded,
                              size: 14,
                            ),
                            onTap: () {
                              Navigator.pop(ctx);
                              _openUserChat(u);
                            },
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  List<_ConversationItem> _buildSortedConversations({
    required List<ApiUserModel> users,
    required List<GroupModel> groups,
    required ConversationsMetaState meta,
  }) {
    final items = <_ConversationItem>[];

    for (final g in groups) {
      final key = ConversationsMetaState.groupKey(g.channelId);
      final summary = meta.summaries[key];
      final lastMsg =
          summary?.lastMessage ??
          (g.lastMessageInfo != null
              ? '${g.lastMessageInfo!.authorName}: ${g.lastMessageInfo!.plainBody}'
              : 'Tap to start messaging');
      final lastTime = summary?.lastActivity ?? g.lastMessageTime;
      final unread = (meta.unreadCounts[key] ?? 0) > g.unreadCount
          ? (meta.unreadCounts[key] ?? 0)
          : g.unreadCount;

      items.add(
        _ConversationItem(
          key: key,
          isGroup: true,
          group: g,
          title: g.name,
          subtitle: lastMsg,
          lastActivity: lastTime,
          unreadCount: unread,
          isPinned: meta.pinnedKeys.contains(key),
          isMuted: meta.mutedKeys.contains(key),
          isArchived: meta.archivedKeys.contains(key),
          typingName: meta.typingByChannel[g.channelId],
          channelId: g.channelId,
        ),
      );
    }

    for (final u in users) {
      final key = ConversationsMetaState.directKey(u.partnerId);
      final summary = meta.summaries[key];
      final effectiveChannelId = u.channelId ?? summary?.channelId;
      final preview =
          summary?.lastMessage ??
          u.lastMessagePreview ??
          (u.isOnline ? 'Online now' : (u.email ?? 'Tap to chat'));
      final lastTime = summary?.lastActivity ?? u.lastMessageDate;
      final unread = (meta.unreadCounts[key] ?? 0) > u.unreadCount
          ? (meta.unreadCounts[key] ?? 0)
          : u.unreadCount;

      items.add(
        _ConversationItem(
          key: key,
          isGroup: false,
          user: u,
          title: u.name,
          subtitle: preview,
          lastActivity: lastTime,
          unreadCount: unread,
          isPinned: meta.pinnedKeys.contains(key),
          isMuted: meta.mutedKeys.contains(key),
          isArchived: meta.archivedKeys.contains(key),
          typingName: (effectiveChannelId != null
                  ? meta.typingByChannel[effectiveChannelId]
                  : null) ??
              meta.typingByPartner[u.partnerId],
          channelId: effectiveChannelId,
        ),
      );
    }

    // Sort: Pinned first -> Latest activity descending -> Online -> Alphabetical
    items.sort((a, b) {
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      if (a.lastActivity != null && b.lastActivity != null) {
        final cmp = b.lastActivity!.compareTo(a.lastActivity!);
        if (cmp != 0) return cmp;
      } else if (a.lastActivity != null) {
        return -1;
      } else if (b.lastActivity != null) {
        return 1;
      }
      final aOnline = a.user?.isOnline ?? false;
      final bOnline = b.user?.isOnline ?? false;
      if (aOnline != bOnline) return aOnline ? -1 : 1;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });

    return items;
  }

  @override
  Widget build(BuildContext context) {
    final usersState = ref.watch(usersApiProvider);
    final groupState = ref.watch(groupApiProvider);
    final meta = ref.watch(conversationsMetaProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final allItems = _buildSortedConversations(
      users: usersState.users,
      groups: groupState.groups,
      meta: meta,
    );

    final archivedCount = allItems.where((i) => i.isArchived).length;
    final unreadTotal = allItems
        .where((i) => !i.isArchived && i.unreadCount > 0)
        .length;

    final q = _searchQuery.trim().toLowerCase();
    final visibleItems = allItems.where((item) {
      if (_viewingArchived) {
        if (!item.isArchived) return false;
      } else {
        if (item.isArchived) return false;
      }
      if (_selectedFilterIndex == 1 && item.unreadCount == 0) return false;
      if (_selectedFilterIndex == 2 && item.isGroup) return false;
      if (_selectedFilterIndex == 3 && !item.isGroup) return false;
      if (q.isNotEmpty) {
        final matchesTitle = item.title.toLowerCase().contains(q);
        final matchesSub = item.subtitle.toLowerCase().contains(q);
        final matchesEmail =
            (item.user?.email ?? '').toLowerCase().contains(q);
        if (!matchesTitle && !matchesSub && !matchesEmail) return false;
      }
      return true;
    }).toList();

    final bool isLoading =
        (usersState.isLoading || groupState.isLoading) && allItems.isEmpty;
    final String? blockingError =
        allItems.isEmpty ? (usersState.error ?? groupState.error) : null;

    final pagedCount = visibleItems.length > _visibleLimit
        ? _visibleLimit
        : visibleItems.length;
    final hasMorePages = visibleItems.length > pagedCount;

    return PopScope(
      canPop: !_viewingArchived,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _viewingArchived) {
          setState(() => _viewingArchived = false);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: ReusableAppBars.standard(
          context: context,
          title: _viewingArchived ? 'Archived Chats' : 'Chats',
          showBackButton: _viewingArchived,
          onBack: () => setState(() => _viewingArchived = false),
          actions: [
            IconButton(
              icon: const Icon(Icons.group_add_outlined),
              tooltip: 'Create Group',
              onPressed: _showCreateGroupDialog,
            ),
          ],
        ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'chats_tab_fab',
        onPressed: () => _showNewChatDialog(usersState.users),
        backgroundColor: AppColors.primary,
        elevation: 4,
        child: const Icon(Icons.chat_bubble_rounded, color: Colors.white),
      ),
      body: Column(
        children: [
          // Search Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              controller: _searchController,
              onChanged: (val) => setState(() => _searchQuery = val),
              decoration: InputDecoration(
                hintText: 'Search conversations or messages...',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
              ),
            ),
          ),

          // Scrollable Filter Chips (responsive across narrow phones & large font scales)
          if (!_viewingArchived)
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _buildFilterChip(0, 'All', isDark),
                  const SizedBox(width: 8),
                  _buildFilterChip(
                    1,
                    unreadTotal > 0 ? 'Unread ($unreadTotal)' : 'Unread',
                    isDark,
                  ),
                  const SizedBox(width: 8),
                  _buildFilterChip(
                    2,
                    'Direct (${usersState.users.length})',
                    isDark,
                  ),
                  const SizedBox(width: 8),
                  _buildFilterChip(
                    3,
                    'Groups (${groupState.groups.length})',
                    isDark,
                  ),
                ],
              ),
            ),

          // Archived Chats Banner
          if (!_viewingArchived && archivedCount > 0 && _searchQuery.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
              child: InkWell(
                onTap: () => setState(() => _viewingArchived = true),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.darkSurface
                        : AppColors.lightSurface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.lightBorder,
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.archive_outlined,
                        size: 20,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Archived',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        '$archivedCount',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          const SizedBox(height: 6),

          // Conversations List (Lazy ListView.builder with Error / Empty / Loading states)
          Expanded(
            child: isLoading
                ? const ChatListSkeleton()
                : blockingError != null
                ? ReusableErrorWidgets.errorState(
                    context: context,
                    title: 'Could Not Load Conversations',
                    message: blockingError,
                    onRetry: () {
                      ref.read(usersApiProvider.notifier).fetchUsers();
                      ref.read(groupApiProvider.notifier).fetchAllGroups();
                    },
                  )
                : RefreshIndicator(
                    onRefresh: () async {
                      setState(() => _visibleLimit = _pageSize);
                      await Future.wait([
                        ref.read(usersApiProvider.notifier).fetchUsers(),
                        ref.read(groupApiProvider.notifier).fetchAllGroups(),
                      ]);
                    },
                    child: visibleItems.isEmpty
                        ? ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: [
                              SizedBox(
                                height:
                                    MediaQuery.of(context).size.height * 0.55,
                                child: EmptyStateWidget(
                                  icon: _viewingArchived
                                      ? Icons.archive_outlined
                                      : Icons.chat_bubble_outline_rounded,
                                  title: _viewingArchived
                                      ? 'No Archived Chats'
                                      : (_searchQuery.isNotEmpty
                                            ? 'No Matching Chats'
                                            : 'No Conversations Yet'),
                                  subtitle: _viewingArchived
                                      ? 'Long-press any chat to archive it here.'
                                      : (_searchQuery.isNotEmpty
                                            ? 'Try searching with a different keyword.'
                                            : 'Start a direct chat or create a team group.'),
                                  buttonText:
                                      (!_viewingArchived &&
                                          _searchQuery.isEmpty)
                                      ? 'New Chat'
                                      : null,
                                  onButtonPressed:
                                      (!_viewingArchived &&
                                          _searchQuery.isEmpty)
                                      ? () =>
                                            _showNewChatDialog(usersState.users)
                                      : null,
                                ),
                              ),
                            ],
                          )
                        : ListView.builder(
                            controller: _scrollController,
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 84),
                            itemCount: pagedCount + (hasMorePages ? 1 : 0),
                            itemBuilder: (context, index) {
                              if (hasMorePages && index == pagedCount) {
                                return ReusableLoadingWidgets.paginationFooter(
                                  label: 'Loading more conversations...',
                                );
                              }
                              return _buildConversationTile(
                                visibleItems[index],
                                isDark,
                              );
                            },
                          ),
                  ),
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildFilterChip(int index, String label, bool isDark) {
    final isSelected = _selectedFilterIndex == index;
    return GestureDetector(
      onTap: () => setState(() => _selectedFilterIndex = index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected
              ? AppColors.primary
              : (isDark ? AppColors.darkSurface : AppColors.lightSurface),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected
                ? AppColors.primary
                : (isDark ? AppColors.darkBorder : AppColors.lightBorder),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: isSelected
                ? Colors.white
                : (isDark
                      ? AppColors.darkTextSecondary
                      : AppColors.lightTextSecondary),
          ),
        ),
      ),
    );
  }

  Widget _buildConversationTile(_ConversationItem item, bool isDark) {
    final timeStr = DateTimeUtils.formatChatListTime(item.lastActivity);
    final isTyping = item.typingName != null && item.typingName!.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: item.isPinned
                ? AppColors.primary.withValues(alpha: 0.35)
                : (isDark ? AppColors.darkBorder : AppColors.lightBorder),
          ),
        ),
        child: ListTile(
          onTap: () {
            if (item.isGroup && item.group != null) {
              _openGroupChat(item.group!);
            } else if (item.user != null) {
              _openUserChat(item.user!);
            }
          },
          onLongPress: () => _showConversationOptions(item),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 5,
          ),
          leading: item.isGroup
              ? Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: const LinearGradient(
                      colors: [Color(0xFF8B5CF6), Color(0xFF6366F1)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.group_rounded,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                )
              : UserAvatarWidget(
                  user: item.user!,
                  radius: 24,
                  showOnlineIndicator: true,
                ),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  item.title,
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
              ),
              if (item.isMuted) ...[
                const SizedBox(width: 4),
                const Icon(
                  Icons.volume_off_rounded,
                  size: 14,
                  color: AppColors.grey,
                ),
              ],
              if (item.isPinned) ...[
                const SizedBox(width: 4),
                const Icon(
                  Icons.push_pin_rounded,
                  size: 14,
                  color: AppColors.primary,
                ),
              ],
            ],
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              isTyping
                  ? (item.isGroup
                        ? '${item.typingName} is typing...'
                        : 'typing...')
                  : item.subtitle,
              style: TextStyle(
                fontSize: 13,
                fontWeight: (isTyping || item.unreadCount > 0)
                    ? FontWeight.w600
                    : FontWeight.normal,
                fontStyle: isTyping ? FontStyle.italic : FontStyle.normal,
                color: isTyping
                    ? AppColors.online
                    : (item.unreadCount > 0
                          ? (isDark
                                ? AppColors.darkTextPrimary
                                : AppColors.lightTextPrimary)
                          : (isDark
                                ? AppColors.darkTextSecondary
                                : AppColors.lightTextSecondary)),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          trailing: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (timeStr.isNotEmpty)
                Text(
                  timeStr,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: item.unreadCount > 0
                        ? FontWeight.w700
                        : FontWeight.normal,
                    color: item.unreadCount > 0
                        ? AppColors.primary
                        : (isDark
                              ? AppColors.darkTextSecondary
                              : AppColors.lightTextSecondary),
                  ),
                ),
              if (item.unreadCount > 0) ...[
                const SizedBox(height: 5),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: item.isMuted ? AppColors.grey : AppColors.primary,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    item.unreadCount > 99 ? '99+' : '${item.unreadCount}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
