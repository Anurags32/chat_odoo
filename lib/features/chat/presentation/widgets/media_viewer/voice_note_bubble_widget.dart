import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:nspl_odoo/core/theme/app_colors.dart';
import 'package:nspl_odoo/features/chat/data/services/voice_service.dart';
import 'package:nspl_odoo/features/chat/domain/models/channel_model.dart';

/// WhatsApp-style voice note player backed by [AudioPlaybackCoordinator]:
/// - Guarantees only one voice note plays at a time
/// - Properly resumes from paused position (never restarts from 00:00)
/// - Supports tapping waveform to seek & speed toggling (1x, 1.5x, 2x)
/// - Supports inline base64, local files, AND Odoo authenticated `/web/content/<id>`
class VoiceNoteBubbleWidget extends StatefulWidget {
  final MessageAttachment attachment;
  final bool isMe;

  const VoiceNoteBubbleWidget({
    super.key,
    required this.attachment,
    required this.isMe,
  });

  @override
  State<VoiceNoteBubbleWidget> createState() => _VoiceNoteBubbleWidgetState();
}

class _VoiceNoteBubbleWidgetState extends State<VoiceNoteBubbleWidget> {
  StreamSubscription<AudioPlaybackSnapshot>? _sub;
  AudioPlaybackSnapshot _snapshot = AudioPlaybackCoordinator.instance.snapshot;

  static const List<double> _barHeights = [
    8, 14, 18, 10, 16, 22, 12, 18, 20, 14, 16, 22,
    18, 12, 16, 20, 14, 10, 18, 16, 12, 14, 18, 8,
  ];

  String get _clipKey =>
      'voice_${widget.attachment.id ?? widget.attachment.filename}_${widget.attachment.hashCode}';

  @override
  void initState() {
    super.initState();
    _sub = AudioPlaybackCoordinator.instance.stream.listen((snap) {
      if (mounted) {
        setState(() => _snapshot = snap);
        if (snap.activeKey == _clipKey && snap.error != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(snap.error!),
              backgroundColor: AppColors.error,
            ),
          );
        }
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _togglePlayPause() async {
    await AudioPlaybackCoordinator.instance.togglePlayPause(
      key: _clipKey,
      attachment: widget.attachment,
    );
  }

  void _cycleSpeed() {
    final current = _snapshot.speed;
    final next = current == 1.0 ? 1.5 : (current == 1.5 ? 2.0 : 1.0);
    AudioPlaybackCoordinator.instance.setSpeed(next);
  }

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isThisActive = _snapshot.activeKey == _clipKey;
    final isPlaying =
        isThisActive && _snapshot.playerState == PlayerState.playing;
    final isLoading = isThisActive && _snapshot.isLoading;
    final position = isThisActive ? _snapshot.position : Duration.zero;
    final duration = isThisActive ? _snapshot.duration : Duration.zero;

    final progressRatio = duration.inMilliseconds > 0
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: widget.isMe
            ? Colors.white.withValues(alpha: 0.14)
            : (isDark
                  ? AppColors.darkSurfaceElevated
                  : AppColors.lightSurfaceElevated),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          // Play / Pause / Loading Circle
          GestureDetector(
            onTap: isLoading ? null : _togglePlayPause,
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: widget.isMe ? Colors.white : AppColors.primary,
                shape: BoxShape.circle,
              ),
              child: isLoading
                  ? Padding(
                      padding: const EdgeInsets.all(10),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: widget.isMe ? AppColors.primary : Colors.white,
                      ),
                    )
                  : Icon(
                      isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: widget.isMe ? AppColors.primary : Colors.white,
                      size: 22,
                    ),
            ),
          ),
          const SizedBox(width: 8),

          // Seekable Waveform & Time
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (details) {
                        if (!isThisActive || duration.inMilliseconds <= 0) {
                          return;
                        }
                        final ratio =
                            (details.localPosition.dx / constraints.maxWidth)
                                .clamp(0.0, 1.0);
                        final target = Duration(
                          milliseconds:
                              (duration.inMilliseconds * ratio).round(),
                        );
                        AudioPlaybackCoordinator.instance.seek(
                          _clipKey,
                          target,
                        );
                      },
                      child: SizedBox(
                        height: 24,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: List.generate(_barHeights.length, (index) {
                            final barProgress = index / _barHeights.length;
                            final isFilled = barProgress <= progressRatio;
                            return Container(
                              width: 3,
                              height: _barHeights[index],
                              decoration: BoxDecoration(
                                color: isFilled
                                    ? (widget.isMe
                                          ? Colors.white
                                          : AppColors.primary)
                                    : (widget.isMe
                                          ? Colors.white.withValues(alpha: 0.35)
                                          : (isDark
                                                ? Colors.white24
                                                : Colors.black12)),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            );
                          }),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      position.inMilliseconds > 0
                          ? _formatDuration(position)
                          : (duration.inMilliseconds > 0
                                ? _formatDuration(duration)
                                : '00:00'),
                      style: TextStyle(
                        fontSize: 10,
                        color: widget.isMe
                            ? Colors.white70
                            : (isDark
                                  ? AppColors.darkTextSecondary
                                  : AppColors.lightTextSecondary),
                      ),
                    ),
                    if (widget.attachment.formattedSize.isNotEmpty)
                      Text(
                        widget.attachment.formattedSize,
                        style: TextStyle(
                          fontSize: 10,
                          color: widget.isMe
                              ? Colors.white54
                              : (isDark
                                    ? AppColors.darkTextSecondary
                                    : AppColors.lightTextSecondary),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),

          // Playback Speed Chip
          GestureDetector(
            onTap: _cycleSpeed,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: widget.isMe
                    ? Colors.white.withValues(alpha: 0.2)
                    : (isDark ? Colors.white12 : Colors.black12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '${_snapshot.speed}x',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: widget.isMe
                      ? Colors.white
                      : (isDark
                            ? AppColors.darkTextPrimary
                            : AppColors.lightTextPrimary),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
