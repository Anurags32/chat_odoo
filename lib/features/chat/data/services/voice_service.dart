import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import '../../domain/models/channel_model.dart';
import 'attachment_service.dart';

enum VoicePermissionResult { granted, denied, permanentlyDenied }

class RecordedVoiceClip {
  final String filePath;
  final Duration duration;
  final MessageAttachment attachment;

  const RecordedVoiceClip({
    required this.filePath,
    required this.duration,
    required this.attachment,
  });
}

/// Snapshot of the single active audio player across all chat bubbles & voice previews.
class AudioPlaybackSnapshot {
  final String? activeKey;
  final PlayerState playerState;
  final Duration position;
  final Duration duration;
  final double speed;
  final bool isLoading;
  final String? error;

  const AudioPlaybackSnapshot({
    this.activeKey,
    this.playerState = PlayerState.stopped,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.speed = 1.0,
    this.isLoading = false,
    this.error,
  });

  AudioPlaybackSnapshot copyWith({
    String? activeKey,
    bool clearActiveKey = false,
    PlayerState? playerState,
    Duration? position,
    Duration? duration,
    double? speed,
    bool? isLoading,
    String? error,
  }) {
    return AudioPlaybackSnapshot(
      activeKey: clearActiveKey ? null : (activeKey ?? this.activeKey),
      playerState: playerState ?? this.playerState,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      speed: speed ?? this.speed,
      isLoading: isLoading ?? this.isLoading,
      error: error,
    );
  }
}

/// Coordinates a single active [AudioPlayer] across all voice bubbles so two
/// voice messages never play simultaneously, pause/resume preserves position,
/// and Odoo authenticated attachments download cleanly before playback.
class AudioPlaybackCoordinator {
  AudioPlaybackCoordinator._() {
    _player.onPlayerStateChanged.listen((s) {
      _emit(_snapshot.copyWith(playerState: s, isLoading: false));
    });
    _player.onPositionChanged.listen((pos) {
      _emit(_snapshot.copyWith(position: pos));
    });
    _player.onDurationChanged.listen((dur) {
      _emit(_snapshot.copyWith(duration: dur));
    });
    _player.onPlayerComplete.listen((_) {
      _emit(
        _snapshot.copyWith(
          playerState: PlayerState.completed,
          position: Duration.zero,
        ),
      );
    });
  }

  static final AudioPlaybackCoordinator instance = AudioPlaybackCoordinator._();

  final AudioPlayer _player = AudioPlayer();
  final _controller = StreamController<AudioPlaybackSnapshot>.broadcast();
  AudioPlaybackSnapshot _snapshot = const AudioPlaybackSnapshot();

  AudioPlaybackSnapshot get snapshot => _snapshot;
  Stream<AudioPlaybackSnapshot> get stream => _controller.stream;

  void _emit(AudioPlaybackSnapshot next) {
    _snapshot = next;
    if (!_controller.isClosed) _controller.add(next);
  }

  /// Play, pause, or resume a voice attachment identified by [key].
  Future<void> togglePlayPause({
    required String key,
    required MessageAttachment attachment,
  }) async {
    // 1. Toggle pause/resume on the currently loaded clip (preserves position!)
    if (_snapshot.activeKey == key) {
      if (_snapshot.playerState == PlayerState.playing) {
        await _player.pause();
        return;
      }
      if (_snapshot.playerState == PlayerState.paused) {
        await _player.resume();
        return;
      }
      if (_snapshot.playerState == PlayerState.completed) {
        await _player.seek(Duration.zero);
        await _player.resume();
        return;
      }
    }

    // 2. Switch to a new voice clip
    await _player.stop();
    _emit(
      AudioPlaybackSnapshot(
        activeKey: key,
        playerState: PlayerState.stopped,
        speed: _snapshot.speed,
        isLoading: true,
      ),
    );

    try {
      // Resolve audio to a local file (supports localPath, inline base64, AND Odoo authenticated `/web/content/<id>`)
      final dl = await AttachmentService.instance.downloadAttachment(attachment);
      if (!dl.success || dl.filePath == null) {
        _emit(
          _snapshot.copyWith(
            isLoading: false,
            error: dl.error ?? 'Unable to load audio message.',
          ),
        );
        return;
      }

      await _player.play(DeviceFileSource(dl.filePath!));
      await _player.setPlaybackRate(_snapshot.speed);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AudioPlaybackCoordinator] Playback error: $e');
      }
      _emit(
        _snapshot.copyWith(
          isLoading: false,
          error: 'Could not play audio file.',
        ),
      );
    }
  }

  Future<void> seek(String key, Duration target) async {
    if (_snapshot.activeKey != key) return;
    await _player.seek(target);
    _emit(_snapshot.copyWith(position: target));
  }

  Future<void> setSpeed(double nextSpeed) async {
    _emit(_snapshot.copyWith(speed: nextSpeed));
    if (_snapshot.playerState == PlayerState.playing ||
        _snapshot.playerState == PlayerState.paused) {
      await _player.setPlaybackRate(nextSpeed);
    }
  }

  Future<void> stop() async {
    await _player.stop();
    _emit(const AudioPlaybackSnapshot());
  }
}

class VoiceService {
  VoiceService._();
  static final VoiceService instance = VoiceService._();

  final AudioRecorder _audioRecorder = AudioRecorder();

  String? _currentRecordingPath;
  DateTime? _recordingStartTime;
  StreamSubscription<Amplitude>? _amplitudeSubscription;

  final _amplitudeController = StreamController<double>.broadcast();
  Stream<double> get onAmplitude => _amplitudeController.stream;

  bool _isRecording = false;
  bool get isRecording => _isRecording;

  /// Request microphone permission and distinguish permanent denial for Settings prompt.
  Future<VoicePermissionResult> requestPermissionDetailed() async {
    var status = await Permission.microphone.status;
    if (status.isGranted) return VoicePermissionResult.granted;
    status = await Permission.microphone.request();
    if (status.isGranted) return VoicePermissionResult.granted;
    if (status.isPermanentlyDenied || status.isRestricted) {
      return VoicePermissionResult.permanentlyDenied;
    }
    return VoicePermissionResult.denied;
  }

  Future<bool> checkPermission() async {
    return (await requestPermissionDetailed()) == VoicePermissionResult.granted;
  }

  /// Start recording a voice message (stops any active playback first).
  Future<VoicePermissionResult> startRecording() async {
    try {
      final perm = await requestPermissionDetailed();
      if (perm != VoicePermissionResult.granted) return perm;

      await AudioPlaybackCoordinator.instance.stop();

      final tempDir = await getTemporaryDirectory();
      _currentRecordingPath =
          '${tempDir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';

      const config = RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 128000,
        sampleRate: 44100,
      );

      await _audioRecorder.start(config, path: _currentRecordingPath!);
      _isRecording = true;
      _recordingStartTime = DateTime.now();

      _amplitudeSubscription?.cancel();
      _amplitudeSubscription = _audioRecorder
          .onAmplitudeChanged(const Duration(milliseconds: 100))
          .listen((amp) {
            final normalized = (amp.current + 60) / 60;
            final clamped = normalized.clamp(0.05, 1.0);
            _amplitudeController.add(clamped);
          });

      return VoicePermissionResult.granted;
    } catch (e) {
      if (kDebugMode) debugPrint('[VoiceService] startRecording error: $e');
      _isRecording = false;
      return VoicePermissionResult.denied;
    }
  }

  /// Stop recording and return a [RecordedVoiceClip] suitable for previewing before sending.
  Future<RecordedVoiceClip?> stopRecordingForPreview() async {
    if (!_isRecording) return null;
    try {
      _amplitudeSubscription?.cancel();
      final path = await _audioRecorder.stop();
      _isRecording = false;

      if (path == null) return null;
      final file = File(path);
      if (!await file.exists()) return null;

      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;

      final duration = _recordingStartTime != null
          ? DateTime.now().difference(_recordingStartTime!)
          : Duration.zero;

      if (duration.inMilliseconds < 800) {
        await file.delete();
        return null;
      }

      final filename = 'voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      final attachment = MessageAttachment(
        filename: filename,
        mimetype: 'audio/m4a',
        data: base64Encode(bytes),
        localPath: path,
        fileSize: bytes.length,
      );

      return RecordedVoiceClip(
        filePath: path,
        duration: duration,
        attachment: attachment,
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[VoiceService] stopRecording error: $e');
      _isRecording = false;
      return null;
    }
  }

  Future<MessageAttachment?> stopRecording() async {
    final clip = await stopRecordingForPreview();
    return clip?.attachment;
  }

  /// Cancel and discard the active recording or a previewed clip file.
  Future<void> cancelRecording({String? previewPath}) async {
    try {
      _amplitudeSubscription?.cancel();
      if (_isRecording) {
        _isRecording = false;
        await _audioRecorder.cancel();
      }
      final pathToRemove = previewPath ?? _currentRecordingPath;
      if (pathToRemove != null) {
        final file = File(pathToRemove);
        if (await file.exists()) {
          await file.delete();
        }
      }
      _currentRecordingPath = null;
    } catch (e) {
      if (kDebugMode) debugPrint('[VoiceService] cancelRecording error: $e');
    }
  }

  void dispose() {
    _amplitudeSubscription?.cancel();
    _amplitudeController.close();
    _audioRecorder.dispose();
  }
}
