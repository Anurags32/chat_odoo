import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/user_avatar_widget.dart';
import '../../../auth/data/providers/auth_api_provider.dart';
import '../../data/providers/group_api_provider.dart';

class CreateGroupDialog extends ConsumerStatefulWidget {
  const CreateGroupDialog({super.key});

  @override
  ConsumerState<CreateGroupDialog> createState() => _CreateGroupDialogState();
}

class _CreateGroupDialogState extends ConsumerState<CreateGroupDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _memberSearchController = TextEditingController();
  final Set<int> _selectedMembers = {};
  int _currentStep = 0;
  bool _isCreating = false;
  String _memberQuery = '';

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _memberSearchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenH = MediaQuery.of(context).size.height;

    return Dialog(
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 460,
          maxHeight: screenH * 0.82,
        ),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildHeader(isDark),
              const SizedBox(height: 18),
              Flexible(
                child: _currentStep == 0
                    ? _buildGroupDetailsStep(isDark)
                    : _buildMemberSelectionStep(isDark),
              ),
              const SizedBox(height: 16),
              _buildButtons(isDark),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(bool isDark) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(11),
          decoration: const BoxDecoration(
            gradient: AppColors.buttonGradient,
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.group_add, color: Colors.white, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Create New Group',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                  color: isDark
                      ? AppColors.darkTextPrimary
                      : AppColors.lightTextPrimary,
                ),
              ),
              Text(
                _currentStep == 0
                    ? 'Step 1 of 2: Group Details'
                    : 'Step 2 of 2: Add Members',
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
      ],
    );
  }

  Widget _buildGroupDetailsStep(bool isDark) {
    return Form(
      key: _formKey,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Group Name',
                hintText: 'e.g. Engineering Team',
                prefixIcon: Icon(Icons.group_rounded, color: AppColors.primary),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Please enter a group name';
                }
                if (value.trim().length < 2) {
                  return 'Name must be at least 2 characters';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _descriptionController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Description (optional)',
                hintText: 'What is this group about?',
                prefixIcon: Icon(
                  Icons.description_outlined,
                  color: AppColors.primary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMemberSelectionStep(bool isDark) {
    final usersState = ref.watch(usersApiProvider);

    if (usersState.isLoading && usersState.users.isEmpty) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }

    if (usersState.error != null && usersState.users.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: AppColors.error),
            const SizedBox(height: 12),
            Text(usersState.error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => ref.read(usersApiProvider.notifier).fetchUsers(),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    final q = _memberQuery.trim().toLowerCase();
    final users = usersState.users.where((u) {
      if (q.isEmpty) return true;
      return u.name.toLowerCase().contains(q) ||
          (u.email ?? '').toLowerCase().contains(q);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _memberSearchController,
          onChanged: (v) => setState(() => _memberQuery = v),
          decoration: const InputDecoration(
            hintText: 'Search members...',
            prefixIcon: Icon(Icons.search_rounded, size: 18),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.people_outline,
                color: AppColors.primary,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(
                '${_selectedMembers.length} member${_selectedMembers.length != 1 ? 's' : ''} selected',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Flexible(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: users.length,
            itemBuilder: (context, index) {
              final user = users[index];
              final isSelected = _selectedMembers.contains(user.partnerId);
              return CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: isSelected,
                activeColor: AppColors.primary,
                onChanged: (value) {
                  setState(() {
                    if (value == true) {
                      _selectedMembers.add(user.partnerId);
                    } else {
                      _selectedMembers.remove(user.partnerId);
                    }
                  });
                },
                secondary: UserAvatarWidget(user: user, radius: 18),
                title: Text(
                  user.name,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  user.email ?? (user.isOnline ? 'Online' : 'Offline'),
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.lightTextSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildButtons(bool isDark) {
    final groupState = ref.watch(groupApiProvider);
    final busy = _isCreating || groupState.isCreating;

    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton(
          onPressed: busy
              ? null
              : () {
                  if (_currentStep == 1) {
                    setState(() => _currentStep = 0);
                  } else {
                    Navigator.of(context).pop();
                  }
                },
          child: Text(_currentStep == 1 ? 'Back' : 'Cancel'),
        ),
        const SizedBox(width: 10),
        ElevatedButton(
          onPressed: busy
              ? null
              : (_currentStep == 0 ? _goToMemberSelection : _createGroup),
          child: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text(_currentStep == 0 ? 'Next' : 'Create Group'),
        ),
      ],
    );
  }

  void _goToMemberSelection() {
    if (_formKey.currentState!.validate()) {
      setState(() => _currentStep = 1);
      if (ref.read(usersApiProvider).users.isEmpty) {
        ref.read(usersApiProvider.notifier).fetchUsers();
      }
    }
  }

  Future<void> _createGroup() async {
    if (_selectedMembers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select at least one member'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    setState(() => _isCreating = true);

    final group = await ref
        .read(groupApiProvider.notifier)
        .createGroup(
          groupName: _nameController.text.trim(),
          partnerIds: _selectedMembers.toList(),
          description: _descriptionController.text.trim(),
        );

    if (!mounted) return;
    setState(() => _isCreating = false);

    if (group != null) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Group "${group.name}" created!'),
          backgroundColor: AppColors.success,
        ),
      );
    } else {
      final error =
          ref.read(groupApiProvider).error ?? 'Failed to create group';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error), backgroundColor: AppColors.error),
      );
    }
  }
}
