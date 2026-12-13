import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/utils/html_utils.dart';
import '../../../chat/domain/models/channel_model.dart';

class GroupMember {
  final int partnerId;
  final String name;
  final String? avatar;
  final String? imStatus;

  GroupMember({
    required this.partnerId,
    required this.name,
    this.avatar,
    this.imStatus,
  });

  factory GroupMember.fromJson(Map<String, dynamic> json) {
    final rawAvatar = json['avatar'];
    return GroupMember(
      partnerId: (json['partner_id'] is int)
          ? json['partner_id'] as int
          : int.tryParse(
                (json['partner_id'] ?? json['id'])?.toString() ?? '0',
              ) ??
              0,
      name: json['name']?.toString() ?? 'Member',
      avatar: (rawAvatar is String && rawAvatar != 'false' && rawAvatar.isNotEmpty)
          ? rawAvatar
          : null,
      imStatus: json['im_status'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'partner_id': partnerId,
      'name': name,
      if (avatar != null) 'avatar': avatar,
      if (imStatus != null) 'im_status': imStatus,
    };
  }
}

class GroupLastMessage {
  final int id;
  final String body;
  final DateTime date;
  final int authorId;
  final String authorName;

  GroupLastMessage({
    required this.id,
    required this.body,
    required this.date,
    required this.authorId,
    required this.authorName,
  });

  factory GroupLastMessage.fromJson(Map<String, dynamic> json) {
    final author = (json['author'] is Map)
        ? (json['author'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    return GroupLastMessage(
      id: (json['id'] is int)
          ? json['id'] as int
          : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      body: json['body']?.toString() ?? '',
      date:
          DateTimeUtils.parseOdooDate(json['date']?.toString()) ??
          DateTime.now(),
      authorId: (author['id'] is int)
          ? author['id'] as int
          : int.tryParse(author['id']?.toString() ?? '0') ?? 0,
      authorName: author['name']?.toString() ?? 'User',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'body': body,
      'date': date.toUtc().toIso8601String(),
      'author': {'id': authorId, 'name': authorName},
    };
  }

  String get plainBody => HtmlUtils.stripHtml(body);
}

class GroupModel {
  final int channelId;
  final String name;
  final int memberCount;
  final List<GroupMember>? members;
  final String? description;
  final String? avatar;
  final GroupLastMessage? lastMessageInfo;
  final int unreadCount;

  GroupModel({
    required this.channelId,
    required this.name,
    required this.memberCount,
    this.members,
    this.description,
    this.avatar,
    this.lastMessageInfo,
    this.unreadCount = 0,
  });

  factory GroupModel.fromJson(Map<String, dynamic> json) {
    GroupLastMessage? lastMsg;
    final rawLastMsg = json['last_message_date'] ?? json['last_message'];
    if (rawLastMsg is Map) {
      lastMsg = GroupLastMessage.fromJson(rawLastMsg.cast<String, dynamic>());
    }

    final rawDesc = json['description'];
    final rawAvatar = json['avatar'];
    final rawMembers = json['members'] as List?;

    return GroupModel(
      channelId: (json['channel_id'] is int)
          ? json['channel_id'] as int
          : int.tryParse((json['channel_id'] ?? json['id'])?.toString() ?? '0') ??
              0,
      name:
          json['group_name']?.toString() ??
          json['name']?.toString() ??
          'Group',
      memberCount: (json['member_count'] is int)
          ? json['member_count'] as int
          : int.tryParse(json['member_count']?.toString() ?? '') ??
              (rawMembers?.length ?? 0),
      members: rawMembers
          ?.whereType<Map>()
          .map((m) => GroupMember.fromJson(m.cast<String, dynamic>()))
          .toList(),
      description: (rawDesc is String && rawDesc != 'false' && rawDesc.isNotEmpty)
          ? rawDesc
          : null,
      avatar: (rawAvatar is String && rawAvatar != 'false' && rawAvatar.isNotEmpty)
          ? rawAvatar
          : null,
      lastMessageInfo: lastMsg,
      unreadCount: (json['unread_count'] is int)
          ? json['unread_count'] as int
          : int.tryParse(json['unread_count']?.toString() ?? '0') ?? 0,
    );
  }

  GroupModel copyWith({
    int? channelId,
    String? name,
    int? memberCount,
    List<GroupMember>? members,
    String? description,
    String? avatar,
    GroupLastMessage? lastMessageInfo,
    int? unreadCount,
  }) {
    return GroupModel(
      channelId: channelId ?? this.channelId,
      name: name ?? this.name,
      memberCount: memberCount ?? this.memberCount,
      members: members ?? this.members,
      description: description ?? this.description,
      avatar: avatar ?? this.avatar,
      lastMessageInfo: lastMessageInfo ?? this.lastMessageInfo,
      unreadCount: unreadCount ?? this.unreadCount,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'channel_id': channelId,
      'group_name': name,
      'member_count': memberCount,
      'members': members?.map((m) => m.toJson()).toList(),
      'description': description,
      'avatar': avatar,
      if (lastMessageInfo != null) 'last_message_date': lastMessageInfo!.toJson(),
      'unread_count': unreadCount,
    };
  }

  String get id => channelId.toString();
  String? get lastMessage => lastMessageInfo?.plainBody;
  DateTime? get lastMessageTime => lastMessageInfo?.date;
}

class GetAllGroupsResponse {
  final bool success;
  final int totalGroups;
  final List<GroupModel> groups;

  GetAllGroupsResponse({
    required this.success,
    required this.totalGroups,
    required this.groups,
  });

  factory GetAllGroupsResponse.fromJson(Map<String, dynamic> json) {
    final list = (json['groups'] as List? ?? const [])
        .whereType<Map>()
        .map((g) => GroupModel.fromJson(g.cast<String, dynamic>()))
        .toList();
    return GetAllGroupsResponse(
      success: json['success'] as bool? ?? true,
      totalGroups: (json['total_groups'] is int)
          ? json['total_groups'] as int
          : list.length,
      groups: list,
    );
  }
}

class CreateGroupResponse {
  final bool success;
  final GroupModel group;

  CreateGroupResponse({required this.success, required this.group});

  factory CreateGroupResponse.fromJson(Map<String, dynamic> json) {
    return CreateGroupResponse(
      success: json['success'] as bool? ?? true,
      group: GroupModel.fromJson(
        (json['group'] as Map).cast<String, dynamic>(),
      ),
    );
  }
}

class SendGroupMessageResponse {
  final bool success;
  final int messageId;
  final int groupId;
  final int attachmentCount;
  final ChatMessageModel? message;

  SendGroupMessageResponse({
    required this.success,
    required this.messageId,
    required this.groupId,
    required this.attachmentCount,
    this.message,
  });

  factory SendGroupMessageResponse.fromJson(Map<String, dynamic> json) {
    final msgMap = json['message'];
    return SendGroupMessageResponse(
      success: json['success'] as bool? ?? true,
      messageId: (json['message_id'] is int)
          ? json['message_id'] as int
          : int.tryParse(json['message_id']?.toString() ?? '0') ?? 0,
      groupId: (json['group_id'] is int)
          ? json['group_id'] as int
          : int.tryParse(
                (json['group_id'] ?? json['channel_id'])?.toString() ?? '0',
              ) ??
              0,
      attachmentCount: (json['attachment_count'] is int)
          ? json['attachment_count'] as int
          : int.tryParse(json['attachment_count']?.toString() ?? '0') ?? 0,
      message: msgMap is Map
          ? ChatMessageModel.fromJson(msgMap.cast<String, dynamic>())
          : null,
    );
  }
}

class GroupMessage {
  final int messageId;
  final String body;
  final int senderId;
  final String senderName;
  final String? senderAvatar;
  final DateTime date;
  final bool isMe;
  final List<MessageAttachment> attachments;
  final String? replyToText;
  final String? replyToAuthor;
  final int? replyToId;
  final Map<String, MessageReactionDetail> reactionDetails;
  final bool isForwarded;
  final bool isDeleted;
  final bool isPinned;
  final bool isStarred;
  final bool isEdited;
  final String deliveryStatus;

  GroupMessage({
    required this.messageId,
    required this.body,
    required this.senderId,
    required this.senderName,
    this.senderAvatar,
    required this.date,
    required this.isMe,
    this.attachments = const [],
    this.replyToText,
    this.replyToAuthor,
    this.replyToId,
    this.reactionDetails = const {},
    this.isForwarded = false,
    this.isDeleted = false,
    this.isPinned = false,
    this.isStarred = false,
    this.isEdited = false,
    this.deliveryStatus = 'sent',
  });

  factory GroupMessage.fromJson(Map<String, dynamic> json) {
    final chatMsg = ChatMessageModel.fromJson({
      ...json,
      'id': json['id'] ?? json['message_id'] ?? 0,
    });
    return GroupMessage.fromChatMessage(chatMsg);
  }

  factory GroupMessage.fromChatMessage(ChatMessageModel m) {
    return GroupMessage(
      messageId: m.id,
      body: m.body,
      senderId: m.author.id,
      senderName: m.author.name,
      senderAvatar: m.author.avatar,
      date: m.parsedDate ?? DateTime.now(),
      isMe: m.isMe ?? false,
      attachments: m.attachments,
      replyToText: m.replyToText,
      replyToAuthor: m.replyToAuthor,
      replyToId: m.replyToId,
      reactionDetails: m.reactionDetails,
      isForwarded: m.isForwarded,
      isDeleted: m.isDeleted,
      isPinned: m.isPinned,
      isStarred: m.isStarred,
      isEdited: m.isEdited,
      deliveryStatus: m.deliveryStatus,
    );
  }

  String get plainBody => HtmlUtils.stripHtml(body);

  ChatMessageModel toChatMessageModel({int? channelId}) {
    return ChatMessageModel(
      id: messageId,
      body: body,
      date: date.toUtc().toIso8601String(),
      channelId: channelId,
      author: MessageAuthor(
        id: senderId,
        name: senderName,
        avatar: senderAvatar,
      ),
      isMe: isMe,
      attachments: attachments,
      replyToText: replyToText,
      replyToAuthor: replyToAuthor,
      replyToId: replyToId,
      reactionDetails: reactionDetails,
      reactions: {
        for (final e in reactionDetails.entries)
          if (e.value.count > 0) e.key: e.value.count,
      },
      isForwarded: isForwarded,
      isDeleted: isDeleted,
      isPinned: isPinned,
      isStarred: isStarred,
      isEdited: isEdited,
      deliveryStatus: deliveryStatus,
    );
  }

  Map<String, dynamic> toJson() => toChatMessageModel().toJson();
}

class GetGroupMessagesResponse {
  final bool success;
  final int channelId;
  final String channelName;
  final List<GroupMessage> messages;

  GetGroupMessagesResponse({
    required this.success,
    required this.channelId,
    required this.channelName,
    required this.messages,
  });

  factory GetGroupMessagesResponse.fromJson(Map<String, dynamic> json) {
    final channel = json['channel'] is Map
        ? (json['channel'] as Map).cast<String, dynamic>()
        : json;
    final rawMsgs = (channel['messages'] as List?) ?? const [];

    return GetGroupMessagesResponse(
      success: json['success'] as bool? ?? true,
      channelId: (channel['id'] is int)
          ? channel['id'] as int
          : int.tryParse(
                (channel['id'] ?? json['group_id'])?.toString() ?? '0',
              ) ??
              0,
      channelName: channel['name']?.toString() ?? 'Group',
      messages: rawMsgs
          .whereType<Map>()
          .map((msg) => GroupMessage.fromJson(msg.cast<String, dynamic>()))
          .toList(),
    );
  }
}

class LeaveGroupResponse {
  final bool success;
  final String message;
  final int remainingMembers;

  LeaveGroupResponse({
    required this.success,
    required this.message,
    required this.remainingMembers,
  });

  factory LeaveGroupResponse.fromJson(Map<String, dynamic> json) {
    return LeaveGroupResponse(
      success: json['success'] as bool? ?? true,
      message: json['message']?.toString() ?? 'Left group successfully',
      remainingMembers: (json['remaining_members'] is int)
          ? json['remaining_members'] as int
          : int.tryParse(json['remaining_members']?.toString() ?? '0') ?? 0,
    );
  }
}
