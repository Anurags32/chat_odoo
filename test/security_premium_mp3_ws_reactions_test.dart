import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glint_audio_pure/glint_audio_pure.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nspl_odoo/core/entitlements/premium_entitlement.dart';
import 'package:nspl_odoo/core/entitlements/premium_upgrade_dialog.dart';
import 'package:nspl_odoo/core/network/dio_client.dart';
import 'package:nspl_odoo/core/network/odoo_bus_service.dart';
import 'package:nspl_odoo/core/security/app_lock_provider.dart';
import 'package:nspl_odoo/core/security/app_lock_screen.dart';
import 'package:nspl_odoo/core/security/app_lock_service.dart';
import 'package:nspl_odoo/core/storage/storage_service.dart';
import 'package:nspl_odoo/features/call/data/models/call_model.dart';
import 'package:nspl_odoo/features/call/data/providers/call_provider.dart';
import 'package:nspl_odoo/features/call/data/services/odoo_api.dart';
import 'package:nspl_odoo/features/call/data/services/rtc_call_service.dart';
import 'package:nspl_odoo/features/call/data/services/signaling_service.dart';
import 'package:nspl_odoo/features/call/data/services/webrtc_service.dart';
import 'package:nspl_odoo/features/call/presentation/pages/incoming_call_dialog.dart';
import 'package:nspl_odoo/features/chat/data/providers/chat_api_provider.dart';
import 'package:nspl_odoo/features/chat/data/providers/conversations_provider.dart';
import 'package:nspl_odoo/features/chat/data/repositories/reaction_repository.dart';
import 'package:nspl_odoo/features/chat/data/services/chat_api_service.dart';
import 'package:nspl_odoo/features/chat/data/services/mp3_audio_converter.dart';
import 'package:nspl_odoo/features/chat/data/services/odoo_discuss_service.dart';
import 'package:nspl_odoo/features/chat/domain/models/channel_model.dart';
import 'package:nspl_odoo/features/groups/data/providers/group_api_provider.dart';
import 'package:nspl_odoo/features/groups/data/services/group_api_service.dart';

class _FakeAppLockService extends AppLockService {
  bool enabledValue;
  int timeoutValue;
  bool deviceAuthSupported;
  bool nextDeviceAuthResult;
  int deviceAuthCalls = 0;
  String? storedPin;

  _FakeAppLockService({
    this.enabledValue = true,
    this.timeoutValue = 0,
    this.deviceAuthSupported = true,
    this.nextDeviceAuthResult = true,
    this.storedPin,
  });

  @override
  Future<bool> isAppLockEnabled() async => enabledValue;

  @override
  Future<void> setAppLockEnabled(bool enabled) async => enabledValue = enabled;

  @override
  Future<int> getLockTimeoutSeconds() async => timeoutValue;

  @override
  Future<void> setLockTimeoutSeconds(int seconds) async =>
      timeoutValue = seconds;

  @override
  Future<bool> canUseDeviceAuth() async => deviceAuthSupported;

  @override
  Future<bool> authenticateWithDevice({
    String reason = 'Authenticate',
  }) async {
    deviceAuthCalls++;
    return nextDeviceAuthResult;
  }

  @override
  Future<bool> hasCustomPin() async => storedPin != null;

  @override
  Future<bool> setCustomPin(String pin) async {
    if (!RegExp(r'^\d{4,6}$').hasMatch(pin)) return false;
    storedPin = pin;
    return true;
  }

  @override
  Future<bool> verifyCustomPin(String pin) async =>
      storedPin != null && storedPin == pin;

  @override
  Future<void> clearCustomPin() async => storedPin = null;
}

class _StubAdapter implements HttpClientAdapter {
  final ResponseBody Function(RequestOptions opts) handler;
  _StubAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => handler(options);

  @override
  void close({bool force = false}) {}
}

DioClient _mockDio(ResponseBody Function(RequestOptions opts) handler) {
  final dio = Dio(BaseOptions(baseUrl: 'https://mock.odoo.local/api'));
  dio.httpClientAdapter = _StubAdapter(handler);
  return DioClient.withDio(dio);
}

ResponseBody _okJson(dynamic data) => ResponseBody.fromString(
  jsonEncode(data),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

/// Synthesize a valid uncompressed 16-bit PCM mono WAV file containing a 440 Hz tone.
Uint8List _synthesizeTestWav({
  required int sampleRate,
  double durationSeconds = 1.2,
}) {
  final numSamples = (sampleRate * durationSeconds).round();
  final dataSize = numSamples * 2;
  final totalSize = 44 + dataSize;
  final bytes = Uint8List(totalSize);
  final bd = ByteData.sublistView(bytes);

  // RIFF header
  bytes.setAll(0, 'RIFF'.codeUnits);
  bd.setUint32(4, totalSize - 8, Endian.little);
  bytes.setAll(8, 'WAVE'.codeUnits);
  // fmt chunk (PCM16 mono)
  bytes.setAll(12, 'fmt '.codeUnits);
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little); // PCM
  bd.setUint16(22, 1, Endian.little); // Mono
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * 2, Endian.little); // ByteRate
  bd.setUint16(32, 2, Endian.little); // BlockAlign
  bd.setUint16(34, 16, Endian.little); // BitsPerSample
  // data chunk
  bytes.setAll(36, 'data'.codeUnits);
  bd.setUint32(40, dataSize, Endian.little);

  for (var i = 0; i < numSamples; i++) {
    final t = i / sampleRate;
    final sample = (math.sin(2 * math.pi * 440.0 * t) * 16000).round();
    bd.setInt16(44 + i * 2, sample, Endian.little);
  }
  return bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    OdooBusService.instance.skipSocketConnect = true;
    PremiumEntitlementService.instance.reset();
  });

  tearDown(() {
    OdooBusService.instance.skipSocketConnect = false;
    PremiumEntitlementService.instance.reset();
  });

  // ── 1. APP LOCK / SCREEN LOCK LIFECYCLE SECURITY TESTS ─────────────────────
  group('AppLockNotifier Lifecycle & Security Tests', () {
    test(
      'locks immediately on screen lock / background (inactive -> paused -> resumed) and unlocks on biometric auth without clearing session',
      () async {
        var fakeClock = DateTime(2026, 12, 15, 10, 0, 0);
        final service = _FakeAppLockService(
          enabledValue: true,
          timeoutValue: 0,
          deviceAuthSupported: true,
          nextDeviceAuthResult: true,
        );
        final notifier = AppLockNotifier(
          service: service,
          now: () => fakeClock,
        );
        addTearDown(notifier.dispose);

        await notifier.onUserLoggedIn();
        expect(notifier.state.isLocked, isFalse);
        expect(notifier.state.shouldHideProtectedContent, isFalse);

        // User locks mobile screen -> inactive -> paused
        notifier.onLifecycleChanged(AppLifecycleState.inactive);
        expect(notifier.state.showPrivacyShield, isTrue);

        notifier.onLifecycleChanged(AppLifecycleState.paused);
        expect(notifier.state.isLocked, isTrue);
        expect(notifier.state.shouldHideProtectedContent, isTrue);

        // User unlocks mobile screen 5 seconds later -> resumed
        fakeClock = fakeClock.add(const Duration(seconds: 5));
        service.nextDeviceAuthResult = false; // Simulate initial cancel
        notifier.onLifecycleChanged(AppLifecycleState.resumed);
        expect(notifier.state.isLocked, isTrue);
        expect(notifier.state.shouldHideProtectedContent, isTrue);

        // Wait past auto-prompt delay
        await Future<void>.delayed(const Duration(milliseconds: 280));
        expect(service.deviceAuthCalls, 1);
        expect(notifier.state.isLocked, isTrue);

        // User authenticates successfully
        service.nextDeviceAuthResult = true;
        final unlocked = await notifier.authenticateWithDevice();
        expect(unlocked, isTrue);
        expect(notifier.state.isLocked, isFalse);
        expect(notifier.state.showPrivacyShield, isFalse);
      },
    );

    test(
      'honors configurable timeout (30s): stays unlocked at 10s, locks after 35s',
      () async {
        var fakeClock = DateTime(2026, 12, 15, 10, 0, 0);
        final service = _FakeAppLockService(
          enabledValue: true,
          timeoutValue: 30,
          deviceAuthSupported: false,
          storedPin: '1234',
        );
        final notifier = AppLockNotifier(
          service: service,
          now: () => fakeClock,
        );
        addTearDown(notifier.dispose);
        await notifier.onUserLoggedIn();

        // Short app switch (10s < 30s timeout) -> must NOT prompt unnecessarily
        notifier.onLifecycleChanged(AppLifecycleState.inactive);
        notifier.onLifecycleChanged(AppLifecycleState.paused);
        expect(notifier.state.isLocked, isFalse);
        expect(notifier.state.showPrivacyShield, isTrue);

        fakeClock = fakeClock.add(const Duration(seconds: 10));
        notifier.onLifecycleChanged(AppLifecycleState.resumed);
        expect(notifier.state.isLocked, isFalse);
        expect(notifier.state.showPrivacyShield, isFalse);

        // Longer background / screen lock (35s >= 30s timeout) -> MUST lock!
        notifier.onLifecycleChanged(AppLifecycleState.paused);
        fakeClock = fakeClock.add(const Duration(seconds: 35));
        notifier.onLifecycleChanged(AppLifecycleState.resumed);
        expect(notifier.state.isLocked, isTrue);
        expect(notifier.state.shouldHideProtectedContent, isTrue);

        // Wrong PIN rejected, correct PIN unlocks
        expect(await notifier.unlockWithPin('9999'), isFalse);
        expect(notifier.state.isLocked, isTrue);
        expect(await notifier.unlockWithPin('1234'), isTrue);
        expect(notifier.state.isLocked, isFalse);
      },
    );

    test(
      'short transient inactive -> resumed (notification peek) clears privacy shield without locking',
      () async {
        final service = _FakeAppLockService(enabledValue: true, timeoutValue: 0);
        final notifier = AppLockNotifier(service: service);
        addTearDown(notifier.dispose);
        await notifier.onUserLoggedIn();

        notifier.onLifecycleChanged(AppLifecycleState.inactive);
        expect(notifier.state.showPrivacyShield, isTrue);
        expect(notifier.state.isLocked, isFalse);

        notifier.onLifecycleChanged(AppLifecycleState.resumed);
        expect(notifier.state.showPrivacyShield, isFalse);
        expect(notifier.state.isLocked, isFalse);
      },
    );

    testWidgets(
      'AppLockGate completely obscures protected chat screen while locked and unlocks via PIN',
      (tester) async {
        final service = _FakeAppLockService(
          enabledValue: true,
          timeoutValue: 0,
          deviceAuthSupported: false,
          storedPin: '2468',
        );
        final lockNotifier = AppLockNotifier(service: service);
        await lockNotifier.initialize(isLoggedIn: true);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appLockProvider.overrideWith((_) => lockNotifier),
            ],
            child: const MaterialApp(
              home: AppLockGate(
                child: Scaffold(
                  body: Center(child: Text('CONFIDENTIAL_CHAT_CONTENT')),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Lock screen must be visible & intercepting
        expect(find.text('Virupaksh Chat Locked'), findsOneWidget);
        final popScope = tester.widget<PopScope>(find.byType(PopScope).first);
        expect(popScope.canPop, isFalse);

        // Enter PIN 2468 on keypad
        for (final d in ['2', '4', '6', '8']) {
          await tester.tap(find.byKey(ValueKey('pin_digit_$d')));
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(find.text('Virupaksh Chat Locked'), findsNothing);
        expect(find.text('CONFIDENTIAL_CHAT_CONTENT'), findsOneWidget);
      },
    );
  });

  // ── 2. PREMIUM-ONLY CALLING ENFORCEMENT TESTS ──────────────────────────────
  group('Premium-Only Calling Entitlement & Blocking Tests', () {
    test(
      'free users are blocked from voice calls, video calls, incoming calls, and CallManager startCall',
      () async {
        final entitlement = PremiumEntitlementService.instance.current;
        expect(entitlement.isPremiumUser, isFalse);
        expect(entitlement.canMakeVoiceCall, isFalse);
        expect(entitlement.canMakeVideoCall, isFalse);
        expect(entitlement.canUseGroupCalls, isFalse);
        expect(entitlement.canReceiveCalls, isFalse);

        final api = OdooApi();
        final rtc = RtcCallService(
          odooApi: api,
          signalingService: SignalingService(api),
        );
        final webrtc = WebRtcService();
        final manager = CallManagerNotifier(
          rtc,
          webrtc,
          ChatApiService(dioClient: _mockDio((_) => _okJson({}))),
        );
        addTearDown(() async {
          manager.dispose();
          rtc.dispose();
          await webrtc.dispose();
        });

        // Outgoing audio & video calls must be blocked
        final audioOk = await manager.startCall(
          channelId: 4,
          calleePartnerId: 3,
          calleeName: 'Administrator',
          callType: CallType.audio,
        );
        expect(audioOk, isFalse);
        expect(manager.state.status, CallState.idle);
        expect(manager.state.activeCall, isNull);

        final videoOk = await manager.startCall(
          channelId: 4,
          calleePartnerId: 3,
          calleeName: 'Administrator',
          callType: CallType.video,
        );
        expect(videoOk, isFalse);
        expect(manager.state.status, CallState.idle);

        // Incoming call triggers (Bus & Push) must be suppressed for free users
        manager.showIncomingCall(channelId: 4, callerName: 'Administrator');
        expect(manager.state.status, CallState.idle);
        expect(manager.state.isIncoming, isFalse);

        manager.setIncomingCallFromPush(
          callId: 4,
          callerName: 'Administrator',
          callType: CallType.video,
        );
        expect(manager.state.status, CallState.idle);

        manager.handleBusEvent('incoming', {
          'call_id': 4,
          'caller_name': 'Administrator',
        });
        expect(manager.state.status, CallState.idle);
        expect(await manager.acceptCall(), isFalse);
      },
    );

    test('future Premium entitlement cleanly unlocks all calling gates', () {
      PremiumEntitlementService.instance.setForTesting(isPremiumUser: true);
      final premium = PremiumEntitlementService.instance.current;
      expect(premium.isPremiumUser, isTrue);
      expect(premium.canMakeVoiceCall, isTrue);
      expect(premium.canMakeVideoCall, isTrue);
      expect(premium.canUseGroupCalls, isTrue);
      expect(premium.canReceiveCalls, isTrue);
    });

    testWidgets(
      'IncomingCallDialog hides completely for free users and PremiumUpgradeDialog renders cleanly',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: Column(
                    children: [
                      const IncomingCallDialog(),
                      ElevatedButton(
                        onPressed: () => PremiumUpgradeDialog.show(
                          context,
                          featureName: 'Voice Calling',
                        ),
                        child: const Text('Open Upgrade'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.text('Incoming Audio Call...'), findsNothing);

        await tester.tap(find.text('Open Upgrade'));
        await tester.pumpAndSettle();
        expect(find.text('PREMIUM FEATURE'), findsOneWidget);
        expect(find.text('Upgrade to Unlock Voice Calling'), findsOneWidget);
        expect(find.byKey(const ValueKey('premium_upgrade_cta_btn')), findsOneWidget);
      },
    );
  });

  // ── 3. GENUINE MP3 VOICE ENCODING TESTS ────────────────────────────────────
  group('Genuine MPEG-1 Layer III (.mp3) Voice Message Converter Tests', () {
    test(
      'encodes 44.1 kHz PCM WAV into genuine MPEG-1 Layer III MP3 bytes that decode cleanly',
      () {
        final wavBytes = _synthesizeTestWav(
          sampleRate: 44100,
          durationSeconds: 1.2,
        );
        final res = Mp3AudioConverter.convertWavBytesToMp3(
          wavBytes,
          bitrateKbps: 96,
        );

        expect(Mp3AudioConverter.isValidMp3Bytes(res.mp3Bytes), isTrue);
        expect(res.sampleRate, 44100);
        expect(res.bitrateKbps, 96);
        expect(res.frameCount, greaterThan(40));

        // Verify genuine MPEG-1 Layer III frame sync (0xFF 0xFB / 0xFA)
        expect(res.mp3Bytes[0], 0xFF);
        expect(res.mp3Bytes[1] & 0xE6, 0xE2); // Sync + Layer III (01)

        // Round-trip decode verification
        final decoded = mp3Decode(res.mp3Bytes);
        expect(decoded.sampleRate, 44100);
        expect(decoded.channels, 1);
        expect(decoded.samples.length, greaterThan(40000));
      },
    );

    test(
      'resamples non-MPEG-1 16 kHz WAV input to 44.1 kHz genuine MP3 and deletes temp WAV on file conversion',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('mp3_voice_test_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final wavPath = '${tempDir.path}/voice_raw.wav';
        final mp3Path = '${tempDir.path}/voice_out.mp3';
        await File(wavPath).writeAsBytes(
          _synthesizeTestWav(sampleRate: 16000, durationSeconds: 1.0),
        );

        final res = await Mp3AudioConverter.convertWavFileToMp3File(
          wavPath: wavPath,
          mp3Path: mp3Path,
        );

        expect(await File(wavPath).exists(), isFalse);
        expect(await File(mp3Path).exists(), isTrue);
        final savedBytes = await File(mp3Path).readAsBytes();
        expect(Mp3AudioConverter.isValidMp3Bytes(savedBytes), isTrue);
        expect(res.sampleRate, 44100);
        expect(res.frameCount, greaterThan(30));
      },
    );

    test(
      'rejects renamed WAV / M4A / OGG containers and keeps both .mp3 and legacy .m4a playable as audio',
      () {
        final fakeWav = Uint8List.fromList('RIFF\x24\x00\x00\x00WAVE'.codeUnits);
        final fakeM4a = Uint8List.fromList(
          [0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70, 0x4D, 0x34, 0x41],
        );
        final fakeOgg = Uint8List.fromList('OggS\x00\x02\x00\x00'.codeUnits);

        expect(Mp3AudioConverter.isValidMp3Bytes(fakeWav), isFalse);
        expect(Mp3AudioConverter.isValidMp3Bytes(fakeM4a), isFalse);
        expect(Mp3AudioConverter.isValidMp3Bytes(fakeOgg), isFalse);

        final mp3Att = MessageAttachment(
          filename: 'voice_12345.mp3',
          mimetype: Mp3AudioConverter.mp3MimeType,
        );
        final legacyM4a = MessageAttachment(
          filename: 'voice_old.m4a',
          mimetype: 'audio/m4a',
        );
        expect(mp3Att.isAudio, isTrue);
        expect(mp3Att.mimetype, 'audio/mpeg');
        expect(legacyM4a.isAudio, isTrue);
      },
    );
  });

  // ── 4. REAL-TIME WEBSOCKET MESSAGE REACTIONS TESTS ─────────────────────────
  group('Real-Time WebSocket Message Reactions Tests', () {
    test(
      'receives message_reaction (add/remove/multi-user/multi-emoji/idempotent) over existing OdooBusService WebSocket',
      () async {
        final client = _mockDio((opts) {
          if (opts.path.contains('/chat/channel')) {
            return _okJson({
              'success': true,
              'channel': {
                'id': 3,
                'name': 'Administrator',
                'partner_id': 7,
                'messages': [
                  {
                    'id': 125,
                    'body': '<p>Hello team</p>',
                    'date': '2026-12-15 09:00:00',
                    'author': {'id': 7, 'name': 'Administrator'},
                    'is_me': false,
                  },
                ],
              },
            });
          }
          return _okJson({'jsonrpc': '2.0', 'result': {}});
        });

        final notifier = ChatNotifier(
          ChatApiService(dioClient: client),
          discussService: OdooDiscussService(dioClient: client),
        );
        addTearDown(notifier.dispose);
        await notifier.createChannel(7);

        // 1. Device A adds 👍 -> exact `message_reaction` flat WS payload
        OdooBusService.instance.processRawFrames([
          {
            'id': 9101,
            'message': {
              'type': 'message_reaction',
              'message_id': 125,
              'channel_id': 3,
              'partner_id': 7,
              'content': '👍',
              'action': 'add',
            },
          },
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        var msg = notifier.state.messages.first;
        expect(msg.effectiveReactions['👍'], 1);
        expect(msg.reactionDetails['👍']?.partnerIds, [7]);

        // 2. Duplicate WS echo for same partner 7 must NOT double count!
        OdooBusService.instance.processRawFrames([
          {
            'id': 9102,
            'message': {
              'type': 'message_reaction',
              'payload': {
                'message_id': 125,
                'channel_id': 3,
                'partner_id': 7,
                'content': '👍',
                'action': 'add',
              },
            },
          },
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        msg = notifier.state.messages.first;
        expect(msg.effectiveReactions['👍'], 1);

        // 3. Second user (partner 9) adds 👍 AND ❤️ -> count becomes 2 for 👍 and 1 for ❤️
        OdooBusService.instance.processRawFrames([
          {
            'id': 9103,
            'message': {
              'type': 'message_reaction',
              'message_id': 125,
              'channel_id': 3,
              'partner_id': 9,
              'content': '👍',
              'action': 'add',
            },
          },
          {
            'id': 9104,
            'message': {
              'type': 'message_reaction',
              'message_id': 125,
              'channel_id': 3,
              'partner_id': 9,
              'content': '❤️',
              'action': 'add',
            },
          },
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        msg = notifier.state.messages.first;
        expect(msg.effectiveReactions['👍'], 2);
        expect(msg.effectiveReactions['❤️'], 1);
        expect(msg.reactionDetails['👍']?.partnerIds, containsAll([7, 9]));

        // 4. Partner 7 removes 👍 -> Partner 9's 👍 MUST stay intact (count = 1)!
        OdooBusService.instance.processRawFrames([
          {
            'id': 9105,
            'message': {
              'type': 'message_reaction',
              'message_id': 125,
              'channel_id': 3,
              'partner_id': 7,
              'content': '👍',
              'action': 'remove',
            },
          },
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        msg = notifier.state.messages.first;
        expect(msg.effectiveReactions['👍'], 1);
        expect(msg.reactionDetails['👍']?.partnerIds, [9]);
        expect(msg.effectiveReactions['❤️'], 1);

        // 5. Cross-channel reaction for channel_id=99 must be ignored
        OdooBusService.instance.processRawFrames([
          {
            'id': 9106,
            'message': {
              'type': 'message_reaction',
              'message_id': 125,
              'channel_id': 99,
              'partner_id': 11,
              'content': '🔥',
              'action': 'add',
            },
          },
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(notifier.state.messages.first.effectiveReactions['🔥'], isNull);

        // 6. Odoo 18 native `mail.record/insert` Store tuple ADD + `mail.record/delete`
        OdooBusService.instance.processRawFrames([
          {
            'id': 9107,
            'message': {
              'type': 'mail.record/insert',
              'payload': {
                'mail.message.reaction': [
                  {
                    'content': '🔥',
                    'count': 1,
                    'message': 125,
                    'personas': [
                      [
                        'ADD',
                        [
                          {'id': 7, 'type': 'partner'},
                        ],
                      ],
                    ],
                  },
                ],
                'res.partner': [
                  {'id': 7, 'name': 'Administrator'},
                ],
              },
            },
          },
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(notifier.state.messages.first.effectiveReactions['🔥'], 1);

        OdooBusService.instance.processRawFrames([
          {
            'id': 9108,
            'message': {
              'type': 'mail.record/delete',
              'payload': {
                'mail.message.reaction': [
                  {'content': '🔥', 'message': 125},
                ],
              },
            },
          },
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(notifier.state.messages.first.effectiveReactions['🔥'], isNull);
        expect(notifier.state.messages.first.isDeleted, isFalse);
      },
    );

    test(
      'background reaction updates cached messages via ConversationsMetaNotifier when chat screen is not open',
      () async {
        final storage = StorageService.instance;
        await storage.cacheContacts([
          {
            'id': 2,
            'name': 'Administrator',
            'partner_id': 7,
            'channel_id': 3,
          },
        ]);
        await storage.cacheMessages(7, [
          ChatMessageModel(
            id: 500,
            body: '<p>Background msg</p>',
            date: '2026-12-15T10:00:00Z',
            channelId: 3,
            author: MessageAuthor(id: 7, name: 'Administrator'),
            isMe: false,
          ).toJson(),
        ]);

        final container = ProviderContainer();
        addTearDown(container.dispose);

        // Initialize background coordinator (chat screen is NOT open -> activeChannelId is null)
        container.read(conversationsMetaProvider);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        OdooBusService.instance.processRawFrames([
          {
            'id': 9201,
            'message': {
              'type': 'message_reaction',
              'message_id': 500,
              'channel_id': 3,
              'partner_id': 7,
              'content': '👏',
              'action': 'add',
            },
          },
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final cached = await storage.getCachedMessages(7);
        expect(cached, isNotNull);
        final updated = ChatMessageModel.fromJson(
          (cached!.first as Map).cast<String, dynamic>(),
        );
        expect(updated.effectiveReactions['👏'], 1);
        expect(updated.reactionDetails['👏']?.partnerIds, [7]);
      },
    );

    test(
      'GroupMessagesNotifier applies multi-user WebSocket reactions without overwriting other members',
      () async {
        final client = _mockDio((opts) {
          if (opts.path.contains('/chat/group/messages')) {
            return _okJson({
              'success': true,
              'messages': [
                {
                  'id': 701,
                  'body': '<p>Group hello</p>',
                  'date': '2026-12-15 10:00:00',
                  'author': {'id': 7, 'name': 'Administrator'},
                  'is_me': false,
                },
              ],
            });
          }
          return _okJson({'jsonrpc': '2.0', 'result': {}});
        });

        final notifier = GroupMessagesNotifier(
          GroupApiService(dioClient: client),
          discussService: OdooDiscussService(dioClient: client),
        );
        addTearDown(notifier.dispose);
        await notifier.loadMessages(20);

        OdooBusService.instance.processRawFrames([
          {
            'id': 9301,
            'message': {
              'type': 'message_reaction',
              'message_id': 701,
              'channel_id': 20,
              'partner_id': 7,
              'content': '🎉',
              'action': 'add',
            },
          },
          {
            'id': 9302,
            'message': {
              'type': 'message_reaction',
              'message_id': 701,
              'channel_id': 20,
              'partner_id': 8,
              'content': '🎉',
              'action': 'add',
            },
          },
          {
            'id': 9303,
            'message': {
              'type': 'message_reaction',
              'message_id': 701,
              'channel_id': 20,
              'partner_id': 7,
              'content': '🎉',
              'action': 'remove',
            },
          },
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        final msg = notifier.state.messages.first;
        expect(msg.effectiveReactions['🎉'], 1);
        expect(msg.reactionDetails['🎉']?.partnerIds, [8]);
      },
    );

    test(
      'receives real-time Odoo 18 MessageReactions (ADD/DELETE + partner_ids + composite id) via mail.record/insert without refresh',
      () async {
        final client = _mockDio((opts) {
          if (opts.path.contains('/chat/channel')) {
            return _okJson({
              'success': true,
              'channel': {
                'id': 4,
                'name': 'Administrator',
                'partner_id': 3,
                'messages': [
                  {
                    'id': 565,
                    'body': '<p>Hello live</p>',
                    'date': '2026-12-15 11:14:41',
                    'author': {'id': 7, 'name': 'bunny'},
                    'is_me': true,
                  },
                ],
              },
            });
          }
          return _okJson({'jsonrpc': '2.0', 'result': {}});
        });

        final notifier = ChatNotifier(
          ChatApiService(dioClient: client),
          discussService: OdooDiscussService(dioClient: client),
        );
        addTearDown(notifier.dispose);
        await notifier.createChannel(3);

        // 1. Odoo 18 Web Discuss reaction ADD via `MessageReactions` + `mail.message` ref
        OdooBusService.instance.processRawFrames([
          {
            'id': 9401,
            'message': {
              'type': 'mail.record/insert',
              'payload': {
                'res.partner': [
                  {'id': 3, 'name': 'Administrator'},
                ],
                'MessageReactions': [
                  {
                    'id': '565_❤️',
                    'content': '❤️',
                    'count': 1,
                    'message': 565,
                    'personas': [
                      [
                        'ADD',
                        [
                          {'id': 3, 'type': 'partner'},
                        ],
                      ],
                    ],
                  },
                ],
                'mail.message': [
                  {
                    'id': 565,
                    'reactions': [
                      [
                        'ADD',
                        [
                          {'content': '❤️', 'message': 565},
                        ],
                      ],
                    ],
                  },
                ],
              },
            },
          },
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        var msg = notifier.state.messages.first;
        // Must NOT double count from `mail.message` reference + `MessageReactions`
        expect(msg.effectiveReactions['❤️'], 1);
        expect(msg.reactionDetails['❤️']?.partnerIds, [3]);
        expect(msg.reactionDetails['❤️']?.partnerNames, ['Administrator']);

        // 2. Second user reacts same emoji using Odoo 18 `partner_ids` Store command
        OdooBusService.instance.processRawFrames([
          {
            'id': 9402,
            'message': {
              'type': 'mail.record/insert',
              'payload': {
                'res.partner': [
                  {'id': 7, 'name': 'bunny'},
                ],
                'MessageReactions': [
                  {
                    'id': '565_❤️',
                    'count': 2,
                    'partner_ids': [
                      ['ADD', [7]],
                    ],
                  },
                ],
              },
            },
          },
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        msg = notifier.state.messages.first;
        expect(msg.effectiveReactions['❤️'], 2);
        expect(msg.reactionDetails['❤️']?.partnerIds, containsAll([3, 7]));

        // 3. Partner 3 removes their reaction (count drops 2 -> 1)
        OdooBusService.instance.processRawFrames([
          {
            'id': 9403,
            'message': {
              'type': 'mail.record/insert',
              'payload': {
                'MessageReactions': [
                  {
                    'id': '565_❤️',
                    'content': '❤️',
                    'count': 1,
                    'message': 565,
                    'personas': [
                      [
                        'DELETE',
                        [
                          {'id': 3, 'type': 'partner'},
                        ],
                      ],
                    ],
                  },
                ],
              },
            },
          },
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        msg = notifier.state.messages.first;
        expect(msg.effectiveReactions['❤️'], 1);
        expect(msg.reactionDetails['❤️']?.partnerIds, [7]);

        // 4. Final removal via Odoo 18 `mail.message` reactions DELETE tuple -> removes pill completely
        OdooBusService.instance.processRawFrames([
          {
            'id': 9404,
            'message': {
              'type': 'mail.record/insert',
              'payload': {
                'mail.message': [
                  {
                    'id': 565,
                    'reactions': [
                      ['DELETE', ['565_❤️']],
                    ],
                  },
                ],
              },
            },
          },
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        msg = notifier.state.messages.first;
        expect(msg.effectiveReactions['❤️'], isNull);
        expect(msg.effectiveReactions, isEmpty);
      },
    );

    test(
      'partial partnerIds from /api/chat/channel still decrements cleanly when another user removes reaction',
      () {
        final msg = ChatMessageModel(
          id: 522,
          body: 'Test',
          date: '2026-12-15 11:00:00',
          author: MessageAuthor(id: 7, name: 'bunny'),
          reactions: const {'😏': 2},
          reactionDetails: const {
            '😏': MessageReactionDetail(
              emoji: '😏',
              count: 2,
              partnerIds: [7],
              partnerNames: ['bunny'],
            ),
          },
        );

        final updated = ReactionRepository.applyRealtimeReactionEvent(
          message: msg,
          event: const OdooReactionEvent(
            messageId: 522,
            channelId: 4,
            emoji: '😏',
            partnerId: 3,
            count: 1,
            isRemove: true,
          ),
        );

        expect(updated.effectiveReactions['😏'], 1);
        expect(updated.reactionDetails['😏']?.partnerIds, [7]);
      },
    );
  });
}
