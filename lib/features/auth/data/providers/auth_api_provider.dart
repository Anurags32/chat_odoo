import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/entitlements/premium_entitlement.dart';
import '../../../../core/security/app_lock_provider.dart';
import '../services/auth_api_service.dart';
import '../../domain/models/login_response.dart';
import '../../domain/models/api_user_model.dart';

final authApiServiceProvider = Provider<AuthApiService>((ref) {
  return AuthApiService();
});

// Auth state
class AuthState {
  final bool isLoading;
  final bool isAuthenticated;
  final LoginResponse? loginData;
  final String? error;

  AuthState({
    this.isLoading = false,
    this.isAuthenticated = false,
    this.loginData,
    this.error,
  });

  AuthState copyWith({
    bool? isLoading,
    bool? isAuthenticated,
    LoginResponse? loginData,
    String? error,
  }) {
    return AuthState(
      isLoading: isLoading ?? this.isLoading,
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      loginData: loginData ?? this.loginData,
      error: error,
    );
  }
}

// Auth provider
class AuthNotifier extends StateNotifier<AuthState> {
  final AuthApiService _authApiService;
  final Ref? _ref;

  AuthNotifier(this._authApiService, [this._ref]) : super(AuthState());

  Future<void> login(
    String login,
    String password, {
    String? serverUrl,
    String? database,
  }) async {
    state = state.copyWith(isLoading: true, error: null);

    final response = await _authApiService.login(
      login: login,
      password: password,
      serverUrl: serverUrl,
      database: database,
    );

    if (response.success && response.data != null) {
      await _ref?.read(appLockProvider.notifier).onUserLoggedIn();
      state = state.copyWith(
        isLoading: false,
        isAuthenticated: true,
        loginData: response.data,
        error: null,
      );
    } else {
      state = state.copyWith(
        isLoading: false,
        isAuthenticated: false,
        error: response.message ?? 'Login failed',
      );
    }
  }

  /// Always reset local auth state upon logout even if remote logout fails offline.
  Future<void> logout() async {
    state = state.copyWith(isLoading: true, error: null);
    _ref?.read(appLockProvider.notifier).onUserLoggedOut();
    _ref?.read(premiumEntitlementProvider.notifier).reset();
    await _authApiService.logout();
    state = AuthState();
  }

  void clearError() {
    state = state.copyWith(error: null);
  }
}

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  final authApiService = ref.watch(authApiServiceProvider);
  return AuthNotifier(authApiService, ref);
});

// Users state
class UsersState {
  final bool isLoading;
  final List<ApiUserModel> users;
  final String? error;

  UsersState({this.isLoading = false, this.users = const [], this.error});

  UsersState copyWith({
    bool? isLoading,
    List<ApiUserModel>? users,
    String? error,
  }) {
    return UsersState(
      isLoading: isLoading ?? this.isLoading,
      users: users ?? this.users,
      error: error,
    );
  }
}

// Users provider
class UsersNotifier extends StateNotifier<UsersState> {
  final AuthApiService _authApiService;

  UsersNotifier(this._authApiService) : super(UsersState());

  Future<void> fetchUsers() async {
    state = state.copyWith(isLoading: state.users.isEmpty, error: null);

    final response = await _authApiService.getUsers();

    if (response.success && response.data != null) {
      state = state.copyWith(
        isLoading: false,
        users: response.data!.users,
        error: null,
      );
    } else {
      state = state.copyWith(
        isLoading: false,
        error: response.message ?? 'Failed to fetch users',
      );
    }
  }

  /// Update a contact's live presence status from Odoo Bus `im_status_updated`.
  void updateUserPresence(int partnerId, String imStatus) {
    final idx = state.users.indexWhere((u) => u.partnerId == partnerId);
    if (idx == -1) return;
    final current = state.users[idx];
    if (current.imStatus == imStatus) return;
    final updated = List<ApiUserModel>.from(state.users);
    updated[idx] = current.copyWith(imStatus: imStatus);
    state = state.copyWith(users: updated);
  }

  /// Update a contact's channelId / latest activity metadata from live messages.
  void updateUserLastActivity({
    int? partnerId,
    int? channelId,
    String? lastMessagePreview,
    DateTime? lastMessageDate,
    int? unreadCount,
  }) {
    final idx = state.users.indexWhere(
      (u) =>
          (channelId != null && channelId > 0 && u.channelId == channelId) ||
          (partnerId != null && partnerId > 0 && u.partnerId == partnerId),
    );
    if (idx == -1) return;
    final current = state.users[idx];
    final updated = List<ApiUserModel>.from(state.users);
    updated[idx] = current.copyWith(
      channelId: channelId ?? current.channelId,
      lastMessagePreview: lastMessagePreview ?? current.lastMessagePreview,
      lastMessageDate: lastMessageDate ?? current.lastMessageDate,
      unreadCount: unreadCount ?? current.unreadCount,
    );
    state = state.copyWith(users: updated);
  }

  void clearError() {
    state = state.copyWith(error: null);
  }
}

final usersApiProvider = StateNotifierProvider<UsersNotifier, UsersState>((
  ref,
) {
  final authApiService = ref.watch(authApiServiceProvider);
  return UsersNotifier(authApiService);
});
