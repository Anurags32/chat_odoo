import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/base64_avatar.dart';
import '../../../auth/data/providers/auth_api_provider.dart';
import '../../../chat/data/providers/conversations_provider.dart';
import '../../../chat/domain/models/channel_model.dart';
import '../../../chat/presentation/pages/shared_media_screen.dart';
import '../../data/providers/group_api_provider.dart';
import '../../domain/models/group_model.dart';

class ViewMembersScreen extends ConsumerStatefulWidget {
  final GroupModel group;
  final List<ChatMessageModel> messages;

  const ViewMembersScreen({
    super.key,
    required this.group,
    this.messages = const [],
  });

  @override
  ConsumerState<ViewMembersScreen> createState() => _ViewMembersScreenState();
}

class _ViewMembersScreenState extends ConsumerState<ViewMembersScreen> {
  bool _isLeaving = false;

  String get _convKey =>
      ConversationsMetaState.groupKey(widget.group.channelId);

  Future<void> _showAddMembersSheet(GroupModel liveGroup) async {
    final users = ref.read(usersApiProvider).users;
    final existingIds =
        liveGroup.members?.map((m) => m.partnerId).toSet() ?? <int>{};
    final candidates = users
        .where((u) => !existingIds.contains(u.partnerId))
        .toList();

    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('All available Odoo contacts are already in this group.'),
        ),
      );
      return;
    }

    final selected = <int>{};
    final isDark = Theme.of(context).brightness == Brightness.dark;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return SafeArea(
              child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.65,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Add Members',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          ElevatedButton(
                            onPressed: selected.isEmpty
                                ? null
                                : () async {
                                    Navigator.pop(ctx);
                                    final ok = await ref
                                        .read(groupApiProvider.notifier)
                                        .addMembers(
                                          channelId: liveGroup.channelId,
                                          partnerIds: selected.toList(),
                                        );
                                    if (!mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          ok
                                              ? 'Members added to ${liveGroup.name}'
                                              : (ref
                                                        .read(groupApiProvider)
                                                        .error ??
                                                    'Could not add members'),
                                        ),
                                        backgroundColor: ok
                                            ? AppColors.success
                                            : AppColors.error,
                                      ),
                                    );
                                  },
                            child: Text('Add (${selected.length})'),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: ListView.builder(
                        itemCount: candidates.length,
                        itemBuilder: (_, idx) {
                          final u = candidates[idx];
                          final isChecked = selected.contains(u.partnerId);
                          return CheckboxListTile(
                            value: isChecked,
                            activeColor: AppColors.primary,
                            onChanged: (v) {
                              setSheetState(() {
                                if (v == true) {
                                  selected.add(u.partnerId);
                                } else {
                                  selected.remove(u.partnerId);
                                }
                              });
                            },
                            secondary: Base64Avatar(
                              base64String: u.avatar,
                              fallbackText: u.name,
                              radius: 18,
                            ),
                            title: Text(u.name),
                            subtitle: Text(u.email ?? u.imStatus),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _confirmLeaveGroup(GroupModel liveGroup) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave Group'),
        content: Text(
          'Are you sure you want to leave "${liveGroup.name}"? You will stop receiving messages from this group.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() => _isLeaving = true);
    final ok = await ref
        .read(groupApiProvider.notifier)
        .leaveGroup(liveGroup.channelId);
    if (!mounted) return;
    setState(() => _isLeaving = false);

    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ref.read(groupApiProvider).error ?? 'Failed to leave group',
          ),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final groupsState = ref.watch(groupApiProvider);
    final meta = ref.watch(conversationsMetaProvider);

    final liveGroup = groupsState.groups.firstWhere(
      (g) => g.channelId == widget.group.channelId,
      orElse: () => widget.group,
    );
    final isMuted = meta.mutedKeys.contains(_convKey);
    final members = liveGroup.members ?? const <GroupMember>[];

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBg : AppColors.lightBg,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Group Info', style: TextStyle(fontSize: 18)),
            Text(
              '${liveGroup.memberCount} members',
              style: TextStyle(
                fontSize: 12,
                color: isDark
                    ? AppColors.darkTextSecondary
                    : AppColors.lightTextSecondary,
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildGroupHeader(liveGroup, isDark),
                  const SizedBox(height: 16),

                  // Quick Actions Card
                  Container(
                    decoration: _cardDecoration(isDark),
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(
                            Icons.perm_media_outlined,
                            color: AppColors.primary,
                          ),
                          title: const Text('Shared Media, Docs & Starred'),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => SharedMediaScreen(
                                  title: liveGroup.name,
                                  messages: widget.messages,
                                ),
                              ),
                            );
                          },
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: Icon(
                            isMuted
                                ? Icons.notifications_off_outlined
                                : Icons.notifications_active_outlined,
                            color: AppColors.accentOrange,
                          ),
                          title: const Text('Mute Group Notifications'),
                          value: isMuted,
                          onChanged: (_) => ref
                              .read(conversationsMetaProvider.notifier)
                              .toggleMute(
                                _convKey,
                                channelId: liveGroup.channelId,
                              ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Members List Card
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: _cardDecoration(isDark),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Members (${liveGroup.memberCount})',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? AppColors.darkTextPrimary
                                    : AppColors.lightTextPrimary,
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () => _showAddMembersSheet(liveGroup),
                              icon: const Icon(
                                Icons.person_add_outlined,
                                size: 18,
                              ),
                              label: const Text('Add'),
                            ),
                          ],
                        ),
                        const Divider(height: 16),
                        if (members.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              'Member details are managed in Odoo Discuss (Channel #${liveGroup.channelId}).',
                              style: TextStyle(
                                fontSize: 13,
                                color: isDark
                                    ? AppColors.darkTextSecondary
                                    : AppColors.lightTextSecondary,
                              ),
                            ),
                          )
                        else
                          ...members.map(
                            (m) => ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Base64Avatar(
                                base64String: m.avatar,
                                fallbackText: m.name,
                                radius: 20,
                              ),
                              title: Text(
                                m.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: Text(
                                'Partner #${m.partnerId}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isDark
                                      ? AppColors.darkTextSecondary
                                      : AppColors.lightTextSecondary,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Leave Group Button
                  SizedBox(
                    height: 50,
                    child: OutlinedButton.icon(
                      onPressed: _isLeaving
                          ? null
                          : () => _confirmLeaveGroup(liveGroup),
                      icon: _isLeaving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.error,
                              ),
                            )
                          : const Icon(
                              Icons.exit_to_app_rounded,
                              color: AppColors.error,
                            ),
                      label: const Text(
                        'Leave Group',
                        style: TextStyle(
                          color: AppColors.error,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(
                          color: AppColors.error,
                          width: 1.4,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  BoxDecoration _cardDecoration(bool isDark) {
    return BoxDecoration(
      color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(
        color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
      ),
    );
  }

  Widget _buildGroupHeader(GroupModel liveGroup, bool isDark) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: _cardDecoration(isDark),
      child: Column(
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: AppColors.buttonGradient,
            ),
            child: const Center(
              child: Icon(Icons.group_rounded, size: 40, color: Colors.white),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            liveGroup.name,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: isDark
                  ? AppColors.darkTextPrimary
                  : AppColors.lightTextPrimary,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            'Channel #${liveGroup.channelId}',
            style: TextStyle(
              fontSize: 12,
              color: isDark
                  ? AppColors.darkTextSecondary
                  : AppColors.lightTextSecondary,
            ),
          ),
          if (liveGroup.description != null &&
              liveGroup.description!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              liveGroup.description!,
              style: TextStyle(
                fontSize: 14,
                color: isDark
                    ? AppColors.darkTextSecondary
                    : AppColors.lightTextSecondary,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }
}
