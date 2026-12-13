import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/utils/html_utils.dart';

class ApiUserModel {
  final int id;
  final String name;
  final String? email; // can be false (bool) from Odoo when not set
  final int partnerId;
  final int? channelId;
  final String? avatar; // Base64 encoded image string
  final String imStatus;
  final DateTime? lastMessageDate;
  final String? lastMessagePreview;
  final int unreadCount;

  ApiUserModel({
    required this.id,
    required this.name,
    this.email,
    required this.partnerId,
    this.channelId,
    this.avatar,
    required this.imStatus,
    this.lastMessageDate,
    this.lastMessagePreview,
    this.unreadCount = 0,
  });

  factory ApiUserModel.fromJson(Map<String, dynamic> json) {
    final rawEmail = json['email'];
    final String? email =
        (rawEmail is String && rawEmail.trim().isNotEmpty) ? rawEmail : null;

    final rawDate = json['last_message_date'];
    final DateTime? lastMessageDate = rawDate is String
        ? DateTimeUtils.parseOdooDate(rawDate)
        : null;

    final rawChannelId = json['channel_id'];
    final int? channelId = rawChannelId is int
        ? rawChannelId
        : (rawChannelId != null ? int.tryParse(rawChannelId.toString()) : null);

    final rawAvatar = json['avatar'];
    final String? avatar =
        (rawAvatar is String && rawAvatar != 'false' && rawAvatar.isNotEmpty)
            ? rawAvatar
            : null;

    final rawLastMsg =
        json['last_message'] ?? json['last_message_body'] ?? json['last_message_preview'];
    final String? lastMessagePreview = rawLastMsg is String && rawLastMsg.isNotEmpty
        ? HtmlUtils.stripHtml(rawLastMsg)
        : null;

    return ApiUserModel(
      id: (json['id'] is int)
          ? json['id'] as int
          : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? json['name'] as String
          : 'User',
      email: email,
      partnerId: (json['partner_id'] is int)
          ? json['partner_id'] as int
          : int.tryParse(json['partner_id']?.toString() ?? '0') ?? 0,
      channelId: channelId,
      avatar: avatar,
      imStatus: (json['im_status'] as String?) ?? 'offline',
      lastMessageDate: lastMessageDate,
      lastMessagePreview: lastMessagePreview,
      unreadCount: (json['unread_count'] is int)
          ? json['unread_count'] as int
          : int.tryParse(json['unread_count']?.toString() ?? '0') ?? 0,
    );
  }

  ApiUserModel copyWith({
    int? id,
    String? name,
    String? email,
    int? partnerId,
    int? channelId,
    String? avatar,
    String? imStatus,
    DateTime? lastMessageDate,
    String? lastMessagePreview,
    int? unreadCount,
  }) {
    return ApiUserModel(
      id: id ?? this.id,
      name: name ?? this.name,
      email: email ?? this.email,
      partnerId: partnerId ?? this.partnerId,
      channelId: channelId ?? this.channelId,
      avatar: avatar ?? this.avatar,
      imStatus: imStatus ?? this.imStatus,
      lastMessageDate: lastMessageDate ?? this.lastMessageDate,
      lastMessagePreview: lastMessagePreview ?? this.lastMessagePreview,
      unreadCount: unreadCount ?? this.unreadCount,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'email': email,
      'partner_id': partnerId,
      if (channelId != null) 'channel_id': channelId,
      'avatar': avatar,
      'im_status': imStatus,
      'last_message_date': lastMessageDate?.toUtc().toIso8601String(),
      if (lastMessagePreview != null) 'last_message_preview': lastMessagePreview,
      'unread_count': unreadCount,
    };
  }

  bool get isOnline => imStatus == 'online';
  bool get isAway => imStatus == 'away';
  bool get isActive => imStatus != 'offline';
  bool get hasAvatar => avatar != null && avatar!.isNotEmpty;
}

class UsersResponse {
  final bool success;
  final List<ApiUserModel> users;

  UsersResponse({required this.success, required this.users});

  factory UsersResponse.fromJson(Map<String, dynamic> json) {
    final rawList = json['users'] as List? ?? json['data'] as List? ?? const [];
    return UsersResponse(
      success: json['success'] as bool? ?? (json['status'] == 'success'),
      users: rawList
          .whereType<Map>()
          .map((user) => ApiUserModel.fromJson(user.cast<String, dynamic>()))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'success': success,
      'users': users.map((user) => user.toJson()).toList(),
    };
  }
}
