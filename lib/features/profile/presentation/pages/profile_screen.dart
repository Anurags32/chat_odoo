import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/entitlements/premium_entitlement.dart';
import '../../../../core/entitlements/premium_upgrade_dialog.dart';
import '../../../../core/network/api_constants.dart';
import '../../../../core/network/odoo_bus_service.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/security/app_lock_provider.dart';
import '../../../../core/security/app_lock_service.dart';
import '../../../../core/services/notification_service.dart';
import '../../../../core/storage/storage_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/theme_provider.dart';
import '../../../../core/widgets/reusable_app_bars.dart';
import '../../../../core/widgets/base64_avatar.dart';
import '../../../auth/data/providers/auth_api_provider.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  Map<String, dynamic>? _userData;
  String? _serverUrl;
  String? _database;
  Map<String, dynamic> _notifCaps = const {};
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadProfileData();
  }

  Future<void> _loadProfileData() async {
    final data = await StorageService.instance.getUserData();
    final server = await StorageService.instance.getServerUrl();
    final db = await StorageService.instance.getDatabase();
    final caps = await NotificationService.instance.getNativeCapabilities();

    if (!mounted) return;
    setState(() {
      _userData = data;
      _serverUrl = server ?? ApiConstants.serverUrl;
      _database = db ?? ApiConstants.database;
      _notifCaps = caps;
      _isLoading = false;
    });
  }

  void _showLogoutConfirmation() {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark
            ? AppColors.darkSurface
            : AppColors.lightSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Sign Out',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        content: const Text(
          'Are you sure you want to sign out from this device?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(
              'Cancel',
              style: TextStyle(
                color: isDark
                    ? AppColors.darkTextSecondary
                    : AppColors.lightTextSecondary,
              ),
            ),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await ref.read(authProvider.notifier).logout();
              if (mounted) {
                context.go(AppRouter.login);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
  }

  Future<void> _showLockTimeoutPicker(int currentSeconds) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Auto-Lock Timeout',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              ...AppLockService.supportedTimeouts.map((secs) {
                final selected = secs == currentSeconds;
                return ListTile(
                  leading: Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded,
                    color: selected ? AppColors.primary : AppColors.grey,
                  ),
                  title: Text(AppLockService.formatTimeoutLabel(secs)),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    await ref
                        .read(appLockProvider.notifier)
                        .setLockTimeoutSeconds(secs);
                  },
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showSetPinDialog(bool hasPin) async {
    final controller = TextEditingController();
    final confirmController = TextEditingController();
    String? err;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor:
              isDark ? AppColors.darkSurface : AppColors.lightSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(hasPin ? 'Change App PIN' : 'Set App Lock PIN'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 4,
                decoration: const InputDecoration(
                  labelText: 'Enter 4-digit PIN',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: confirmController,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 4,
                decoration: const InputDecoration(
                  labelText: 'Confirm 4-digit PIN',
                  counterText: '',
                ),
              ),
              if (err != null) ...[
                const SizedBox(height: 10),
                Text(
                  err!,
                  style: const TextStyle(color: AppColors.error, fontSize: 12),
                ),
              ],
            ],
          ),
          actions: [
            if (hasPin)
              TextButton(
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  await ref.read(appLockProvider.notifier).removeCustomPin();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Custom App PIN removed')),
                    );
                  }
                },
                child: const Text(
                  'Remove',
                  style: TextStyle(color: AppColors.error),
                ),
              ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                final p1 = controller.text.trim();
                final p2 = confirmController.text.trim();
                if (!RegExp(r'^\d{4}$').hasMatch(p1)) {
                  setDialogState(() => err = 'PIN must be exactly 4 digits.');
                  return;
                }
                if (p1 != p2) {
                  setDialogState(() => err = 'PINs do not match.');
                  return;
                }
                final ok = await ref
                    .read(appLockProvider.notifier)
                    .updateCustomPin(p1);
                if (ctx.mounted) Navigator.of(ctx).pop();
                if (ok && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('App Lock PIN saved securely')),
                  );
                }
              },
              child: const Text('Save PIN'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    confirmController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeMode = ref.watch(themeModeProvider);
    final lockState = ref.watch(appLockProvider);
    final entitlement = ref.watch(premiumEntitlementProvider);
    final userName = _userData?['user_name'] as String? ?? 'User';
    final userId = _userData?['user_id']?.toString() ?? 'N/A';
    final partnerId = _userData?['partner_id']?.toString();
    final email = _userData?['email'] as String?;
    final avatar = _userData?['avatar'] as String?;
    final notifEnabled = _notifCaps['areNotificationsEnabled'] as bool?;

    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: ReusableAppBars.standard(
        context: context,
        title: 'Profile',
        actions: [
          IconButton(
            icon: const Icon(Icons.logout_rounded, color: AppColors.error),
            tooltip: 'Sign Out',
            onPressed: _showLogoutConfirmation,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              children: [
                // User Avatar & Name Card
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.darkSurface
                        : AppColors.lightSurface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.lightBorder,
                    ),
                  ),
                  child: Column(
                    children: [
                      StreamBuilder<BusStatus>(
                        stream: OdooBusService.instance.statusStream,
                        initialData: OdooBusService.instance.status,
                        builder: (context, snapshot) {
                          final connected = snapshot.data == BusStatus.connected;
                          return Stack(
                            children: [
                              Base64Avatar(
                                base64String: avatar,
                                fallbackText: userName,
                                radius: 44,
                              ),
                              Positioned(
                                right: 2,
                                bottom: 2,
                                child: Container(
                                  width: 20,
                                  height: 20,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: connected
                                        ? AppColors.online
                                        : AppColors.away,
                                    border: Border.all(
                                      color: isDark
                                          ? AppColors.darkSurface
                                          : Colors.white,
                                      width: 3,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      Text(
                        userName,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: isDark
                              ? AppColors.darkTextPrimary
                              : AppColors.lightTextPrimary,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      if (email != null && email.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          email,
                          style: TextStyle(
                            fontSize: 14,
                            color: isDark
                                ? AppColors.darkTextSecondary
                                : AppColors.lightTextSecondary,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      StreamBuilder<BusStatus>(
                        stream: OdooBusService.instance.statusStream,
                        initialData: OdooBusService.instance.status,
                        builder: (context, snapshot) {
                          final busStatus =
                              snapshot.data ?? OdooBusService.instance.status;
                          final isOnline = busStatus == BusStatus.connected;
                          final label = isOnline
                              ? 'Connected to Odoo Live Bus'
                              : (busStatus == BusStatus.connecting
                                    ? 'Connecting to Odoo Bus...'
                                    : 'Disconnected — Tap to Reconnect');
                          return InkWell(
                            onTap: () {
                              if (isOnline) {
                                OdooBusService.instance.sendPresenceUpdate(
                                  inactivityPeriodMs: 0,
                                );
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Presence synced with Odoo Discuss',
                                    ),
                                  ),
                                );
                              } else {
                                OdooBusService.instance.connect();
                              }
                            },
                            borderRadius: BorderRadius.circular(20),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: (isOnline
                                        ? AppColors.online
                                        : AppColors.away)
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 8,
                                    height: 8,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: isOnline
                                          ? AppColors.online
                                          : AppColors.away,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    label,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: isOnline
                                          ? AppColors.online
                                          : AppColors.away,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Appearance Card
                _buildSectionHeader('APPEARANCE & NOTIFICATIONS', isDark),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.darkSurface
                        : AppColors.lightSurface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.lightBorder,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Theme Mode',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<ThemeMode>(
                          segments: const [
                            ButtonSegment(
                              value: ThemeMode.system,
                              label: Text('System'),
                              icon: Icon(Icons.brightness_auto_rounded, size: 16),
                            ),
                            ButtonSegment(
                              value: ThemeMode.light,
                              label: Text('Light'),
                              icon: Icon(Icons.light_mode_rounded, size: 16),
                            ),
                            ButtonSegment(
                              value: ThemeMode.dark,
                              label: Text('Dark'),
                              icon: Icon(Icons.dark_mode_rounded, size: 16),
                            ),
                          ],
                          selected: {themeMode},
                          onSelectionChanged: (set) {
                            ref
                                .read(themeModeProvider.notifier)
                                .setThemeMode(set.first);
                          },
                        ),
                      ),
                      const Divider(height: 24),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.notifications_outlined,
                            size: 18,
                            color: AppColors.primary,
                          ),
                        ),
                        title: const Text(
                          'Push & Quick Reply Notifications',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          notifEnabled == true
                              ? 'Enabled (Direct Reply ready)'
                              : (notifEnabled == false
                                    ? 'Disabled — tap to request permission'
                                    : 'Tap to check notification permissions'),
                          style: TextStyle(
                            fontSize: 12,
                            color: notifEnabled == true
                                ? AppColors.success
                                : AppColors.grey,
                          ),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () async {
                          final granted = await NotificationService.instance
                              .requestPermissions();
                          await _loadProfileData();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                granted
                                    ? 'Notifications enabled'
                                    : 'Enable notifications in device settings',
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Odoo Backend Information Card
                _buildSectionHeader('ODOO BACKEND CONNECTION', isDark),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.darkSurface
                        : AppColors.lightSurface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.lightBorder,
                    ),
                  ),
                  child: Column(
                    children: [
                      _buildInfoRow(
                        icon: Icons.dns_rounded,
                        title: 'Server URL',
                        value: _serverUrl ?? 'N/A',
                        isDark: isDark,
                      ),
                      const Divider(height: 22),
                      _buildInfoRow(
                        icon: Icons.storage_rounded,
                        title: 'Database',
                        value: _database ?? 'N/A',
                        isDark: isDark,
                      ),
                      const Divider(height: 22),
                      _buildInfoRow(
                        icon: Icons.badge_outlined,
                        title: 'User / Partner ID',
                        value: partnerId != null
                            ? 'User #$userId • Partner #$partnerId'
                            : 'User #$userId',
                        isDark: isDark,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Security & App Lock Card
                _buildSectionHeader('SECURITY & APP LOCK', isDark),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.darkSurface
                        : AppColors.lightSurface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.lightBorder,
                    ),
                  ),
                  child: Column(
                    children: [
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        secondary: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.lock_outline_rounded,
                            size: 18,
                            color: AppColors.primary,
                          ),
                        ),
                        title: const Text(
                          'App Lock on Screen Lock / Switch',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          lockState.isEnabled
                              ? 'Requires authentication when returning to chats'
                              : 'Disabled — chats open directly after unlock',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.grey,
                          ),
                        ),
                        value: lockState.isEnabled,
                        onChanged: (val) =>
                            ref.read(appLockProvider.notifier).setEnabled(val),
                      ),
                      if (lockState.isEnabled) ...[
                        const Divider(height: 18),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.timer_outlined,
                              size: 18,
                              color: AppColors.primary,
                            ),
                          ),
                          title: const Text(
                            'Auto-Lock Timeout',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            AppLockService.formatTimeoutLabel(
                              lockState.lockTimeoutSeconds,
                            ),
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => _showLockTimeoutPicker(
                            lockState.lockTimeoutSeconds,
                          ),
                        ),
                        const Divider(height: 18),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.dialpad_rounded,
                              size: 18,
                              color: AppColors.primary,
                            ),
                          ),
                          title: Text(
                            lockState.hasCustomPin
                                ? 'Change Fallback App PIN'
                                : 'Set Fallback App PIN',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            lockState.hasCustomPin
                                ? '4-digit encrypted PIN configured'
                                : 'Optional backup PIN if biometrics unavailable',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.grey,
                            ),
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => _showSetPinDialog(lockState.hasCustomPin),
                        ),
                        const Divider(height: 18),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppColors.accentOrange.withValues(
                                alpha: 0.12,
                              ),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.phonelink_lock_rounded,
                              size: 18,
                              color: AppColors.accentOrange,
                            ),
                          ),
                          title: const Text(
                            'Lock App Now',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: const Text(
                            'Test app lock immediately (preserves Odoo session)',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.grey,
                            ),
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () =>
                              ref.read(appLockProvider.notifier).lockNow(),
                        ),
                      ],
                      const Divider(height: 22),
                      _buildInfoRow(
                        icon: Icons.verified_user_outlined,
                        title: 'Session Token & Cookie Storage',
                        value: 'Encrypted Keychain / Keystore Only',
                        isDark: isDark,
                        color: AppColors.success,
                      ),
                      const Divider(height: 22),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF59E0B).withValues(
                              alpha: 0.14,
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.workspace_premium_rounded,
                            size: 18,
                            color: Color(0xFFD97706),
                          ),
                        ),
                        title: Text(
                          entitlement.planName,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        subtitle: Text(
                          entitlement.isPremiumUser
                              ? 'Voice & Video Calling Unlocked'
                              : 'Voice & Video Calling requires Premium',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.grey,
                          ),
                        ),
                        trailing: entitlement.isPremiumUser
                            ? const Icon(
                                Icons.check_circle_rounded,
                                color: AppColors.success,
                              )
                            : const Text(
                                'Upgrade',
                                style: TextStyle(
                                  color: Color(0xFFD97706),
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                        onTap: entitlement.isPremiumUser
                            ? null
                            : () => PremiumUpgradeDialog.show(
                                context,
                                featureName: 'Voice & Video Calling',
                              ),
                      ),
                      const Divider(height: 22),
                      _buildInfoRow(
                        icon: Icons.info_outline_rounded,
                        title: 'Application',
                        value: 'Virupaksh IT Solution v1.0.0',
                        isDark: isDark,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                // Sign Out Button
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: OutlinedButton.icon(
                    onPressed: _showLogoutConfirmation,
                    icon: const Icon(
                      Icons.logout_rounded,
                      color: AppColors.error,
                    ),
                    label: const Text(
                      'Sign Out',
                      style: TextStyle(
                        color: AppColors.error,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: AppColors.error, width: 1.5),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 32),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title, bool isDark) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
          color: isDark
              ? AppColors.darkTextSecondary
              : AppColors.lightTextSecondary,
        ),
      ),
    );
  }

  Widget _buildInfoRow({
    required IconData icon,
    required String title,
    required String value,
    required bool isDark,
    Color? color,
  }) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: AppColors.primary),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 12,
                  color: isDark
                      ? AppColors.darkTextSecondary
                      : AppColors.lightTextSecondary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color:
                      color ??
                      (isDark
                          ? AppColors.darkTextPrimary
                          : AppColors.lightTextPrimary),
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
