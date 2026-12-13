import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/user_avatar_widget.dart';
import '../../../auth/data/providers/auth_api_provider.dart';
import '../../../auth/domain/models/api_user_model.dart';
import '../../../groups/data/providers/group_api_provider.dart';
import '../../../groups/domain/models/group_model.dart';
import '../../data/services/chat_api_service.dart';
import '../../domain/models/channel_model.dart';

/// Bottom sheet that forwards a real [ChatMessageModel] (text and/or attachments)
/// to any selected Odoo contact or group conversation.
class ForwardMessageSheet extends ConsumerStatefulWidget {
  final ChatMessageModel message;

  const ForwardMessageSheet({super.key, required this.message});

  static Future<void> show(BuildContext context, ChatMessageModel message) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ForwardMessageSheet(message: message),
    );
  }

  @override
  ConsumerState<ForwardMessageSheet> createState() =>
      _ForwardMessageSheetState();
}

class _ForwardMessageSheetState extends ConsumerState<ForwardMessageSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  bool _isForwarding = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (ref.read(usersApiProvider).users.isEmpty) {
        ref.read(usersApiProvider.notifier).fetchUsers();
      }
      if (ref.read(groupApiProvider).groups.isEmpty) {
        ref.read(groupApiProvider.notifier).fetchAllGroups();
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _forwardToUser(ApiUserModel user) async {
    setState(() => _isForwarding = true);
    final chatApi = ChatApiService();
    int? targetChannelId = user.channelId;

    if (targetChannelId == null || targetChannelId <= 0) {
      final chResp = await chatApi.createChannel(partnerId: user.partnerId);
      if (chResp.success && chResp.data != null) {
        targetChannelId = chResp.data!.channel.id;
      }
    }

    if (targetChannelId == null || targetChannelId <= 0) {
      if (mounted) {
        setState(() => _isForwarding = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not open channel with ${user.name}'),
            backgroundColor: AppColors.error,
          ),
        );
      }
      return;
    }

    final body = widget.message.cleanBody.isNotEmpty
        ? widget.message.cleanBody
        : '';
    final res = await chatApi.sendMessage(
      channelId: targetChannelId,
      body: body,
      attachments: widget.message.attachments.isNotEmpty
          ? widget.message.attachments
          : null,
    );

    if (!mounted) return;
    setState(() => _isForwarding = false);
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.success
              ? 'Forwarded to ${user.name}'
              : (res.message ?? 'Failed to forward message'),
        ),
        backgroundColor: res.success ? AppColors.success : AppColors.error,
      ),
    );
  }

  Future<void> _forwardToGroup(GroupModel group) async {
    setState(() => _isForwarding = true);
    final groupApi = ref.read(groupApiServiceProvider);
    final res = await groupApi.sendGroupMessage(
      channelId: group.channelId,
      body: widget.message.cleanBody,
      attachments: widget.message.attachments.isNotEmpty
          ? widget.message.attachments
          : null,
    );

    if (!mounted) return;
    setState(() => _isForwarding = false);
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.success
              ? 'Forwarded to ${group.name}'
              : (res.message ?? 'Failed to forward message'),
        ),
        backgroundColor: res.success ? AppColors.success : AppColors.error,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final users = ref.watch(usersApiProvider).users;
    final groups = ref.watch(groupApiProvider).groups;

    final q = _query.trim().toLowerCase();
    final filteredUsers = users
        .where((u) => u.name.toLowerCase().contains(q))
        .toList();
    final filteredGroups = groups
        .where((g) => g.name.toLowerCase().contains(q))
        .toList();

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: DraggableScrollableSheet(
        initialChildSize: 0.7,
        maxChildSize: 0.92,
        minChildSize: 0.45,
        expand: false,
        builder: (_, scrollController) {
          return Column(
            children: [
              Container(
                margin: const EdgeInsets.only(top: 10),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    const Icon(Icons.forward_rounded, color: AppColors.primary),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Forward Message To...',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (_isForwarding)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _searchController,
                  onChanged: (v) => setState(() => _query = v),
                  decoration: const InputDecoration(
                    hintText: 'Search contacts or groups...',
                    prefixIcon: Icon(Icons.search_rounded, size: 20),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  children: [
                    if (filteredGroups.isNotEmpty) ...[
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                        child: Text(
                          'GROUPS',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.grey,
                          ),
                        ),
                      ),
                      ...filteredGroups.map(
                        (g) => ListTile(
                          enabled: !_isForwarding,
                          leading: Container(
                            width: 40,
                            height: 40,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: AppColors.buttonGradient,
                            ),
                            child: const Icon(
                              Icons.group_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                          title: Text(g.name),
                          subtitle: Text('${g.memberCount} members'),
                          trailing: const Icon(
                            Icons.send_rounded,
                            size: 18,
                            color: AppColors.primary,
                          ),
                          onTap: () => _forwardToGroup(g),
                        ),
                      ),
                    ],
                    if (filteredUsers.isNotEmpty) ...[
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                        child: Text(
                          'CONTACTS',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.grey,
                          ),
                        ),
                      ),
                      ...filteredUsers.map(
                        (u) => ListTile(
                          enabled: !_isForwarding,
                          leading: UserAvatarWidget(user: u, radius: 20),
                          title: Text(u.name),
                          subtitle: Text(
                            u.isOnline ? 'Online' : (u.email ?? 'Offline'),
                          ),
                          trailing: const Icon(
                            Icons.send_rounded,
                            size: 18,
                            color: AppColors.primary,
                          ),
                          onTap: () => _forwardToUser(u),
                        ),
                      ),
                    ],
                    if (filteredUsers.isEmpty && filteredGroups.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(
                          child: Text(
                            'No conversations found',
                            style: TextStyle(color: AppColors.grey),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
