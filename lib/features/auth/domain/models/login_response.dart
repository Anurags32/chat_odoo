class LoginResponse {
  final String status;
  final int userId;
  final String userName;
  final int? partnerId;
  final String sessionToken;
  final String expiryTime;

  LoginResponse({
    required this.status,
    required this.userId,
    required this.userName,
    this.partnerId,
    required this.sessionToken,
    required this.expiryTime,
  });

  factory LoginResponse.fromJson(Map<String, dynamic> json) {
    final result = (json['result'] is Map)
        ? (json['result'] as Map).cast<String, dynamic>()
        : json;
    final rawPartnerId = result['partner_id'];
    final parsedPartnerId = rawPartnerId is int
        ? rawPartnerId
        : int.tryParse(rawPartnerId?.toString() ?? '');
    return LoginResponse(
      status: result['status']?.toString() ?? 'success',
      userId: (result['user_id'] is int)
          ? result['user_id'] as int
          : int.tryParse(result['user_id']?.toString() ?? '0') ?? 0,
      userName: result['user_name']?.toString() ?? 'User',
      partnerId: (parsedPartnerId != null && parsedPartnerId > 0)
          ? parsedPartnerId
          : null,
      sessionToken: result['session_token']?.toString() ?? '',
      expiryTime: result['expiry_time']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'status': status,
      'user_id': userId,
      'user_name': userName,
      if (partnerId != null) 'partner_id': partnerId,
      'session_token': sessionToken,
      'expiry_time': expiryTime,
    };
  }
}
