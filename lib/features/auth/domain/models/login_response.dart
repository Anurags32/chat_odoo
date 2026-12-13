class LoginResponse {
  final String status;
  final int userId;
  final String userName;
  final String sessionToken;
  final String expiryTime;

  LoginResponse({
    required this.status,
    required this.userId,
    required this.userName,
    required this.sessionToken,
    required this.expiryTime,
  });

  factory LoginResponse.fromJson(Map<String, dynamic> json) {
    final result = (json['result'] is Map)
        ? (json['result'] as Map).cast<String, dynamic>()
        : json;
    return LoginResponse(
      status: result['status']?.toString() ?? 'success',
      userId: (result['user_id'] is int)
          ? result['user_id'] as int
          : int.tryParse(result['user_id']?.toString() ?? '0') ?? 0,
      userName: result['user_name']?.toString() ?? 'User',
      sessionToken: result['session_token']?.toString() ?? '',
      expiryTime: result['expiry_time']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'status': status,
      'user_id': userId,
      'user_name': userName,
      'session_token': sessionToken,
      'expiry_time': expiryTime,
    };
  }
}
