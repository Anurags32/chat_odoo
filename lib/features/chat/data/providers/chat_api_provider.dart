import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/network/odoo_bus_service.dart';
import '../../../../core/services/notification_service.dart';
import '../../../../core/storage/storage_service.dart';
import '../../domain/models/channel_model.dart';
import '../repositories/reaction_repository.dart';
import '../services/chat_api_service.dart';
import '../services/odoo_discuss_service.dart';

final chatApiServiceProvider = Provider<ChatApiService>((ref) {
  return ChatApiService();
});

final odooDiscussServiceProvider = Provider<OdooDiscussService>((ref) {
  return OdooDiscussService();
});

class ChatState {
  final bool isLoading;
  final bool isLoadingMore;
  final bool hasMoreHistory;
  final bool isSending;
  final bool isPartnerTyping;
  final String? typingPartnerName;
  final ChannelModel? channel;
  final List<ChatMessageModel> messages;
  final int? firstUnreadMessageId;
  final String? error;

  ChatState({
    this.isLoading = false,
    this.isLoadingMore = false,
    this.hasMoreHistory = true,
    this.isSending = false,
    this.isPartnerTyping = false,
    this.typingPartnerName,
    this.channel,
    this.messages = const [],
    this.firstUnreadMessageId,
    this.error,
  });

  List<ChatMessageModel> get pinnedMessages =>
      messages.where((m) => m.isPinned && !m.isDeleted).toList();

  ChatState copyWith({
    bool? isLoading,
    bool? isLoadingMore,
    bool? hasMoreHistory,
    bool? isSending,
    bool? isPartnerTyping,
    String? typingPartnerName,
    ChannelModel? channel,
    List<ChatMessageModel>? messages,
    int? firstUnreadMessageId,
    bool clearFirstUnread = false,
    String? error,
  }) {
    return ChatState(
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      hasMoreHistory: hasMoreHistory ?? this.hasMoreHistory,
      isSending: isSending ?? this.isSending,
      isPartnerTyping: isPartnerTyping ?? this.isPartnerTyping,
      typingPartnerName: typingPartnerName ?? this.typingPartnerName,
      channel: channel ?? this.channel,
      messages: messages ?? this.messages,
      firstUnreadMessageId: clearFirstUnread
          ? null
          : (firstUnreadMessageId ?? this.firstUnreadMessageId),
      error: error,
    );
  }
}

class ChatNotifier extends StateNotifier<ChatState> {
  final ChatApiService _chatApiService;
  final OdooDiscussService _discussService;
  final ReactionRepository _reactionRepository;
  final StorageService _storage;

  StreamSubscription<OdooBusMessageEvent>? _msgSub;
  StreamSubscription<ChatMessageModel>? _directReplySub;
  StreamSubscription<OdooTypingEvent>? _typingSub;
  StreamSubscription<OdooReactionEvent>? _reactionSub;
  StreamSubscription<OdooReadReceiptEvent>? _receiptSub;
  StreamSubscription<OdooMessageUpdateEvent>? _updateSub;
  final Map<int, CancelToken> _activeUploadTokens = {};
  Timer? _incomingTypingTimer;
  Timer? _outgoingTypingDebounce;
  Timer? _outgoingTypingHeartbeat;
  bool _isCurrentlyTypingOut = false;
  int? _myPartnerId;
  String? _myName;

  ChatNotifier(
    this._chatApiService, {
    OdooDiscussService? discussService,
    ReactionRepository? reactionRepository,
    StorageService? storage,
  }) : _discussService = discussService ?? OdooDiscussService(),
       _reactionRepository = reactionRepository ?? ReactionRepository(),
       _storage = storage ?? StorageService.instance,
       super(ChatState()) {
    _hydrateIdentity();
    _subscribeBus();
  }

  /// Deterministically resolve whether a direct-chat message belongs to the
  /// current user. Returns `null` ONLY when neither `isMe`, `author.id`, nor
  /// `author.name` contains enough information (e.g. partial Odoo 18
  /// `mail.record/insert` frame before `discuss.channel/new_message` arrives).
  static bool? resolveDirectMessageIsMe(
    ChatMessageModel msg, {
    int? myPartnerId,
    int? otherPartnerId,
    String? myName,
  }) {
    if (msg.isMe != null) return msg.isMe!;
    if (myPartnerId != null && myPartnerId > 0 && msg.author.id > 0) {
      return msg.author.id == myPartnerId;
    }
    if (otherPartnerId != null && otherPartnerId > 0 && msg.author.id > 0) {
      return msg.author.id != otherPartnerId;
    }
    final cleanMyName = myName?.trim().toLowerCase() ?? '';
    final cleanAuthorName = msg.author.name.trim().toLowerCase();
    if (cleanMyName.isNotEmpty &&
        cleanAuthorName.isNotEmpty &&
        cleanAuthorName != 'user') {
      return cleanAuthorName == cleanMyName;
    }
    return null;
  }

  Future<void> _hydrateIdentity() async {
    _myPartnerId = await _storage.getPartnerId();
    _myName = await _storage.getUserName();
  }

  Future<void> _persistDiscoveredPartnerId(int partnerId) async {
    if (partnerId <= 0 || _myPartnerId == partnerId) return;
    _myPartnerId = partnerId;
    await _storage.savePartnerId(partnerId);
  }

  void _subscribeBus() {
    final bus = OdooBusService.instance;

    _directReplySub?.cancel();
    _directReplySub = NotificationService.onDirectReplySent.listen((msg) {
      if (!mounted) return;
      final activeChannelId = state.channel?.id;
      if (activeChannelId == null || msg.channelId != activeChannelId) return;
      if (msg.author.id > 0 && (_myPartnerId == null || _myPartnerId! <= 0)) {
        unawaited(_persistDiscoveredPartnerId(msg.author.id));
      }
      addIncomingMessage(msg.copyWith(isMe: true, deliveryStatus: 'sent'));
    });

    _msgSub?.cancel();
    _msgSub = bus.incomingMessages.listen((event) {
      if (!mounted) return;
      final activeChannelId = state.channel?.id;
      if (activeChannelId == null || event.channelId != activeChannelId) {
        return; // Prevent cross-channel message leaks!
      }
      final otherPartnerId = state.channel?.partnerId;
      final resolvedIsMe = resolveDirectMessageIsMe(
        event.message,
        myPartnerId: _myPartnerId,
        otherPartnerId: otherPartnerId,
        myName: _myName,
      );

      // Learn & persist our own partnerId when a DM bus message proves it
      if (resolvedIsMe == true &&
          event.message.author.id > 0 &&
          (_myPartnerId == null || _myPartnerId! <= 0)) {
        unawaited(_persistDiscoveredPartnerId(event.message.author.id));
      }

      if (kDebugMode) {
        debugPrint(
          '[Chat] Bus msg id=${event.message.id} ch=${event.channelId} '
          'author=${event.message.author.id}(${event.message.author.name}) '
          'myPid=$_myPartnerId otherPid=$otherPartnerId -> isMe=$resolvedIsMe',
        );
      }

      addIncomingMessage(
        resolvedIsMe != null
            ? event.message.copyWith(isMe: resolvedIsMe)
            : event.message,
      );
      if (resolvedIsMe == false && event.message.id > 0) {
        unawaited(
          _discussService.markAsRead(
            channelId: activeChannelId,
            lastMessageId: event.message.id,
          ),
        );
      }
    });

    _typingSub?.cancel();
    _typingSub = bus.typingEvents.listen((event) {
      if (!mounted) return;
      final activeChannelId = state.channel?.id;
      if (activeChannelId == null || event.channelId != activeChannelId) return;
      if (_myPartnerId != null && event.partnerId == _myPartnerId) return;

      _incomingTypingTimer?.cancel();
      setTyping(event.isTyping, partnerName: event.partnerName);
      if (event.isTyping) {
        _incomingTypingTimer = Timer(const Duration(seconds: 8), () {
          if (mounted) setTyping(false);
        });
      }
    });

    _reactionSub?.cancel();
    _reactionSub = bus.reactionEvents.listen((event) {
      if (!mounted) return;
      _applyBusReaction(event);
    });

    _receiptSub?.cancel();
    _receiptSub = bus.readReceiptEvents.listen((event) {
      if (!mounted) return;
      final activeChannelId = state.channel?.id;
      if (activeChannelId == null || event.channelId != activeChannelId) return;
      if (_myPartnerId != null && event.partnerId == _myPartnerId) return;
      applyReadReceipt(
        seenMessageId: event.seenMessageId,
        fetchedMessageId: event.fetchedMessageId,
      );
    });

    _updateSub?.cancel();
    _updateSub = bus.messageUpdateEvents.listen((event) {
      if (!mounted) return;
      _applyBusMessageUpdate(event);
    });
  }

  Future<void> createChannel(
    int partnerId, {
    int? channelId,
    int knownUnreadCount = 0,
  }) async {
    await StorageService.reloadForBackgroundIsolate();
    await _hydrateIdentity();

    // Resolve missing partnerId (e.g. when launched from a notification payload
    // that only included channel_id) from cached contacts before hitting Odoo.
    var resolvedPartnerId = partnerId;
    if ((resolvedPartnerId <= 0 ||
            (_myPartnerId != null && resolvedPartnerId == _myPartnerId)) &&
        channelId != null &&
        channelId > 0) {
      final cachedContacts = await _storage.getCachedContacts();
      if (cachedContacts != null) {
        for (final item in cachedContacts) {
          if (item is Map) {
            final cChId = int.tryParse(item['channel_id']?.toString() ?? '');
            final cPid = int.tryParse(item['partner_id']?.toString() ?? '');
            if (cChId == channelId &&
                cPid != null &&
                cPid > 0 &&
                cPid != _myPartnerId) {
              resolvedPartnerId = cPid;
              break;
            }
          }
        }
      }
    }

    // 1. Load cached messages immediately for instant offline-first rendering
    // and retain cached reply metadata in case `/api/chat/channel` omits `parent_id`.
    final cachedReplyMetaById = <int, ChatMessageModel>{};
    if (resolvedPartnerId > 0) {
      final cached = await _storage.getCachedMessages(resolvedPartnerId);
      if (cached != null && cached.isNotEmpty) {
        final cachedMsgs = ChatMessageModel.hydrateReplyQuotes(
          cached
              .whereType<Map>()
              .map((m) => ChatMessageModel.fromJson(m.cast<String, dynamic>()))
              .toList(),
        );
        for (final cm in cachedMsgs) {
          if (cm.id > 0 &&
              (cm.replyToId != null ||
                  (cm.replyToText != null && cm.replyToText!.isNotEmpty))) {
            cachedReplyMetaById[cm.id] = cm;
          }
        }
        if (mounted) {
          state = state.copyWith(messages: _sortMessages(cachedMsgs));
        }
      }
    }

    if (mounted) {
      state = state.copyWith(
        isLoading: state.messages.isEmpty,
        hasMoreHistory: true,
        error: null,
      );
    }

    final response = await _chatApiService.createChannel(
      partnerId: resolvedPartnerId,
      channelId: channelId,
    );

    if (!mounted) return;

    if (response.success && response.data != null) {
      final channel = response.data!.channel;
      final effectivePartnerId =
          channel.partnerId > 0 ? channel.partnerId : resolvedPartnerId;

      // Auto-discover & persist our own partnerId from authoritative messages
      if (_myPartnerId == null || _myPartnerId! <= 0) {
        for (final m in channel.messages) {
          if (m.author.id > 0 &&
              (m.isMe == true ||
                  (effectivePartnerId > 0 &&
                      m.author.id != effectivePartnerId))) {
            await _persistDiscoveredPartnerId(m.author.id);
            break;
          }
        }
      }

      final mergedWithCachedReplies = channel.messages.map((m) {
        final cachedMeta = cachedReplyMetaById[m.id];
        if (cachedMeta == null) return m;
        return m.copyWith(
          replyToId: m.replyToId ?? cachedMeta.replyToId,
          replyToText:
              (m.replyToText != null && m.replyToText!.isNotEmpty)
                  ? m.replyToText
                  : cachedMeta.replyToText,
          replyToAuthor:
              (m.replyToAuthor != null && m.replyToAuthor!.isNotEmpty)
                  ? m.replyToAuthor
                  : cachedMeta.replyToAuthor,
        );
      }).toList();

      final normalized = ChatMessageModel.hydrateReplyQuotes(
        _normalizeAndSortMessages(
          mergedWithCachedReplies,
          partnerId: effectivePartnerId,
          seenId: channel.otherPartnerSeenMessageId,
          fetchedId: channel.otherPartnerFetchedMessageId,
        ),
      );

      // Compute first unread message ID for unread separator banner
      int? firstUnreadId;
      final unreadToShow = channel.unreadCount > 0
          ? channel.unreadCount
          : knownUnreadCount;
      if (unreadToShow > 0 && normalized.isNotEmpty) {
        final incoming = normalized.where((m) => m.isMe == false).toList();
        if (incoming.isNotEmpty) {
          final idx = (incoming.length - unreadToShow).clamp(
            0,
            incoming.length - 1,
          );
          firstUnreadId = incoming[idx].id;
        }
      }

      final clearedBefore = await _storage.getChannelClearedBeforeId(channel.id);
      final visibleMessages = clearedBefore > 0
          ? normalized.where((m) => m.id <= 0 || m.id > clearedBefore).toList()
          : normalized;

      state = state.copyWith(
        isLoading: false,
        channel: effectivePartnerId != channel.partnerId
            ? channel.copyWith(partnerId: effectivePartnerId)
            : channel,
        messages: visibleMessages,
        firstUnreadMessageId: firstUnreadId,
        clearFirstUnread: firstUnreadId == null,
        hasMoreHistory: visibleMessages.length >= 20,
        error: null,
      );

      // Subscribe bus to this Discuss channel
      OdooBusService.instance.subscribeDiscussChannel(channel.id);

      // Mark latest message as read in Odoo
      if (normalized.isNotEmpty) {
        final latestId = normalized.last.id;
        if (latestId > 0) {
          unawaited(
            _discussService.markAsRead(
              channelId: channel.id,
              lastMessageId: latestId,
            ),
          );
        }
      }

      if (effectivePartnerId > 0) {
        await _storage.cacheMessages(
          effectivePartnerId,
          normalized.map((m) => m.toJson()).toList(),
        );
      }

      // Enrich missing reply parent quotes from Odoo 18 standard
      // `/discuss/channel/messages` in the background (non-blocking) when
      // custom `/api/chat/channel` did not serialize `parent_id`.
      unawaited(
        _enrichReplyQuotesFromOdooDiscuss(
          channelId: channel.id,
          partnerId: effectivePartnerId,
        ),
      );
    } else {
      state = state.copyWith(
        isLoading: false,
        error: state.messages.isNotEmpty
            ? null
            : (response.message ?? 'Failed to connect to chat'),
      );
    }
  }

  /// Background enrichment using Odoo 18 native `/discuss/channel/messages` so
  /// replies sent from Odoo Web Discuss or other devices always show their
  /// quoted parent message even when custom `/api/chat/channel` omits `parent_id`.
  Future<void> _enrichReplyQuotesFromOdooDiscuss({
    required int channelId,
    required int partnerId,
  }) async {
    if (channelId <= 0 || state.messages.isEmpty) return;
    final res = await _discussService.fetchChannelMessages(
      channelId: channelId,
      limit: state.messages.length.clamp(30, 80),
    );
    if (!mounted || !res.success || res.data == null) return;
    if (state.channel?.id != channelId) return;

    final discussById = <int, ChatMessageModel>{
      for (final m in res.data!)
        if (m.id > 0 &&
            (m.replyToId != null ||
                (m.replyToText != null && m.replyToText!.isNotEmpty) ||
                m.reactionDetails.isNotEmpty))
          m.id: m,
    };
    if (discussById.isEmpty) return;

    var changed = false;
    final patched = state.messages.map((m) {
      final d = discussById[m.id];
      if (d == null) return m;
      final nextReplyId = m.replyToId ?? d.replyToId;
      final nextReplyText =
          (m.replyToText != null && m.replyToText!.isNotEmpty)
              ? m.replyToText
              : d.replyToText;
      final nextReplyAuthor =
          (m.replyToAuthor != null && m.replyToAuthor!.isNotEmpty)
              ? m.replyToAuthor
              : d.replyToAuthor;
      final needsReactionDetails =
          d.reactionDetails.isNotEmpty &&
          (m.reactionDetails.isEmpty ||
              m.reactionDetails.values.any((r) => r.partnerIds.isEmpty));
      if (nextReplyId != m.replyToId ||
          nextReplyText != m.replyToText ||
          nextReplyAuthor != m.replyToAuthor ||
          needsReactionDetails) {
        changed = true;
        return m.copyWith(
          replyToId: nextReplyId,
          replyToText: nextReplyText,
          replyToAuthor: nextReplyAuthor,
          reactionDetails: needsReactionDetails ? d.reactionDetails : null,
        );
      }
      return m;
    }).toList();

    if (!changed) return;
    final hydrated = ChatMessageModel.hydrateReplyQuotes(patched);
    state = state.copyWith(messages: hydrated);
    if (partnerId > 0) {
      unawaited(
        _storage.cacheMessages(
          partnerId,
          hydrated.map((m) => m.toJson()).toList(),
        ),
      );
    }
  }

  /// Paginate older history messages using Odoo 18 `/discuss/channel/messages`.
  Future<void> loadOlderMessages() async {
    if (state.isLoadingMore ||
        !state.hasMoreHistory ||
        state.channel == null ||
        state.messages.isEmpty) {
      return;
    }

    final positiveIds = state.messages
        .where((m) => m.id > 0)
        .map((m) => m.id)
        .toList();
    if (positiveIds.isEmpty) return;
    positiveIds.sort();
    final oldestId = positiveIds.first;

    state = state.copyWith(isLoadingMore: true);

    final res = await _discussService.fetchOlderMessages(
      channelId: state.channel!.id,
      beforeMessageId: oldestId,
      limit: 30,
    );

    if (!mounted) return;

    if (res.success && res.data != null) {
      final fetched = res.data!;
      if (fetched.isEmpty) {
        state = state.copyWith(isLoadingMore: false, hasMoreHistory: false);
        return;
      }
      final existingIds = state.messages.map((m) => m.id).toSet();
      final uniqueOlder = fetched
          .where((m) => !existingIds.contains(m.id))
          .map(
            (m) => m.copyWith(
              isMe:
                  m.isMe ??
                  (_myPartnerId != null && _myPartnerId! > 0
                      ? m.author.id == _myPartnerId
                      : m.author.id != state.channel!.partnerId),
            ),
          )
          .toList();

      final merged = ChatMessageModel.hydrateReplyQuotes(
        _sortMessages([...uniqueOlder, ...state.messages]),
      );
      state = state.copyWith(
        isLoadingMore: false,
        hasMoreHistory: fetched.length >= 30,
        messages: merged,
      );
    } else {
      state = state.copyWith(isLoadingMore: false, hasMoreHistory: false);
    }
  }

  /// Append an incoming real-time message while avoiding duplicates and reconciling optimistic echoes.
  void addIncomingMessage(ChatMessageModel msg) {
    final otherPartnerId = state.channel?.partnerId;
    final resolvedIncomingIsMe = resolveDirectMessageIsMe(
      msg,
      myPartnerId: _myPartnerId,
      otherPartnerId: otherPartnerId,
      myName: _myName,
    );
    final normalizedMsg = resolvedIncomingIsMe != null && msg.isMe == null
        ? msg.copyWith(isMe: resolvedIncomingIsMe)
        : msg;

    // 1. Exact ID match -> merge richer metadata (author, isMe, attachments,
    // reactions) in place so partial Odoo 18 `mail.record/insert` frames get
    // upgraded when `discuss.channel/new_message` or Quick Reply arrives.
    final existingIdx = state.messages.indexWhere(
      (m) => m.id == normalizedMsg.id,
    );
    if (existingIdx != -1) {
      final existing = state.messages[existingIdx];
      final updated = List<ChatMessageModel>.from(state.messages);

      final upgradedAuthor =
          (existing.author.id <= 0 && normalizedMsg.author.id > 0) ||
                  (existing.author.name == 'User' &&
                      normalizedMsg.author.name.isNotEmpty &&
                      normalizedMsg.author.name != 'User')
              ? normalizedMsg.author
              : existing.author;

      bool? upgradedIsMe;
      if (existing.isMe == true || normalizedMsg.isMe == true) {
        upgradedIsMe = true;
      } else if (existing.author.id <= 0 && upgradedAuthor.id > 0) {
        upgradedIsMe = resolveDirectMessageIsMe(
          existing.copyWith(author: upgradedAuthor),
          myPartnerId: _myPartnerId,
          otherPartnerId: otherPartnerId,
          myName: _myName,
        );
      } else {
        upgradedIsMe = existing.isMe ?? normalizedMsg.isMe;
      }

      updated[existingIdx] = existing.copyWith(
        body: normalizedMsg.body.isNotEmpty ? normalizedMsg.body : existing.body,
        author: upgradedAuthor,
        isMe: upgradedIsMe,
        replyToId: existing.replyToId ?? normalizedMsg.replyToId,
        replyToText:
            (existing.replyToText != null && existing.replyToText!.isNotEmpty)
                ? existing.replyToText
                : normalizedMsg.replyToText,
        replyToAuthor:
            (existing.replyToAuthor != null &&
                    existing.replyToAuthor!.isNotEmpty)
                ? existing.replyToAuthor
                : normalizedMsg.replyToAuthor,
        attachments: normalizedMsg.attachments.isNotEmpty
            ? normalizedMsg.attachments
            : existing.attachments,
        reactionDetails: normalizedMsg.reactionDetails.isNotEmpty
            ? normalizedMsg.reactionDetails
            : existing.reactionDetails,
        deliveryStatus: existing.deliveryStatus == 'sending'
            ? 'sent'
            : existing.deliveryStatus,
      );
      final hydratedExisting = ChatMessageModel.hydrateReplyQuotes(updated);
      state = state.copyWith(messages: hydratedExisting);
      if (state.channel != null && state.channel!.partnerId > 0) {
        unawaited(
          _storage.cacheMessages(
            state.channel!.partnerId,
            hydratedExisting.map((m) => m.toJson()).toList(),
          ),
        );
      }
      return;
    }

    // 2. Reconcile matching optimistic local echo (id < 0, same body, sent within 15s)
    final optimisticIdx = state.messages.indexWhere(
      (m) =>
          m.id < 0 &&
          m.isMe == true &&
          m.cleanBody == normalizedMsg.cleanBody &&
          m.attachments.length == normalizedMsg.attachments.length,
    );

    List<ChatMessageModel> updated;
    if (optimisticIdx != -1) {
      final opt = state.messages[optimisticIdx];
      updated = List<ChatMessageModel>.from(state.messages);
      updated[optimisticIdx] = normalizedMsg.copyWith(
        isMe: true,
        deliveryStatus: 'sent',
        replyToText: normalizedMsg.replyToText ?? opt.replyToText,
        replyToAuthor: normalizedMsg.replyToAuthor ?? opt.replyToAuthor,
        replyToId: normalizedMsg.replyToId ?? opt.replyToId,
        attachments: normalizedMsg.attachments.isNotEmpty
            ? normalizedMsg.attachments
            : opt.attachments,
        clearUploadProgress: true,
      );
    } else {
      updated = [...state.messages, normalizedMsg];
    }

    updated = ChatMessageModel.hydrateReplyQuotes(_sortMessages(updated));
    state = state.copyWith(messages: updated, isPartnerTyping: false);

    if (state.channel != null && state.channel!.partnerId > 0) {
      unawaited(
        _storage.cacheMessages(
          state.channel!.partnerId,
          updated.map((m) => m.toJson()).toList(),
        ),
      );
    }
  }

  void setTyping(bool typing, {String? partnerName}) {
    state = state.copyWith(
      isPartnerTyping: typing,
      typingPartnerName: typing ? partnerName : null,
    );
  }

  /// Debounced outgoing typing notification with periodic heartbeat for Odoo 18 Discuss.
  void onUserTypingChanged(bool hasText) {
    final chId = state.channel?.id;
    if (chId == null || chId <= 0) return;

    if (hasText && !_isCurrentlyTypingOut) {
      _isCurrentlyTypingOut = true;
      unawaited(_discussService.notifyTyping(channelId: chId, isTyping: true));
      _outgoingTypingHeartbeat?.cancel();
      _outgoingTypingHeartbeat = Timer.periodic(const Duration(seconds: 4), (_) {
        if (_isCurrentlyTypingOut && state.channel != null) {
          unawaited(
            _discussService.notifyTyping(
              channelId: state.channel!.id,
              isTyping: true,
            ),
          );
        }
      });
    }

    _outgoingTypingDebounce?.cancel();
    if (hasText) {
      _outgoingTypingDebounce = Timer(const Duration(seconds: 4), () {
        _outgoingTypingHeartbeat?.cancel();
        if (_isCurrentlyTypingOut && state.channel != null) {
          _isCurrentlyTypingOut = false;
          unawaited(
            _discussService.notifyTyping(
              channelId: state.channel!.id,
              isTyping: false,
            ),
          );
        }
      });
    } else if (_isCurrentlyTypingOut) {
      _outgoingTypingHeartbeat?.cancel();
      _isCurrentlyTypingOut = false;
      unawaited(_discussService.notifyTyping(channelId: chId, isTyping: false));
    }
  }

  /// Optimistically send a message (text and/or attachments) with upload progress
  /// and clean deduplication against WebSocket echo.
  Future<bool> sendMessage(
    String body, {
    List<MessageAttachment>? attachments,
    String? replyToText,
    String? replyToAuthor,
    int? replyToId,
    bool isForwarded = false,
  }) async {
    if (state.channel == null) {
      state = state.copyWith(error: 'No active channel');
      return false;
    }

    // Stop outgoing typing indicator immediately
    onUserTypingChanged(false);

    final tempId = -DateTime.now().microsecondsSinceEpoch;
    final optimisticMsg = ChatMessageModel(
      id: tempId,
      body: body,
      date: DateTime.now().toUtc().toIso8601String(),
      channelId: state.channel!.id,
      author: MessageAuthor(id: _myPartnerId ?? 0, name: _myName ?? 'You'),
      isMe: true,
      attachments: attachments ?? const [],
      replyToText: replyToText,
      replyToAuthor: replyToAuthor,
      replyToId: replyToId,
      isForwarded: isForwarded,
      deliveryStatus: 'sending',
      uploadProgress: (attachments != null && attachments.isNotEmpty)
          ? 0.05
          : null,
    );

    state = state.copyWith(
      isSending: true,
      clearFirstUnread: true,
      messages: [...state.messages, optimisticMsg],
      error: null,
    );

    final cancelToken = CancelToken();
    _activeUploadTokens[tempId] = cancelToken;

    final response = await _chatApiService.sendMessage(
      channelId: state.channel!.id,
      body: body,
      attachments: attachments,
      parentId: replyToId,
      cancelToken: cancelToken,
      onSendProgress: (sent, total) {
        if (!mounted || total <= 0) return;
        final ratio = (sent / total).clamp(0.05, 0.99);
        _updateMessageById(tempId, (m) => m.copyWith(uploadProgress: ratio));
      },
    );
    _activeUploadTokens.remove(tempId);

    if (!mounted) return response.success;

    if (response.success && response.data != null) {
      final serverMsg = response.data!.message;
      final serverId = serverMsg?.id ?? response.data!.messageId;

      final currentList = List<ChatMessageModel>.from(state.messages);
      final tempIdx = currentList.indexWhere((m) => m.id == tempId);

      // Check if WebSocket ALREADY delivered this exact serverId before HTTP returned!
      final alreadyFromWsIdx = serverId > 0
          ? currentList.indexWhere((m) => m.id == serverId)
          : -1;

      if (alreadyFromWsIdx != -1 && tempIdx != -1) {
        // Merge reply/forwarded metadata into WS message and remove temp duplicate
        currentList[alreadyFromWsIdx] = currentList[alreadyFromWsIdx].copyWith(
          isMe: true,
          deliveryStatus: 'sent',
          replyToText: currentList[alreadyFromWsIdx].replyToText ?? replyToText,
          replyToAuthor:
              currentList[alreadyFromWsIdx].replyToAuthor ?? replyToAuthor,
          replyToId: currentList[alreadyFromWsIdx].replyToId ?? replyToId,
          isForwarded: isForwarded,
          attachments: currentList[alreadyFromWsIdx].attachments.isNotEmpty
              ? currentList[alreadyFromWsIdx].attachments
              : (attachments ?? const []),
          clearUploadProgress: true,
        );
        currentList.removeAt(tempIdx);
      } else {
        final finalized = serverMsg != null
            ? serverMsg.copyWith(
                isMe: true,
                deliveryStatus: 'sent',
                attachments: serverMsg.attachments.isNotEmpty
                    ? serverMsg.attachments
                    : (attachments ?? const []),
                replyToText: serverMsg.replyToText ?? replyToText,
                replyToAuthor: serverMsg.replyToAuthor ?? replyToAuthor,
                replyToId: serverMsg.replyToId ?? replyToId,
                isForwarded: isForwarded,
                clearUploadProgress: true,
              )
            : optimisticMsg.copyWith(
                id: serverId > 0 ? serverId : DateTime.now().millisecondsSinceEpoch,
                deliveryStatus: 'sent',
                clearUploadProgress: true,
              );

        if (tempIdx != -1) {
          currentList[tempIdx] = finalized;
        } else if (!currentList.any((m) => m.id == finalized.id)) {
          currentList.add(finalized);
        }
      }

      final sorted = _sortMessages(currentList);
      state = state.copyWith(isSending: false, messages: sorted, error: null);

      await _storage.cacheMessages(
        state.channel!.partnerId,
        sorted.map((m) => m.toJson()).toList(),
      );
      return true;
    } else {
      // Mark optimistic message as failed so user can retry or delete without data loss
      _updateMessageById(
        tempId,
        (m) => m.copyWith(deliveryStatus: 'failed', clearUploadProgress: true),
      );
      state = state.copyWith(
        isSending: false,
        error: response.message ?? 'Failed to send message',
      );
      return false;
    }
  }

  /// Cancel an in-flight attachment upload and mark it failed so user can retry or discard.
  void cancelUpload(int tempId) {
    final token = _activeUploadTokens.remove(tempId);
    if (token != null && !token.isCancelled) {
      token.cancel('Upload cancelled by user');
    }
    _updateMessageById(
      tempId,
      (m) => m.copyWith(deliveryStatus: 'failed', clearUploadProgress: true),
    );
    state = state.copyWith(isSending: false, error: 'Upload cancelled.');
  }

  /// Clear conversation view locally by saving a watermark without deleting Odoo DB records.
  Future<void> clearChatHistoryLocally() async {
    final channel = state.channel;
    if (channel == null) return;
    final maxId = state.messages
        .where((m) => m.id > 0)
        .fold<int>(0, (prev, m) => m.id > prev ? m.id : prev);
    if (maxId > 0) {
      await _storage.setChannelClearedBeforeId(channel.id, maxId);
    }
    await _storage.clearCachedMessages(channel.partnerId);
    if (mounted) {
      state = state.copyWith(messages: const [], hasMoreHistory: false);
    }
  }

  /// Retry sending a failed optimistic message.
  Future<bool> retryFailedMessage(int failedTempId) async {
    final idx = state.messages.indexWhere((m) => m.id == failedTempId);
    if (idx == -1) return false;
    final failed = state.messages[idx];
    // Remove old failed copy and re-send
    final pruned = List<ChatMessageModel>.from(state.messages)..removeAt(idx);
    state = state.copyWith(messages: pruned);
    return sendMessage(
      failed.body,
      attachments: failed.attachments.isNotEmpty ? failed.attachments : null,
      replyToText: failed.replyToText,
      replyToAuthor: failed.replyToAuthor,
      replyToId: failed.replyToId,
      isForwarded: failed.isForwarded,
    );
  }

  /// Toggle an emoji reaction on a message via `POST /api/chat/message/reaction`.
  ///
  /// Uses [ReactionRepository] for in-flight duplicate protection, optimistic UI
  /// updates, authoritative backend reaction reconciliation (when returned by the API),
  /// and automatic rollback on failure.
  Future<bool> toggleReaction(
    int messageId,
    String emoji, {
    bool syncWithBackend = true,
  }) async {
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return false;

    if (syncWithBackend &&
        _reactionRepository.isRequestInFlight(messageId, emoji)) {
      return false;
    }

    final original = state.messages[idx];
    final myId = _myPartnerId ?? -1;
    final myName = _myName ?? 'You';

    final toggled = ReactionRepository.applyOptimisticToggle(
      message: original,
      emoji: emoji,
      myPartnerId: myId,
      myName: myName,
    );

    _updateMessageById(messageId, (_) => toggled.updatedMessage);

    if (syncWithBackend && messageId > 0 && state.channel != null) {
      final res = await _reactionRepository.toggleReaction(
        messageId: messageId,
        emoji: emoji,
        currentlyReacted: !toggled.isAdding,
      );
      if (!mounted) return res.success;
      if (!res.success) {
        // Rollback cleanly on failure and surface honest backend error
        _updateMessageById(messageId, (_) => original);
        state = state.copyWith(
          error: res.message ?? 'Could not update reaction',
        );
        return false;
      }
      // If backend returned authoritative updated reactions, reconcile with it
      final serverReactions = res.data?.serverReactions;
      if (serverReactions != null) {
        _updateMessageById(
          messageId,
          (m) => m.copyWith(reactionDetails: serverReactions),
        );
      }
    }

    if (state.channel != null) {
      unawaited(
        _storage.cacheMessages(
          state.channel!.partnerId,
          state.messages.map((m) => m.toJson()).toList(),
        ),
      );
    }
    return true;
  }

  /// Backward-compatible wrapper retained for existing unit tests.
  void addReaction(int messageId, String emoji) {
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return;
    final m = state.messages[idx];
    final reactions = Map<String, int>.from(m.effectiveReactions);
    reactions[emoji] = (reactions[emoji] ?? 0) + 1;
    final details = Map<String, MessageReactionDetail>.from(m.reactionDetails);
    details[emoji] = MessageReactionDetail(
      emoji: emoji,
      count: reactions[emoji]!,
      partnerIds: details[emoji]?.partnerIds ?? const [],
      partnerNames: details[emoji]?.partnerNames ?? const [],
    );
    _updateMessageById(
      messageId,
      (msg) => msg.copyWith(reactions: reactions, reactionDetails: details),
    );
    if (state.channel != null) {
      unawaited(
        _storage.cacheMessages(
          state.channel!.partnerId,
          state.messages.map((msg) => msg.toJson()).toList(),
        ),
      );
    }
  }

  /// Edit a message via Odoo 18 `/mail/message/update_content` (respects Odoo author permissions).
  Future<bool> editMessage(int messageId, String newBody) async {
    final trimmed = newBody.trim();
    if (trimmed.isEmpty || messageId <= 0) return false;
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return false;
    final original = state.messages[idx];

    _updateMessageById(
      messageId,
      (m) => m.copyWith(body: trimmed, isEdited: true),
    );

    final res = await _discussService.updateMessageContent(
      messageId: messageId,
      newBody: trimmed,
    );
    if (!res.success && mounted) {
      _updateMessageById(messageId, (_) => original);
      state = state.copyWith(
        error: res.message ?? 'Cannot edit this message',
      );
      return false;
    }

    if (state.channel != null) {
      unawaited(
        _storage.cacheMessages(
          state.channel!.partnerId,
          state.messages.map((m) => m.toJson()).toList(),
        ),
      );
    }
    return true;
  }

  /// Delete a message via Odoo 18 `/mail/message/update_content` (respects permissions).
  /// For local failed optimistic messages (`id < 0`), removes locally without API call.
  Future<bool> deleteMessage(
    int messageId, {
    bool syncWithBackend = true,
  }) async {
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return false;

    final originalList = state.messages;

    if (messageId < 0 || !syncWithBackend || state.channel == null) {
      final updated = state.messages.where((m) => m.id != messageId).toList();
      state = state.copyWith(messages: updated);
      if (state.channel != null) {
        unawaited(
          _storage.cacheMessages(
            state.channel!.partnerId,
            updated.map((m) => m.toJson()).toList(),
          ),
        );
      }
      return true;
    }

    // Optimistically mark deleted
    _updateMessageById(
      messageId,
      (m) => m.copyWith(body: '', attachments: const [], isDeleted: true),
    );

    final res = await _discussService.updateMessageContent(
      messageId: messageId,
      newBody: '',
    );

    if (!res.success && mounted) {
      state = state.copyWith(
        messages: originalList,
        error: res.message ?? 'You do not have permission to delete this message',
      );
      return false;
    }

    if (state.channel != null) {
      unawaited(
        _storage.cacheMessages(
          state.channel!.partnerId,
          state.messages.map((m) => m.toJson()).toList(),
        ),
      );
    }
    return true;
  }

  /// Pin or unpin a message in the active Discuss channel.
  Future<bool> togglePinMessage(int messageId) async {
    if (state.channel == null || messageId <= 0) return false;
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return false;
    final original = state.messages[idx];
    final nextPinned = !original.isPinned;

    _updateMessageById(messageId, (m) => m.copyWith(isPinned: nextPinned));

    final res = await _discussService.setMessagePin(
      channelId: state.channel!.id,
      messageId: messageId,
      pinned: nextPinned,
    );
    if (!res.success && mounted) {
      _updateMessageById(messageId, (_) => original);
      state = state.copyWith(
        error: res.message ?? 'Unable to update pinned message',
      );
      return false;
    }
    return true;
  }

  /// Star or unstar a message (`mail.message.toggle_message_starred`).
  Future<bool> toggleStarMessage(int messageId) async {
    if (messageId <= 0) return false;
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return false;
    final original = state.messages[idx];
    final nextStarred = !original.isStarred;

    _updateMessageById(messageId, (m) => m.copyWith(isStarred: nextStarred));

    final res = await _discussService.toggleMessageStar(messageId: messageId);
    if (!res.success && mounted) {
      _updateMessageById(messageId, (_) => original);
      state = state.copyWith(
        error: res.message ?? 'Unable to star message',
      );
      return false;
    }
    return true;
  }

  /// Update delivery status ticks (`sent` -> `delivered` -> `read`) on receipt bus event.
  void applyReadReceipt({int? seenMessageId, int? fetchedMessageId}) {
    if (seenMessageId == null && fetchedMessageId == null) return;
    bool changed = false;
    final updated = state.messages.map((m) {
      if (m.isMe != true || m.id <= 0) return m;
      if (seenMessageId != null &&
          m.id <= seenMessageId &&
          m.deliveryStatus != 'read') {
        changed = true;
        return m.copyWith(deliveryStatus: 'read');
      }
      if (fetchedMessageId != null &&
          m.id <= fetchedMessageId &&
          m.deliveryStatus == 'sent') {
        changed = true;
        return m.copyWith(deliveryStatus: 'delivered');
      }
      return m;
    }).toList();

    if (changed) {
      state = state.copyWith(messages: updated);
    }
  }

  void _applyBusReaction(OdooReactionEvent event) {
    final activeChannelId = state.channel?.id;
    if (event.channelId != null &&
        event.channelId! > 0 &&
        activeChannelId != null &&
        event.channelId != activeChannelId) {
      return; // Prevent cross-channel reaction leaks
    }

    final idx = state.messages.indexWhere((m) => m.id == event.messageId);
    if (idx == -1) return;

    _updateMessageById(
      event.messageId,
      (msg) => ReactionRepository.applyRealtimeReactionEvent(
        message: msg,
        event: event,
      ),
    );

    if (state.channel != null && state.channel!.partnerId > 0) {
      unawaited(
        _storage.cacheMessages(
          state.channel!.partnerId,
          state.messages.map((m) => m.toJson()).toList(),
        ),
      );
    }
  }

  void _applyBusMessageUpdate(OdooMessageUpdateEvent event) {
    final idx = state.messages.indexWhere((m) => m.id == event.messageId);
    if (idx == -1) return;
    _updateMessageById(event.messageId, (m) {
      return m.copyWith(
        body: event.newBody ?? m.body,
        isDeleted: event.isDeleted ?? m.isDeleted,
        isPinned: event.isPinned ?? m.isPinned,
        isStarred: event.isStarred ?? m.isStarred,
        isEdited: (event.newBody != null && event.newBody!.isNotEmpty)
            ? true
            : m.isEdited,
      );
    });
  }

  void _updateMessageById(
    int id,
    ChatMessageModel Function(ChatMessageModel) transform,
  ) {
    final idx = state.messages.indexWhere((m) => m.id == id);
    if (idx == -1) return;
    final updated = List<ChatMessageModel>.from(state.messages);
    updated[idx] = transform(updated[idx]);
    state = state.copyWith(messages: updated);
  }

  List<ChatMessageModel> _normalizeAndSortMessages(
    List<ChatMessageModel> raw, {
    required int partnerId,
    int? seenId,
    int? fetchedId,
  }) {
    final seenIds = <int>{};
    final result = <ChatMessageModel>[];
    for (final m in raw) {
      if (!seenIds.add(m.id)) continue;
      final isMe =
          m.isMe ??
          (_myPartnerId != null && _myPartnerId! > 0
              ? m.author.id == _myPartnerId
              : m.author.id != partnerId);
      var status = m.deliveryStatus;
      if (isMe && m.id > 0) {
        if (seenId != null && m.id <= seenId) {
          status = 'read';
        } else if (fetchedId != null && m.id <= fetchedId) {
          status = 'delivered';
        } else if (status == 'read' && seenId != null && m.id > seenId) {
          status = 'sent';
        }
      }
      result.add(m.copyWith(isMe: isMe, deliveryStatus: status));
    }
    return _sortMessages(result);
  }

  List<ChatMessageModel> _sortMessages(List<ChatMessageModel> list) {
    final copy = List<ChatMessageModel>.from(list);
    copy.sort((a, b) {
      final da = a.parsedDate;
      final db = b.parsedDate;
      if (da != null && db != null) {
        final cmp = da.compareTo(db);
        if (cmp != 0) return cmp;
      }
      // Positive IDs sorted ascending; negative optimistic IDs go to the end
      if (a.id > 0 && b.id > 0) return a.id.compareTo(b.id);
      if (a.id < 0 && b.id > 0) return 1;
      if (a.id > 0 && b.id < 0) return -1;
      return b.id.compareTo(a.id);
    });
    return copy;
  }

  void clearError() {
    state = state.copyWith(error: null);
  }

  void clearChat() {
    _incomingTypingTimer?.cancel();
    _outgoingTypingDebounce?.cancel();
    if (_isCurrentlyTypingOut && state.channel != null) {
      _isCurrentlyTypingOut = false;
      unawaited(
        _discussService.notifyTyping(
          channelId: state.channel!.id,
          isTyping: false,
        ),
      );
    }
    state = ChatState();
  }

  @override
  void dispose() {
    for (final token in _activeUploadTokens.values) {
      if (!token.isCancelled) token.cancel('disposed');
    }
    _activeUploadTokens.clear();
    _msgSub?.cancel();
    _directReplySub?.cancel();
    _typingSub?.cancel();
    _reactionSub?.cancel();
    _receiptSub?.cancel();
    _updateSub?.cancel();
    _incomingTypingTimer?.cancel();
    _outgoingTypingDebounce?.cancel();
    _outgoingTypingHeartbeat?.cancel();
    super.dispose();
  }
}

final chatApiProvider = StateNotifierProvider<ChatNotifier, ChatState>((ref) {
  final chatApiService = ref.watch(chatApiServiceProvider);
  final discussService = ref.watch(odooDiscussServiceProvider);
  final reactionRepo = ref.watch(reactionRepositoryProvider);
  return ChatNotifier(
    chatApiService,
    discussService: discussService,
    reactionRepository: reactionRepo,
  );
});
