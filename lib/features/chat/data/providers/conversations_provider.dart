import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/network/odoo_bus_service.dart';
import '../../../../core/services/notification_service.dart';
import '../../../../core/storage/storage_service.dart';
import '../../../auth/data/providers/auth_api_provider.dart';
import '../../../auth/data/services/auth_api_service.dart';
import '../../../groups/data/providers/group_api_provider.dart';
import '../../domain/models/channel_model.dart';
import '../repositories/reaction_repository.dart';
import '../services/chat_api_service.dart';
import '../services/odoo_discuss_service.dart';

/// Cached metadata for a single conversation tile (direct or group).
class ConversationSummary {
  final String lastMessage;
  final DateTime lastActivity;
  final String? lastSenderName;
  final int? channelId;

  const ConversationSummary({
    required this.lastMessage,
    required this.lastActivity,
    this.lastSenderName,
    this.channelId,
  });

  factory ConversationSummary.fromJson(Map<String, dynamic> json) {
    return ConversationSummary(
      lastMessage: json['last_message']?.toString() ?? '',
      lastActivity:
          DateTime.tryParse(json['last_activity']?.toString() ?? '') ??
          DateTime.now(),
      lastSenderName: json['last_sender']?.toString(),
      channelId: json['channel_id'] is int ? json['channel_id'] as int : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'last_message': lastMessage,
    'last_activity': lastActivity.toUtc().toIso8601String(),
    if (lastSenderName != null) 'last_sender': lastSenderName,
    if (channelId != null) 'channel_id': channelId,
  };
}

class ConversationsMetaState {
  final Set<String> pinnedKeys;
  final Set<String> mutedKeys;
  final Set<String> archivedKeys;
  final Map<String, int> unreadCounts; // key -> count
  final Map<String, ConversationSummary> summaries; // key -> summary
  final Map<int, String> typingByChannel; // channelId -> typer display name
  final Map<int, String> typingByPartner; // partnerId -> typer display name
  final int? activeChannelId;

  const ConversationsMetaState({
    this.pinnedKeys = const {},
    this.mutedKeys = const {},
    this.archivedKeys = const {},
    this.unreadCounts = const {},
    this.summaries = const {},
    this.typingByChannel = const {},
    this.typingByPartner = const {},
    this.activeChannelId,
  });

  static String directKey(int partnerId) => 'dm_$partnerId';
  static String groupKey(int channelId) => 'grp_$channelId';

  int totalUnread() =>
      unreadCounts.values.fold<int>(0, (sum, count) => sum + count);

  ConversationsMetaState copyWith({
    Set<String>? pinnedKeys,
    Set<String>? mutedKeys,
    Set<String>? archivedKeys,
    Map<String, int>? unreadCounts,
    Map<String, ConversationSummary>? summaries,
    Map<int, String>? typingByChannel,
    Map<int, String>? typingByPartner,
    int? activeChannelId,
    bool clearActiveChannel = false,
  }) {
    return ConversationsMetaState(
      pinnedKeys: pinnedKeys ?? this.pinnedKeys,
      mutedKeys: mutedKeys ?? this.mutedKeys,
      archivedKeys: archivedKeys ?? this.archivedKeys,
      unreadCounts: unreadCounts ?? this.unreadCounts,
      summaries: summaries ?? this.summaries,
      typingByChannel: typingByChannel ?? this.typingByChannel,
      typingByPartner: typingByPartner ?? this.typingByPartner,
      activeChannelId: clearActiveChannel
          ? null
          : (activeChannelId ?? this.activeChannelId),
    );
  }
}

/// Global coordinator that keeps Chat List, Direct Chats, Group Chats, Presence,
/// Typing indicators, Unread counts, Pin/Mute/Archive, and Offline Queue in sync.
class ConversationsMetaNotifier extends StateNotifier<ConversationsMetaState> {
  final Ref _ref;
  final OdooDiscussService _discussService;
  final StorageService _storage;

  StreamSubscription<OdooBusMessageEvent>? _msgSub;
  StreamSubscription<OdooTypingEvent>? _typingSub;
  StreamSubscription<OdooReactionEvent>? _reactionSub;
  StreamSubscription<OdooPresenceEvent>? _presenceSub;
  StreamSubscription<void>? _reconnectSub;
  final Map<int, Timer> _typingTimers = {};

  ConversationsMetaNotifier(
    this._ref, {
    OdooDiscussService? discussService,
    StorageService? storage,
  }) : _discussService = discussService ?? OdooDiscussService(),
       _storage = storage ?? StorageService.instance,
       super(const ConversationsMetaState()) {
    _init();
  }

  Future<void> _init() async {
    final pinned = await _storage.getPinnedConversationKeys();
    final muted = await _storage.getMutedConversationKeys();
    final archived = await _storage.getArchivedConversationKeys();
    final unread = await _storage.getUnreadCounts();
    final rawSummaries = await _storage.getChannelSummaries();

    final summaries = <String, ConversationSummary>{};
    rawSummaries.forEach((k, v) {
      if (k != 'dm_0') {
        summaries[k] = ConversationSummary.fromJson(v);
      }
    });

    final myPartnerId = await _storage.getPartnerId();
    final sanitizedUnread = Map<String, int>.from(unread)
      ..remove('dm_0');
    if (myPartnerId != null && myPartnerId > 0) {
      final myKey = ConversationsMetaState.directKey(myPartnerId);
      sanitizedUnread.remove(myKey);
      summaries.remove(myKey);
    }

    if (mounted) {
      state = state.copyWith(
        pinnedKeys: pinned,
        mutedKeys: muted,
        archivedKeys: archived,
        unreadCounts: sanitizedUnread,
        summaries: summaries,
      );
    }

    if (sanitizedUnread.length != unread.length) {
      unawaited(_storage.saveUnreadCounts(sanitizedUnread));
    }
    if (summaries.length != rawSummaries.length) {
      unawaited(_persistSummaries(summaries));
    }

    _subscribeBus();
    unawaited(_hydrateMissingIdentity());
    unawaited(flushPendingOfflineReplies());
  }

  Future<void> _hydrateMissingIdentity() async {
    final existing = await _storage.getPartnerId();
    if (existing != null && existing > 0) return;

    // Try standard Odoo session info endpoint first
    final discovered = await AuthApiService().hydratePartnerIdIfMissing();
    if (discovered != null && discovered > 0 && mounted) {
      final myKey = ConversationsMetaState.directKey(discovered);
      if (state.unreadCounts.containsKey(myKey) ||
          state.summaries.containsKey(myKey)) {
        final nextUnread = Map<String, int>.from(state.unreadCounts)
          ..remove(myKey);
        final nextSummaries =
            Map<String, ConversationSummary>.from(state.summaries)
              ..remove(myKey);
        state = state.copyWith(
          unreadCounts: nextUnread,
          summaries: nextSummaries,
        );
        unawaited(_storage.saveUnreadCounts(nextUnread));
        unawaited(_persistSummaries(nextSummaries));
      }
    }
  }

  void _subscribeBus() {
    final bus = OdooBusService.instance;

    _msgSub?.cancel();
    _msgSub = bus.incomingMessages.listen(_handleIncomingBusMessage);

    _typingSub?.cancel();
    _typingSub = bus.typingEvents.listen(_handleTypingEvent);

    _reactionSub?.cancel();
    _reactionSub = bus.reactionEvents.listen(_handleBackgroundReactionEvent);

    _presenceSub?.cancel();
    _presenceSub = bus.presenceEvents.listen((event) {
      if (!mounted) return;
      _ref
          .read(usersApiProvider.notifier)
          .updateUserPresence(event.partnerId, event.imStatus);
    });

    _reconnectSub?.cancel();
    _reconnectSub = bus.onReconnected.listen((_) {
      unawaited(flushPendingOfflineReplies());
      _ref.read(usersApiProvider.notifier).fetchUsers();
      _ref.read(groupApiProvider.notifier).fetchAllGroups();
    });
  }

  Future<void> _handleIncomingBusMessage(OdooBusMessageEvent event) async {
    if (!mounted) return;

    var myPartnerId = await _storage.getPartnerId();
    var isFromMe =
        event.message.isMe == true ||
        (myPartnerId != null &&
            myPartnerId > 0 &&
            event.message.author.id == myPartnerId);

    final previewText = event.message.cleanBody.isNotEmpty
        ? event.message.cleanBody
        : (event.message.attachments.isNotEmpty
              ? _attachmentPreviewLabel(event.message.attachments.first.filename)
              : 'New message');

    final timestamp = event.message.parsedDate ?? DateTime.now();

    // Determine whether this channel matches a Group or Direct contact
    final groups = _ref.read(groupApiProvider).groups;
    final matchingGroupIdx = groups.indexWhere(
      (g) => g.channelId == event.channelId,
    );

    String convKey;
    if (matchingGroupIdx != -1) {
      convKey = ConversationsMetaState.groupKey(event.channelId);
      _ref
          .read(groupApiProvider.notifier)
          .updateGroupLastMessage(
            channelId: event.channelId,
            messageId: event.message.id,
            body: event.message.body,
            date: timestamp,
            authorId: event.message.author.id,
            authorName: event.message.author.name,
            incrementUnread:
                !isFromMe && state.activeChannelId != event.channelId,
          );
    } else {
      final users = _ref.read(usersApiProvider).users;
      // Match by channelId FIRST so both sent & received messages map to the
      // other participant's conversation key instead of our own partnerId.
      var matchingUserIdx = users.indexWhere(
        (u) => u.channelId != null && u.channelId == event.channelId,
      );
      if (matchingUserIdx == -1 && !isFromMe && event.message.author.id > 0) {
        matchingUserIdx = users.indexWhere(
          (u) => u.partnerId == event.message.author.id,
        );
      }

      if (matchingUserIdx != -1 &&
          event.message.author.id > 0 &&
          event.message.author.id != users[matchingUserIdx].partnerId) {
        isFromMe = true;
        if (myPartnerId == null || myPartnerId <= 0) {
          myPartnerId = event.message.author.id;
          unawaited(_storage.savePartnerId(myPartnerId));
        }
      }

      final targetPartnerId = matchingUserIdx != -1
          ? users[matchingUserIdx].partnerId
          : (isFromMe ? 0 : event.message.author.id);
      if (targetPartnerId <= 0 ||
          (myPartnerId != null && targetPartnerId == myPartnerId)) {
        return; // Never create bogus `dm_0` or self-conversation summaries
      }

      convKey = ConversationsMetaState.directKey(targetPartnerId);

      final currentUnread = state.unreadCounts[convKey] ?? 0;
      final nextUnread = (!isFromMe && state.activeChannelId != event.channelId)
          ? currentUnread + 1
          : currentUnread;

      _ref
          .read(usersApiProvider.notifier)
          .updateUserLastActivity(
            partnerId: targetPartnerId,
            channelId: event.channelId,
            lastMessagePreview: previewText,
            lastMessageDate: timestamp,
            unreadCount: nextUnread,
          );
    }

    // Update summary & unread count
    final updatedSummaries = Map<String, ConversationSummary>.from(
      state.summaries,
    );
    updatedSummaries[convKey] = ConversationSummary(
      lastMessage: previewText,
      lastActivity: timestamp,
      lastSenderName: event.message.author.name,
      channelId: event.channelId,
    );

    final updatedUnread = Map<String, int>.from(state.unreadCounts);
    if (!isFromMe && state.activeChannelId != event.channelId) {
      updatedUnread[convKey] = (updatedUnread[convKey] ?? 0) + 1;
    }

    // Clear typing indicator once message arrives
    final updatedTyping = Map<int, String>.from(state.typingByChannel);
    updatedTyping.remove(event.channelId);
    final updatedPartnerTyping = Map<int, String>.from(state.typingByPartner);
    updatedPartnerTyping.remove(event.message.author.id);

    // Unarchive conversation automatically if a new incoming message arrives
    final updatedArchived = Set<String>.from(state.archivedKeys);
    if (!isFromMe) {
      updatedArchived.remove(convKey);
    }

    state = state.copyWith(
      summaries: updatedSummaries,
      unreadCounts: updatedUnread,
      typingByChannel: updatedTyping,
      typingByPartner: updatedPartnerTyping,
      archivedKeys: updatedArchived,
    );

    unawaited(_persistSummaries(updatedSummaries));
    unawaited(_storage.saveUnreadCounts(updatedUnread));
    if (!isFromMe) {
      unawaited(_storage.saveArchivedConversationKeys(updatedArchived));
    }
  }

  Future<void> _handleTypingEvent(OdooTypingEvent event) async {
    if (!mounted) return;
    final myPartnerId = await _storage.getPartnerId();
    if (myPartnerId != null && event.partnerId == myPartnerId) return;

    final updated = Map<int, String>.from(state.typingByChannel);
    final updatedPartners = Map<int, String>.from(state.typingByPartner);
    _typingTimers[event.channelId]?.cancel();

    if (event.isTyping) {
      updated[event.channelId] = event.partnerName;
      if (event.partnerId > 0) {
        updatedPartners[event.partnerId] = event.partnerName;
      }
      _typingTimers[event.channelId] = Timer(const Duration(seconds: 8), () {
        if (!mounted) return;
        final cleared = Map<int, String>.from(state.typingByChannel);
        cleared.remove(event.channelId);
        final clearedPartners = Map<int, String>.from(state.typingByPartner);
        if (event.partnerId > 0) {
          clearedPartners.remove(event.partnerId);
        }
        state = state.copyWith(
          typingByChannel: cleared,
          typingByPartner: clearedPartners,
        );
      });
    } else {
      updated.remove(event.channelId);
      if (event.partnerId > 0) {
        updatedPartners.remove(event.partnerId);
      }
    }
    state = state.copyWith(
      typingByChannel: updated,
      typingByPartner: updatedPartners,
    );
  }

  /// Keep cached conversation messages synchronized when WebSocket reaction
  /// events arrive for chats that are NOT currently open on screen, so
  /// reopening the conversation displays the latest reactions immediately.
  Future<void> _handleBackgroundReactionEvent(OdooReactionEvent event) async {
    if (!mounted) return;
    // Active chat screen's notifier already updates state & cache directly
    if (event.channelId != null &&
        event.channelId! > 0 &&
        state.activeChannelId == event.channelId) {
      return;
    }

    // 1. Check matching group cache first
    if (event.channelId != null && event.channelId! > 0) {
      final groups = _ref.read(groupApiProvider).groups;
      final isGroup = groups.any((g) => g.channelId == event.channelId);
      if (isGroup) {
        await _patchCachedGroupReaction(event.channelId!, event);
        return;
      }

      // 2. Resolve direct contact partnerId for this channelId
      final users = _ref.read(usersApiProvider).users;
      int? targetPartnerId;
      for (final u in users) {
        if (u.channelId == event.channelId) {
          targetPartnerId = u.partnerId;
          break;
        }
      }
      if (targetPartnerId == null) {
        final contacts = await _storage.getCachedContacts();
        if (contacts != null) {
          for (final item in contacts) {
            if (item is Map) {
              final cCh = int.tryParse(item['channel_id']?.toString() ?? '');
              final cPid = int.tryParse(item['partner_id']?.toString() ?? '');
              if (cCh == event.channelId && cPid != null && cPid > 0) {
                targetPartnerId = cPid;
                break;
              }
            }
          }
        }
      }
      if (targetPartnerId != null && targetPartnerId > 0) {
        await _patchCachedDirectReaction(targetPartnerId, event);
        return;
      }
    }

    // 3. Fallback when channel_id was omitted: scan cached contacts & groups
    final contacts = await _storage.getCachedContacts();
    if (contacts != null) {
      for (final item in contacts) {
        if (item is Map) {
          final pid = int.tryParse(item['partner_id']?.toString() ?? '');
          if (pid != null && pid > 0) {
            final patched = await _patchCachedDirectReaction(pid, event);
            if (patched) return;
          }
        }
      }
    }
    final groups = _ref.read(groupApiProvider).groups;
    for (final g in groups) {
      final patched = await _patchCachedGroupReaction(g.channelId, event);
      if (patched) return;
    }
  }

  Future<bool> _patchCachedDirectReaction(
    int partnerId,
    OdooReactionEvent event,
  ) async {
    final cached = await _storage.getCachedMessages(partnerId);
    if (cached == null || cached.isEmpty) return false;
    var matched = false;
    final updated = cached.map((raw) {
      if (raw is! Map) return raw;
      final map = raw.cast<String, dynamic>();
      final id = map['id'] is int
          ? map['id'] as int
          : int.tryParse(map['id']?.toString() ?? '0') ?? 0;
      if (id != event.messageId) return raw;
      matched = true;
      final msg = ChatMessageModel.fromJson(map);
      return ReactionRepository.applyRealtimeReactionEvent(
        message: msg,
        event: event,
      ).toJson();
    }).toList();
    if (matched) {
      await _storage.cacheMessages(partnerId, updated);
    }
    return matched;
  }

  Future<bool> _patchCachedGroupReaction(
    int channelId,
    OdooReactionEvent event,
  ) async {
    final cached = await _storage.getCachedGroupMessages(channelId);
    if (cached == null || cached.isEmpty) return false;
    var matched = false;
    final updated = cached.map((raw) {
      if (raw is! Map) return raw;
      final map = raw.cast<String, dynamic>();
      final id = map['id'] is int
          ? map['id'] as int
          : int.tryParse(map['id']?.toString() ?? '0') ?? 0;
      if (id != event.messageId) return raw;
      matched = true;
      final msg = ChatMessageModel.fromJson(map);
      return ReactionRepository.applyRealtimeReactionEvent(
        message: msg,
        event: event,
      ).toJson();
    }).toList();
    if (matched) {
      await _storage.cacheGroupMessages(channelId, updated);
    }
    return matched;
  }

  String _attachmentPreviewLabel(String filename) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif')) {
      return '📷 Photo';
    }
    if (lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.mkv')) {
      return '🎥 Video';
    }
    if (lower.endsWith('.m4a') ||
        lower.endsWith('.mp3') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.ogg')) {
      return '🎤 Voice message';
    }
    return '📎 $filename';
  }

  /// Track active open conversation to suppress foreground notifications and clear unreads.
  void setActiveChannel(int? channelId, {String? convKey, int? lastMessageId}) {
    NotificationService.instance.setActiveChannelId(channelId);
    if (channelId == null) {
      state = state.copyWith(clearActiveChannel: true);
      return;
    }

    state = state.copyWith(activeChannelId: channelId);
    if (convKey != null) {
      unawaited(
        markConversationRead(
          convKey: convKey,
          channelId: channelId,
          lastMessageId: lastMessageId,
        ),
      );
    }
  }

  /// Record latest message preview when user sends or loads messages in a chat.
  void recordSummary({
    required String convKey,
    required String preview,
    required DateTime timestamp,
    String? senderName,
    int? channelId,
  }) {
    final updated = Map<String, ConversationSummary>.from(state.summaries);
    updated[convKey] = ConversationSummary(
      lastMessage: preview,
      lastActivity: timestamp,
      lastSenderName: senderName,
      channelId: channelId,
    );
    state = state.copyWith(summaries: updated);
    unawaited(_persistSummaries(updated));
  }

  Future<void> markConversationRead({
    required String convKey,
    int? channelId,
    int? lastMessageId,
  }) async {
    final updated = Map<String, int>.from(state.unreadCounts);
    updated.remove(convKey);
    state = state.copyWith(unreadCounts: updated);
    await _storage.saveUnreadCounts(updated);

    if (channelId != null && channelId > 0) {
      await NotificationService.instance.clearChannelNotifications(channelId);
      if (lastMessageId != null && lastMessageId > 0) {
        unawaited(
          _discussService.markAsRead(
            channelId: channelId,
            lastMessageId: lastMessageId,
          ),
        );
      }
    }
  }

  Future<void> togglePin(String convKey) async {
    final updated = Set<String>.from(state.pinnedKeys);
    if (!updated.add(convKey)) {
      updated.remove(convKey);
    }
    state = state.copyWith(pinnedKeys: updated);
    await _storage.savePinnedConversationKeys(updated);
  }

  Future<void> toggleMute(String convKey, {int? channelId}) async {
    final updated = Set<String>.from(state.mutedKeys);
    final isNowMuted = updated.add(convKey);
    if (!isNowMuted) {
      updated.remove(convKey);
    }
    state = state.copyWith(mutedKeys: updated);
    await _storage.saveMutedConversationKeys(updated);

    if (channelId != null && channelId > 0) {
      unawaited(
        _discussService.muteChannel(
          channelId: channelId,
          minutes: isNowMuted ? -1 : 0,
        ),
      );
    }
  }

  Future<void> toggleArchive(String convKey) async {
    final updated = Set<String>.from(state.archivedKeys);
    if (!updated.add(convKey)) {
      updated.remove(convKey);
    }
    state = state.copyWith(archivedKeys: updated);
    await _storage.saveArchivedConversationKeys(updated);
  }

  /// Flush any queued offline messages / Quick Replies once online.
  Future<void> flushPendingOfflineReplies() async {
    final pending = await _storage.getPendingReplies();
    if (pending.isEmpty) return;

    final chatApi = ChatApiService();
    final remaining = <Map<String, dynamic>>[];

    for (final item in pending) {
      final channelId = item['channel_id'] is int
          ? item['channel_id'] as int
          : int.tryParse(item['channel_id']?.toString() ?? '0') ?? 0;
      final body = item['body']?.toString() ?? '';
      final isGroup = item['is_group'] == true;
      final parentId = item['parent_id'] is int ? item['parent_id'] as int : null;

      if (channelId <= 0 || body.isEmpty) continue;

      try {
        bool ok;
        if (isGroup) {
          final res = await _ref
              .read(groupApiServiceProvider)
              .sendGroupMessage(
                channelId: channelId,
                body: body,
                parentId: parentId,
              );
          ok = res.success;
        } else {
          final res = await chatApi.sendMessage(
            channelId: channelId,
            body: body,
            parentId: parentId,
          );
          ok = res.success;
        }
        if (!ok) {
          remaining.add(item);
        }
      } catch (e) {
        if (kDebugMode) debugPrint('[OfflineQueue] Flush error: $e');
        remaining.add(item);
      }
    }

    await _storage.savePendingReplies(remaining);
  }

  Future<void> _persistSummaries(
    Map<String, ConversationSummary> summaries,
  ) async {
    await _storage.saveChannelSummaries(
      summaries.map((k, v) => MapEntry(k, v.toJson())),
    );
  }

  @override
  void dispose() {
    _msgSub?.cancel();
    _typingSub?.cancel();
    _reactionSub?.cancel();
    _presenceSub?.cancel();
    _reconnectSub?.cancel();
    for (final timer in _typingTimers.values) {
      timer.cancel();
    }
    _typingTimers.clear();
    super.dispose();
  }
}

final conversationsMetaProvider =
    StateNotifierProvider<ConversationsMetaNotifier, ConversationsMetaState>((
      ref,
    ) {
      return ConversationsMetaNotifier(ref);
    });
