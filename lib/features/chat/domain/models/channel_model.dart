import '../../../../core/network/attachment_url_builder.dart';
import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/utils/html_utils.dart';

class ChannelModel {
  final int id;
  final String name;
  final int partnerId;
  final List<ChatMessageModel> messages;
  final int? lastSeenMessageId;
  final int? otherPartnerSeenMessageId;
  final int? otherPartnerFetchedMessageId;
  final int unreadCount;

  ChannelModel({
    required this.id,
    required this.name,
    required this.partnerId,
    required this.messages,
    this.lastSeenMessageId,
    this.otherPartnerSeenMessageId,
    this.otherPartnerFetchedMessageId,
    this.unreadCount = 0,
  });

  factory ChannelModel.fromJson(Map<String, dynamic> json) {
    final rawMsgs = json['messages'] as List?;
    return ChannelModel(
      id: (json['id'] is int)
          ? json['id'] as int
          : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      name: json['name']?.toString() ?? 'Chat',
      partnerId: (json['partner_id'] is int)
          ? json['partner_id'] as int
          : int.tryParse(json['partner_id']?.toString() ?? '0') ?? 0,
      messages:
          rawMsgs
              ?.whereType<Map>()
              .map(
                (msg) =>
                    ChatMessageModel.fromJson(msg.cast<String, dynamic>()),
              )
              .toList() ??
          [],
      lastSeenMessageId: _parseNullableInt(json['seen_message_id']),
      otherPartnerSeenMessageId: _parseNullableInt(
        json['other_seen_message_id'],
      ),
      otherPartnerFetchedMessageId: _parseNullableInt(
        json['other_fetched_message_id'],
      ),
      unreadCount: _parseNullableInt(json['unread_count']) ?? 0,
    );
  }

  static int? _parseNullableInt(dynamic raw) {
    if (raw == null || raw == false) return null;
    if (raw is int) return raw;
    return int.tryParse(raw.toString());
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'partner_id': partnerId,
      'messages': messages.map((msg) => msg.toJson()).toList(),
      if (lastSeenMessageId != null) 'seen_message_id': lastSeenMessageId,
      if (otherPartnerSeenMessageId != null)
        'other_seen_message_id': otherPartnerSeenMessageId,
      if (otherPartnerFetchedMessageId != null)
        'other_fetched_message_id': otherPartnerFetchedMessageId,
      'unread_count': unreadCount,
    };
  }

  ChannelModel copyWith({
    int? id,
    String? name,
    int? partnerId,
    List<ChatMessageModel>? messages,
    int? lastSeenMessageId,
    int? otherPartnerSeenMessageId,
    int? otherPartnerFetchedMessageId,
    int? unreadCount,
  }) {
    return ChannelModel(
      id: id ?? this.id,
      name: name ?? this.name,
      partnerId: partnerId ?? this.partnerId,
      messages: messages ?? this.messages,
      lastSeenMessageId: lastSeenMessageId ?? this.lastSeenMessageId,
      otherPartnerSeenMessageId:
          otherPartnerSeenMessageId ?? this.otherPartnerSeenMessageId,
      otherPartnerFetchedMessageId:
          otherPartnerFetchedMessageId ?? this.otherPartnerFetchedMessageId,
      unreadCount: unreadCount ?? this.unreadCount,
    );
  }
}

/// Detailed emoji reaction entry tracking reactors (partner IDs & display names).
class MessageReactionDetail {
  final String emoji;
  final int count;
  final List<int> partnerIds;
  final List<String> partnerNames;

  const MessageReactionDetail({
    required this.emoji,
    required this.count,
    this.partnerIds = const [],
    this.partnerNames = const [],
  });

  bool hasReacted(int? myPartnerId) {
    if (myPartnerId == null || myPartnerId <= 0) return false;
    return partnerIds.contains(myPartnerId);
  }

  MessageReactionDetail copyWith({
    String? emoji,
    int? count,
    List<int>? partnerIds,
    List<String>? partnerNames,
  }) {
    return MessageReactionDetail(
      emoji: emoji ?? this.emoji,
      count: count ?? this.count,
      partnerIds: partnerIds ?? this.partnerIds,
      partnerNames: partnerNames ?? this.partnerNames,
    );
  }

  factory MessageReactionDetail.fromJson(Map<String, dynamic> json) {
    final ids = (json['partner_ids'] as List? ?? const [])
        .map((e) => e is int ? e : int.tryParse(e.toString()) ?? 0)
        .where((e) => e > 0)
        .toList();
    final names = (json['partner_names'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();
    final count = (json['count'] is int)
        ? json['count'] as int
        : (ids.isNotEmpty ? ids.length : 1);
    return MessageReactionDetail(
      emoji: json['emoji']?.toString() ?? json['content']?.toString() ?? '',
      count: count,
      partnerIds: ids,
      partnerNames: names,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'emoji': emoji,
      'count': count,
      'partner_ids': partnerIds,
      'partner_names': partnerNames,
    };
  }
}

class ChatMessageModel {
  final int id;
  final String body;
  final String date;
  final int? channelId;
  final MessageAuthor author;
  final bool? isMe;
  final List<MessageAttachment> attachments;
  final String? replyToText;
  final String? replyToAuthor;
  final int? replyToId;
  final Map<String, int> reactions;
  final Map<String, MessageReactionDetail> reactionDetails;
  final bool isForwarded;
  final bool isDeleted;
  final bool isPinned;
  final bool isStarred;
  final bool isEdited;
  final String deliveryStatus; // 'sending', 'sent', 'delivered', 'read', 'failed'
  final double? uploadProgress; // 0.0 .. 1.0 while uploading attachments

  ChatMessageModel({
    required this.id,
    required this.body,
    required this.date,
    this.channelId,
    required this.author,
    this.isMe,
    this.attachments = const [],
    this.replyToText,
    this.replyToAuthor,
    this.replyToId,
    this.reactions = const {},
    this.reactionDetails = const {},
    this.isForwarded = false,
    this.isDeleted = false,
    this.isPinned = false,
    this.isStarred = false,
    this.isEdited = false,
    this.deliveryStatus = 'sent',
    this.uploadProgress,
  });

  /// Clean plain text with HTML stripped, `<br>` converted to newlines, and entities decoded.
  String get cleanBody => HtmlUtils.stripHtml(body);

  DateTime? get parsedDate => DateTimeUtils.parseOdooDate(date);

  bool get isOptimistic => id < 0;
  bool get isFailed => deliveryStatus == 'failed';

  /// Effective reactions summary map (derived from [reactionDetails] or legacy [reactions]).
  Map<String, int> get effectiveReactions {
    if (reactionDetails.isNotEmpty) {
      return {
        for (final entry in reactionDetails.entries)
          if (entry.value.count > 0) entry.key: entry.value.count,
      };
    }
    return reactions;
  }

  factory ChatMessageModel.fromJson(Map<String, dynamic> json) {
    // Parse attachments (custom `/api/*` or Odoo 18 `attachment_ids`)
    final List<MessageAttachment> parsedAttachments = [];
    final rawAttachments = json['attachments'] ?? json['attachment_ids'];
    if (rawAttachments is List) {
      for (final a in rawAttachments) {
        if (a is Map) {
          parsedAttachments.add(
            MessageAttachment.fromJson(a.cast<String, dynamic>()),
          );
        }
      }
    }

    // Parse reaction details and reaction counts
    final Map<String, int> parsedReactions = {};
    final Map<String, MessageReactionDetail> parsedDetails = {};

    if (json['reaction_details'] is Map) {
      (json['reaction_details'] as Map).forEach((k, v) {
        if (v is Map) {
          final detail = MessageReactionDetail.fromJson(
            v.cast<String, dynamic>(),
          );
          if (detail.emoji.isNotEmpty && detail.count > 0) {
            parsedDetails[detail.emoji] = detail;
            parsedReactions[detail.emoji] = detail.count;
          }
        }
      });
    }

    if (json['reactions'] is Map) {
      (json['reactions'] as Map).forEach((k, v) {
        final emoji = k.toString();
        if (v is int && v > 0) {
          parsedReactions[emoji] = v;
          parsedDetails.putIfAbsent(
            emoji,
            () => MessageReactionDetail(emoji: emoji, count: v),
          );
        }
      });
    } else if (json['reactions'] is List) {
      // Standard Odoo 18 Store format: [{content, count, personas: [...]}]
      for (final r in json['reactions'] as List) {
        if (r is Map) {
          final emoji = r['content']?.toString() ?? '';
          if (emoji.isEmpty) continue;
          final personas = r['personas'] as List? ?? const [];
          final pIds = <int>[];
          final pNames = <String>[];
          for (final p in personas) {
            if (p is Map) {
              final pid = p['id'] is int
                  ? p['id'] as int
                  : int.tryParse(p['id']?.toString() ?? '0') ?? 0;
              if (pid > 0) pIds.add(pid);
              final name = p['name']?.toString();
              if (name != null && name.isNotEmpty) pNames.add(name);
            } else if (p is int) {
              pIds.add(p);
            }
          }
          final count = (r['count'] is int)
              ? r['count'] as int
              : (pIds.isNotEmpty ? pIds.length : 1);
          if (count > 0) {
            parsedReactions[emoji] = count;
            parsedDetails[emoji] = MessageReactionDetail(
              emoji: emoji,
              count: count,
              partnerIds: pIds,
              partnerNames: pNames,
            );
          }
        }
      }
    }

    // Parse author (supports custom `author`, Odoo `author_id` tuple/map, or `sender_*`)
    MessageAuthor author;
    final rawAuthor = json['author'] ?? json['author_id'];
    if (rawAuthor is Map) {
      author = MessageAuthor.fromJson(rawAuthor.cast<String, dynamic>());
    } else if (rawAuthor is List && rawAuthor.length >= 2) {
      author = MessageAuthor(
        id: (rawAuthor[0] is int)
            ? rawAuthor[0] as int
            : int.tryParse(rawAuthor[0].toString()) ?? 0,
        name: rawAuthor[1]?.toString() ?? 'User',
      );
    } else {
      author = MessageAuthor(
        id: (json['sender_id'] is int)
            ? json['sender_id'] as int
            : int.tryParse(json['sender_id']?.toString() ?? '0') ?? 0,
        name: json['sender_name']?.toString() ?? 'User',
      );
    }

    // Parse reply parent info (supports custom `reply_to*`, `parent_message`,
    // and Odoo 18 `parentMessage` / `parent_id` as Map, int, or [id, label] tuple).
    int? replyToId = _parseNullableInt(json['reply_to_id']);
    String? replyToText = _cleanOptionalText(json['reply_to_text']);
    String? replyToAuthor = _cleanOptionalText(json['reply_to_author']);

    final rawParent =
        json['parentMessage'] ??
        json['parent_message'] ??
        json['reply_to'] ??
        json['parent_id'];
    if (rawParent is Map) {
      final parentMap = rawParent.cast<String, dynamic>();
      replyToId ??= _parseNullableInt(parentMap['id'] ?? parentMap['message_id']);
      if (replyToText == null) {
        final rawParentBody = parentMap['body']?.toString() ?? '';
        final stripped = HtmlUtils.stripHtml(rawParentBody).trim();
        if (stripped.isNotEmpty) {
          replyToText = stripped;
        } else {
          replyToText = _describeParentAttachments(
            parentMap['attachments'] ?? parentMap['attachment_ids'],
          );
        }
      }
      if (replyToAuthor == null) {
        final pAuthor = parentMap['author'] ?? parentMap['author_id'];
        if (pAuthor is Map) {
          replyToAuthor = _cleanOptionalText(pAuthor['name']);
        } else if (pAuthor is List && pAuthor.length >= 2) {
          replyToAuthor = _cleanOptionalText(pAuthor[1]);
        }
        replyToAuthor ??= _cleanOptionalText(
          parentMap['author_name'] ?? parentMap['sender_name'],
        );
      }
    } else if (rawParent is int && rawParent > 0) {
      replyToId ??= rawParent;
    } else if (rawParent is List && rawParent.isNotEmpty) {
      replyToId ??= _parseNullableInt(rawParent.first);
    }

    final rawBody = json['body']?.toString() ?? '';
    final pinnedAt = json['pinned_at'];
    final isPinned =
        json['is_pinned'] == true ||
        (pinnedAt is String && pinnedAt.isNotEmpty && pinnedAt != 'false');

    final isDeleted =
        json['is_deleted'] == true ||
        (rawBody.trim().isEmpty &&
            parsedAttachments.isEmpty &&
            json['message_type'] == 'comment');

    return ChatMessageModel(
      id: (json['id'] is int)
          ? json['id'] as int
          : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      body: rawBody,
      date: json['date']?.toString() ?? DateTime.now().toUtc().toIso8601String(),
      channelId: _parseNullableInt(json['channel_id'] ?? json['res_id']),
      author: author,
      isMe: json['is_me'] as bool?,
      attachments: parsedAttachments,
      replyToText: replyToText,
      replyToAuthor: replyToAuthor,
      replyToId: replyToId,
      reactions: parsedReactions,
      reactionDetails: parsedDetails,
      isForwarded: json['is_forwarded'] == true,
      isDeleted: isDeleted,
      isPinned: isPinned,
      isStarred: json['is_starred'] == true || json['starred'] == true,
      isEdited: json['is_edited'] == true,
      deliveryStatus: json['delivery_status']?.toString() ?? 'sent',
    );
  }

  static int? _parseNullableInt(dynamic raw) {
    if (raw == null || raw == false) return null;
    if (raw is int) return raw;
    return int.tryParse(raw.toString());
  }

  static String? _cleanOptionalText(dynamic raw) {
    if (raw == null || raw == false) return null;
    final s = raw.toString().trim();
    if (s.isEmpty || s.toLowerCase() == 'false' || s.toLowerCase() == 'null') {
      return null;
    }
    return s;
  }

  static String? _describeParentAttachments(dynamic rawAttachments) {
    if (rawAttachments is! List || rawAttachments.isEmpty) return null;
    final first = rawAttachments.first;
    if (first is Map) {
      final att = MessageAttachment.fromJson(first.cast<String, dynamic>());
      return describeAttachmentPreview(att);
    }
    return '📎 Attachment';
  }

  /// Friendly fallback quote text when replying to a media-only message.
  static String describeAttachmentPreview(MessageAttachment att) {
    if (att.isImage) return '📷 Photo';
    if (att.isVideo) return '🎥 Video';
    if (att.isAudio) return '🎤 Voice message';
    if (att.filename.isNotEmpty) return '📎 ${att.filename}';
    return '📎 Attachment';
  }

  /// Resolve `replyToText` and `replyToAuthor` for any message that carries a
  /// `replyToId` (`parentMessage` / `parent_id`) by looking up its parent inside
  /// [messages]. Ensures WhatsApp-style reply quotes render even when Odoo sends
  /// only `parentMessage: <int>`.
  static List<ChatMessageModel> hydrateReplyQuotes(
    List<ChatMessageModel> messages,
  ) {
    if (messages.isEmpty) return messages;
    final byId = <int, ChatMessageModel>{
      for (final m in messages)
        if (m.id > 0) m.id: m,
    };

    var changed = false;
    final out = messages.map((m) {
      final parentId = m.replyToId;
      if (parentId == null || parentId <= 0) return m;
      final needsText = m.replyToText == null || m.replyToText!.trim().isEmpty;
      final needsAuthor =
          m.replyToAuthor == null || m.replyToAuthor!.trim().isEmpty;
      if (!needsText && !needsAuthor) return m;

      final parent = byId[parentId];
      if (parent == null) return m;

      final resolvedText = needsText
          ? (parent.isDeleted
                ? 'This message was deleted'
                : (parent.cleanBody.isNotEmpty
                      ? parent.cleanBody
                      : (parent.attachments.isNotEmpty
                            ? describeAttachmentPreview(parent.attachments.first)
                            : 'Message')))
          : m.replyToText;
      final resolvedAuthor = needsAuthor ? parent.author.name : m.replyToAuthor;

      changed = true;
      return m.copyWith(
        replyToText: resolvedText,
        replyToAuthor: resolvedAuthor,
      );
    }).toList();

    return changed ? out : messages;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'body': body,
      'date': date,
      if (channelId != null) 'channel_id': channelId,
      'author': author.toJson(),
      if (isMe != null) 'is_me': isMe,
      'attachments': attachments.map((a) => a.toJson()).toList(),
      if (replyToText != null) 'reply_to_text': replyToText,
      if (replyToAuthor != null) 'reply_to_author': replyToAuthor,
      if (replyToId != null) 'reply_to_id': replyToId,
      'reactions': effectiveReactions,
      if (reactionDetails.isNotEmpty)
        'reaction_details': reactionDetails.map(
          (k, v) => MapEntry(k, v.toJson()),
        ),
      'is_forwarded': isForwarded,
      'is_deleted': isDeleted,
      'is_pinned': isPinned,
      'is_starred': isStarred,
      'is_edited': isEdited,
      'delivery_status': deliveryStatus,
    };
  }

  ChatMessageModel copyWith({
    int? id,
    String? body,
    String? date,
    int? channelId,
    MessageAuthor? author,
    bool? isMe,
    List<MessageAttachment>? attachments,
    String? replyToText,
    String? replyToAuthor,
    int? replyToId,
    Map<String, int>? reactions,
    Map<String, MessageReactionDetail>? reactionDetails,
    bool? isForwarded,
    bool? isDeleted,
    bool? isPinned,
    bool? isStarred,
    bool? isEdited,
    String? deliveryStatus,
    double? uploadProgress,
    bool clearUploadProgress = false,
  }) {
    final nextDetails = reactionDetails ?? this.reactionDetails;
    final nextReactions =
        reactions ??
        (reactionDetails != null
            ? {
                for (final e in reactionDetails.entries)
                  if (e.value.count > 0) e.key: e.value.count,
              }
            : this.reactions);

    return ChatMessageModel(
      id: id ?? this.id,
      body: body ?? this.body,
      date: date ?? this.date,
      channelId: channelId ?? this.channelId,
      author: author ?? this.author,
      isMe: isMe ?? this.isMe,
      attachments: attachments ?? this.attachments,
      replyToText: replyToText ?? this.replyToText,
      replyToAuthor: replyToAuthor ?? this.replyToAuthor,
      replyToId: replyToId ?? this.replyToId,
      reactions: nextReactions,
      reactionDetails: nextDetails,
      isForwarded: isForwarded ?? this.isForwarded,
      isDeleted: isDeleted ?? this.isDeleted,
      isPinned: isPinned ?? this.isPinned,
      isStarred: isStarred ?? this.isStarred,
      isEdited: isEdited ?? this.isEdited,
      deliveryStatus: deliveryStatus ?? this.deliveryStatus,
      uploadProgress: clearUploadProgress
          ? null
          : (uploadProgress ?? this.uploadProgress),
    );
  }
}

class MessageAuthor {
  final int id;
  final String name;
  final String? avatar;

  MessageAuthor({required this.id, required this.name, this.avatar});

  factory MessageAuthor.fromJson(Map<String, dynamic> json) {
    final rawAvatar = json['avatar'];
    return MessageAuthor(
      id: (json['id'] is int)
          ? json['id'] as int
          : (int.tryParse(json['id']?.toString() ?? '') ?? 0),
      name: json['name']?.toString() ?? 'User',
      avatar: (rawAvatar is String && rawAvatar != 'false' && rawAvatar.isNotEmpty)
          ? rawAvatar
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {'id': id, 'name': name, if (avatar != null) 'avatar': avatar};
  }
}

class MessageAttachment {
  final int? id;
  final String filename;
  final String mimetype;
  final String? data; // Base64 encoded file data
  final String? url;
  final String? downloadUrl;
  final String? accessToken;
  final int? messageId;
  final int? durationSeconds;
  final String? localPath;
  final int? fileSize;

  MessageAttachment({
    this.id,
    required this.filename,
    required this.mimetype,
    this.data,
    this.url,
    this.downloadUrl,
    this.accessToken,
    this.messageId,
    this.durationSeconds,
    this.localPath,
    this.fileSize,
  });

  String get extension {
    final idx = filename.lastIndexOf('.');
    if (idx == -1 || idx == filename.length - 1) return '';
    return filename.substring(idx + 1).toLowerCase();
  }

  /// Resolve Odoo content URL using centralized [AttachmentUrlBuilder]:
  /// `{BASE_URL}/web/content/{att.id}?access_token={token}`.
  String? resolveUrl({String? fallbackAccessToken, bool download = false}) {
    return AttachmentUrlBuilder.resolveAttachmentUrl(
      this,
      fallbackAccessToken: fallbackAccessToken,
      download: download,
    );
  }

  String? get resolvedDownloadUrl => resolveUrl(download: true);

  String? get resolvedImageUrl => resolveUrl(download: false);

  String get formattedDuration {
    final secs = durationSeconds;
    if (secs == null || secs <= 0) return '';
    final mins = (secs ~/ 60).toString().padLeft(2, '0');
    final rem = (secs % 60).toString().padLeft(2, '0');
    return '$mins:$rem';
  }

  bool get isImage =>
      mimetype.startsWith('image/') ||
      const {'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic'}.contains(
        extension,
      );

  bool get isVideo =>
      mimetype.startsWith('video/') ||
      const {'mp4', 'mov', 'mkv', 'webm', 'avi', '3gp', 'm4v'}.contains(
        extension,
      );

  bool get isAudio =>
      mimetype.startsWith('audio/') ||
      const {'m4a', 'mp3', 'wav', 'aac', 'ogg', 'opus', 'webm'}.contains(
        extension,
      ) && !isVideo;

  bool get isPdf => mimetype.contains('pdf') || extension == 'pdf';

  bool get isDocument => !isImage && !isVideo && !isAudio;

  String get formattedSize {
    if (fileSize == null || fileSize! <= 0) {
      if (data != null && data!.isNotEmpty) {
        final approxBytes = (data!.length * 3) ~/ 4;
        return formatBytes(approxBytes);
      }
      return '';
    }
    return formatBytes(fileSize!);
  }

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  MessageAttachment copyWith({
    int? id,
    String? filename,
    String? mimetype,
    String? data,
    String? url,
    String? downloadUrl,
    String? accessToken,
    int? messageId,
    int? durationSeconds,
    String? localPath,
    int? fileSize,
  }) {
    return MessageAttachment(
      id: id ?? this.id,
      filename: filename ?? this.filename,
      mimetype: mimetype ?? this.mimetype,
      data: data ?? this.data,
      url: url ?? this.url,
      downloadUrl: downloadUrl ?? this.downloadUrl,
      accessToken: accessToken ?? this.accessToken,
      messageId: messageId ?? this.messageId,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      localPath: localPath ?? this.localPath,
      fileSize: fileSize ?? this.fileSize,
    );
  }

  static String? _cleanToken(dynamic raw) {
    if (raw == null || raw == false) return null;
    final s = raw.toString().trim();
    if (s.isEmpty || s.toLowerCase() == 'false' || s.toLowerCase() == 'null') {
      return null;
    }
    return s;
  }

  factory MessageAttachment.fromJson(Map<String, dynamic> json) {
    final rawUrl = json['url'] is String ? json['url'] as String : null;
    final rawDownloadUrl = json['download_url'] is String
        ? json['download_url'] as String
        : null;
    final parsedToken =
        _cleanToken(json['access_token']) ??
        _cleanToken(json['accessToken']) ??
        _cleanToken(json['token']) ??
        AttachmentUrlBuilder.extractAccessTokenFromUrl(rawDownloadUrl) ??
        AttachmentUrlBuilder.extractAccessTokenFromUrl(rawUrl);

    return MessageAttachment(
      id: (json['id'] is int)
          ? json['id'] as int
          : int.tryParse(json['id']?.toString() ?? ''),
      filename:
          json['filename']?.toString() ??
          json['name']?.toString() ??
          'file',
      mimetype:
          json['mimetype']?.toString() ??
          json['content_type']?.toString() ??
          'application/octet-stream',
      data: json['data'] is String ? json['data'] as String : null,
      url: rawUrl,
      downloadUrl: rawDownloadUrl,
      accessToken: parsedToken,
      messageId: (json['message_id'] is int)
          ? json['message_id'] as int
          : ((json['res_id'] is int)
                ? json['res_id'] as int
                : int.tryParse(
                    (json['message_id'] ?? json['res_id'])?.toString() ?? '',
                  )),
      durationSeconds: (json['duration_seconds'] is int)
          ? json['duration_seconds'] as int
          : ((json['duration'] is num)
                ? (json['duration'] as num).round()
                : int.tryParse(
                    (json['duration_seconds'] ?? json['duration'])
                            ?.toString() ??
                        '',
                  )),
      localPath: json['local_path'] is String ? json['local_path'] as String : null,
      fileSize: (json['file_size'] is int)
          ? json['file_size'] as int
          : (json['size'] is int
                ? json['size'] as int
                : int.tryParse(
                    (json['file_size'] ?? json['size'])?.toString() ?? '',
                  )),
    );
  }

  Map<String, dynamic> toJson() {
    // Strip any embedded access_token query param before persisting to local cache
    final sanitizedUrl = url?.split('?').first;
    final sanitizedDownloadUrl = downloadUrl?.split('?').first;
    return {
      if (id != null) 'id': id,
      'filename': filename,
      'mimetype': mimetype,
      if (data != null) 'data': data,
      if (sanitizedUrl != null && sanitizedUrl.isNotEmpty) 'url': sanitizedUrl,
      if (sanitizedDownloadUrl != null && sanitizedDownloadUrl.isNotEmpty)
        'download_url': sanitizedDownloadUrl,
      // access_token intentionally omitted from persistent local caches for security
      if (messageId != null) 'message_id': messageId,
      if (durationSeconds != null) 'duration_seconds': durationSeconds,
      if (localPath != null) 'local_path': localPath,
      if (fileSize != null) 'file_size': fileSize,
    };
  }
}

class ChannelResponse {
  final bool success;
  final ChannelModel channel;

  ChannelResponse({required this.success, required this.channel});

  factory ChannelResponse.fromJson(Map<String, dynamic> json) {
    return ChannelResponse(
      success: json['success'] as bool? ?? true,
      channel: ChannelModel.fromJson(
        (json['channel'] as Map).cast<String, dynamic>(),
      ),
    );
  }
}

class SendMessageResponse {
  final bool success;
  final int messageId;
  final int attachmentCount;
  final ChatMessageModel? message;

  SendMessageResponse({
    required this.success,
    required this.messageId,
    required this.attachmentCount,
    this.message,
  });

  factory SendMessageResponse.fromJson(Map<String, dynamic> json) {
    final msgMap = json['message'];
    return SendMessageResponse(
      success: json['success'] as bool? ?? true,
      messageId: (json['message_id'] is int)
          ? json['message_id'] as int
          : (msgMap is Map && msgMap['id'] is int
                ? msgMap['id'] as int
                : int.tryParse(json['message_id']?.toString() ?? '0') ?? 0),
      attachmentCount: (json['attachment_count'] is int)
          ? json['attachment_count'] as int
          : int.tryParse(json['attachment_count']?.toString() ?? '0') ?? 0,
      message: msgMap is Map
          ? ChatMessageModel.fromJson(msgMap.cast<String, dynamic>())
          : null,
    );
  }
}
