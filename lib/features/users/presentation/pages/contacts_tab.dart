import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/entitlements/premium_entitlement.dart';
import '../../../../core/entitlements/premium_upgrade_dialog.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/widgets/empty_state_widget.dart';
import '../../../../core/widgets/reusable_app_bars.dart';
import '../../../../core/widgets/skeleton_loader.dart';
import '../../../../core/widgets/user_avatar_widget.dart';
import '../../../auth/data/providers/auth_api_provider.dart';
import '../../../auth/domain/models/api_user_model.dart';
import '../../../call/data/models/call_model.dart';
import '../../../call/data/providers/call_provider.dart';

class ContactsTab extends ConsumerStatefulWidget {
  const ContactsTab({super.key});

  @override
  ConsumerState<ContactsTab> createState() => _ContactsTabState();
}

class _ContactsTabState extends ConsumerState<ContactsTab> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      ref.read(usersApiProvider.notifier).fetchUsers();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _initiateCall(ApiUserModel user, CallType type) {
    final entitlement = ref.read(premiumEntitlementProvider);
    final isVideo = type == CallType.video;
    if (!entitlement.canMakeCall(isVideo: isVideo)) {
      PremiumUpgradeDialog.show(
        context,
        featureName: isVideo ? 'Video Calling' : 'Voice Calling',
      );
      return;
    }

    ref
        .read(callManagerProvider.notifier)
        .startCall(
          channelId: user.channelId,
          calleePartnerId: user.partnerId,
          calleeName: user.name,
          callType: type,
        );
    final route = type == CallType.video ? '/video-call' : '/audio-call';
    context.push(
      route,
      extra: {
        'callee_name': user.name,
        'partner_id': user.partnerId,
        'channel_id': user.channelId,
      },
    );
  }

  void _openChat(ApiUserModel user) {
    context.push('/chat', extra: user);
  }

  void _showContactDetails(ApiUserModel user) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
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
                  user: user,
                  radius: 36,
                  showOnlineIndicator: true,
                ),
                const SizedBox(height: 12),
                Text(
                  user.name,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (user.email != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    user.email!,
                    style: const TextStyle(fontSize: 13, color: AppColors.grey),
                  ),
                ],
                const SizedBox(height: 6),
                Text(
                  '${user.imStatus.toUpperCase()} • Partner #${user.partnerId}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: user.isOnline ? AppColors.online : AppColors.grey,
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _openChat(user);
                        },
                        icon: const Icon(Icons.chat_bubble_rounded, size: 18),
                        label: const Text('Message'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    PremiumCallIconButton(
                      icon: Icons.phone_rounded,
                      activeColor: AppColors.primary,
                      tooltip: 'Audio Call',
                      isEntitled: ref
                          .read(premiumEntitlementProvider)
                          .canMakeVoiceCall,
                      onPressed: () {
                        Navigator.pop(ctx);
                        _initiateCall(user, CallType.audio);
                      },
                    ),
                    const SizedBox(width: 4),
                    PremiumCallIconButton(
                      icon: Icons.videocam_rounded,
                      activeColor: AppColors.accentTeal,
                      tooltip: 'Video Call',
                      isEntitled: ref
                          .read(premiumEntitlementProvider)
                          .canMakeVideoCall,
                      onPressed: () {
                        Navigator.pop(ctx);
                        _initiateCall(user, CallType.video);
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final usersState = ref.watch(usersApiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final filteredUsers = usersState.users.where((user) {
      final query = _searchQuery.trim().toLowerCase();
      if (query.isEmpty) return true;
      return user.name.toLowerCase().contains(query) ||
          (user.email ?? '').toLowerCase().contains(query);
    }).toList();

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: ReusableAppBars.standard(
        context: context,
        title: 'Contacts',
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh',
            onPressed: () => ref.read(usersApiProvider.notifier).fetchUsers(),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: TextField(
              controller: _searchController,
              onChanged: (val) => setState(() => _searchQuery = val),
              decoration: InputDecoration(
                hintText: 'Search contacts by name or email...',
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
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${filteredUsers.length} ${filteredUsers.length == 1 ? 'Contact' : 'Contacts'}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.lightTextSecondary,
                  ),
                ),
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.online,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${filteredUsers.where((u) => u.isOnline).length} Online',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.online,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: usersState.isLoading && usersState.users.isEmpty
                ? const ChatListSkeleton()
                : usersState.error != null && usersState.users.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.cloud_off_rounded,
                            size: 48,
                            color: AppColors.error,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            usersState.error!,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 14),
                          ElevatedButton.icon(
                            onPressed: () => ref
                                .read(usersApiProvider.notifier)
                                .fetchUsers(),
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: () async {
                      await ref.read(usersApiProvider.notifier).fetchUsers();
                    },
                    child: filteredUsers.isEmpty
                        ? ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: [
                              SizedBox(
                                height:
                                    MediaQuery.of(context).size.height * 0.5,
                                child: EmptyStateWidget(
                                  icon: Icons.people_outline_rounded,
                                  title: _searchQuery.isEmpty
                                      ? 'No Contacts Found'
                                      : 'No Results',
                                  subtitle: _searchQuery.isEmpty
                                      ? 'No users are currently available on this Odoo database.'
                                      : 'Try searching with a different name or email address.',
                                ),
                              ),
                            ],
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            itemCount: filteredUsers.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              return _buildContactCard(
                                filteredUsers[index],
                                isDark,
                              );
                            },
                          ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildContactCard(ApiUserModel user, bool isDark) {
    final subtitleText = user.isOnline
        ? 'Online now'
        : user.isAway
        ? 'Away'
        : (user.lastMessageDate != null
              ? DateTimeUtils.formatLastSeen(user.lastMessageDate)
              : (user.email ?? 'Offline'));

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: () => _openChat(user),
          onLongPress: () => _showContactDetails(user),
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => _showContactDetails(user),
                  child: UserAvatarWidget(
                    user: user,
                    radius: 24,
                    showOnlineIndicator: true,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user.name,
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
                      const SizedBox(height: 3),
                      Text(
                        subtitleText,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: user.isOnline
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: user.isOnline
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
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PremiumCallIconButton(
                      icon: Icons.phone_outlined,
                      iconSize: 20,
                      activeColor: AppColors.primary,
                      tooltip: 'Audio Call',
                      isEntitled: ref
                          .watch(premiumEntitlementProvider)
                          .canMakeVoiceCall,
                      onPressed: () => _initiateCall(user, CallType.audio),
                    ),
                    PremiumCallIconButton(
                      icon: Icons.videocam_outlined,
                      iconSize: 22,
                      activeColor: AppColors.accentTeal,
                      tooltip: 'Video Call',
                      isEntitled: ref
                          .watch(premiumEntitlementProvider)
                          .canMakeVideoCall,
                      onPressed: () => _initiateCall(user, CallType.video),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
