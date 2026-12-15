import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../../../core/theme/app_colors.dart';
import '../../data/services/attachment_service.dart';
import '../../data/services/mp3_audio_converter.dart';
import '../../data/services/voice_service.dart';
import '../../domain/models/channel_model.dart';
import 'emoji_picker_widget.dart';
import 'media_viewer/media_preview_dialog.dart';

class ChatInput extends StatefulWidget {
  final TextEditingController controller;
  final VoidCallback onSend;
  final Function(MessageAttachment attachment, {String? caption})?
  onSendAttachment;
  final Function(List<MessageAttachment> attachments)? onSendMultipleAttachments;
  final ValueChanged<bool>? onTypingChanged;
  final bool enabled;
  final ChatMessageModel? replyingToMessage;
  final VoidCallback? onCancelReply;
  final ChatMessageModel? editingMessage;
  final VoidCallback? onCancelEdit;

  const ChatInput({
    super.key,
    required this.controller,
    required this.onSend,
    this.onSendAttachment,
    this.onSendMultipleAttachments,
    this.onTypingChanged,
    this.enabled = true,
    this.replyingToMessage,
    this.onCancelReply,
    this.editingMessage,
    this.onCancelEdit,
  });

  @override
  State<ChatInput> createState() => _ChatInputState();
}

class _ChatInputState extends State<ChatInput>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  bool _hasText = false;
  bool _showEmojiPicker = false;
  final FocusNode _focusNode = FocusNode();

  // Voice recording & pre-send preview state
  bool _isRecording = false;
  bool _isEncodingVoice = false;
  RecordedVoiceClip? _previewClip;
  int _recordSeconds = 0;
  Timer? _recordTimer;
  double _currentAmplitude = 0.1;
  StreamSubscription<double>? _ampSub;
  StreamSubscription<AudioPlaybackSnapshot>? _playbackSub;
  AudioPlaybackSnapshot _playbackSnap =
      AudioPlaybackCoordinator.instance.snapshot;

  String get _previewClipKey => 'voice_preview_${_previewClip?.filePath ?? ''}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _hasText = widget.controller.text.trim().isNotEmpty;
    widget.controller.addListener(_onTextChanged);
    _focusNode.addListener(() {
      if (_focusNode.hasFocus && _showEmojiPicker) {
        setState(() => _showEmojiPicker = false);
      }
    });
    _playbackSub = AudioPlaybackCoordinator.instance.stream.listen((snap) {
      if (mounted) setState(() => _playbackSnap = snap);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Handle interrupted recordings gracefully (e.g. incoming phone call or app switch)
    if (_isRecording &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.inactive)) {
      _stopRecordingToPreview();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onTextChanged);
    _recordTimer?.cancel();
    _ampSub?.cancel();
    _playbackSub?.cancel();
    if (_isRecording) {
      VoiceService.instance.cancelRecording();
    }
    if (_previewClip != null) {
      AudioPlaybackCoordinator.instance.stop();
    }
    _focusNode.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    final has = widget.controller.text.trim().isNotEmpty;
    widget.onTypingChanged?.call(has);
    if (has != _hasText) {
      setState(() => _hasText = has);
    }
  }

  void _toggleEmojiKeyboard() {
    if (_showEmojiPicker) {
      setState(() => _showEmojiPicker = false);
      _focusNode.requestFocus();
    } else {
      _focusNode.unfocus();
      setState(() => _showEmojiPicker = true);
    }
  }

  void _onEmojiSelected(String emoji) {
    final text = widget.controller.text;
    final selection = widget.controller.selection;
    final start = selection.start < 0 ? text.length : selection.start;
    final end = selection.end < 0 ? text.length : selection.end;
    final newText = text.replaceRange(start, end, emoji);
    widget.controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
  }

  /// Grapheme-cluster-safe backspace so multi-code-unit emojis (😀, 👨‍💻, ❤️) never corrupt.
  void _onEmojiBackspace() {
    final text = widget.controller.text;
    if (text.isEmpty) return;
    final selection = widget.controller.selection;
    final start = selection.start < 0 ? text.length : selection.start;
    final end = selection.end < 0 ? text.length : selection.end;

    if (start != end) {
      final newText = text.replaceRange(start, end, '');
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: start),
      );
      return;
    }

    if (start == 0) return;
    final before = text.substring(0, start);
    final after = text.substring(end);
    final updatedBefore = before.characters.skipLast(1).toString();
    widget.controller.value = TextEditingValue(
      text: '$updatedBefore$after',
      selection: TextSelection.collapsed(offset: updatedBefore.length),
    );
  }

  // ── Voice Recording & Preview Methods ────────────────────────────────────

  Future<void> _startRecording() async {
    final perm = await VoiceService.instance.startRecording();
    if (!mounted) return;

    if (perm == VoicePermissionResult.permanentlyDenied) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'Microphone permission is permanently denied. Enable it in Settings to send voice notes.',
          ),
          action: SnackBarAction(
            label: 'Settings',
            onPressed: openAppSettings,
          ),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }
    if (perm != VoicePermissionResult.granted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Microphone permission is required to record audio.'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    setState(() {
      _isRecording = true;
      _previewClip = null;
      _recordSeconds = 0;
    });

    _recordTimer?.cancel();
    _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _recordSeconds++);
    });

    _ampSub?.cancel();
    _ampSub = VoiceService.instance.onAmplitude.listen((amp) {
      if (mounted) setState(() => _currentAmplitude = amp);
    });
  }

  Future<void> _stopRecordingToPreview() async {
    if (!_isRecording) return;
    _recordTimer?.cancel();
    _ampSub?.cancel();
    setState(() {
      _isRecording = false;
      _isEncodingVoice = true;
      _recordSeconds = 0;
    });
    try {
      final clip = await VoiceService.instance.stopRecordingForPreview();
      if (!mounted) return;
      setState(() {
        _isEncodingVoice = false;
        _previewClip = clip;
      });
      if (clip == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Recording too short (hold at least 1 second).'),
          ),
        );
      }
    } on Mp3ConversionException catch (e) {
      if (!mounted) return;
      setState(() {
        _isEncodingVoice = false;
        _previewClip = null;
      });
      _showErrorSnack('Could not encode MP3 voice message: ${e.message}');
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isEncodingVoice = false;
        _previewClip = null;
      });
      _showErrorSnack('Failed to prepare MP3 voice message. Please try again.');
    }
  }

  Future<void> _finishRecordingAndSendDirectly() async {
    if (!_isRecording) return;
    _recordTimer?.cancel();
    _ampSub?.cancel();
    setState(() {
      _isRecording = false;
      _isEncodingVoice = true;
      _previewClip = null;
      _recordSeconds = 0;
    });
    try {
      final clip = await VoiceService.instance.stopRecordingForPreview();
      if (!mounted) return;
      setState(() => _isEncodingVoice = false);
      if (clip != null) {
        widget.onSendAttachment?.call(clip.attachment);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Recording too short (hold at least 1 second).'),
          ),
        );
      }
    } on Mp3ConversionException catch (e) {
      if (!mounted) return;
      setState(() => _isEncodingVoice = false);
      _showErrorSnack('Could not encode MP3 voice message: ${e.message}');
    } catch (_) {
      if (!mounted) return;
      setState(() => _isEncodingVoice = false);
      _showErrorSnack('Failed to encode MP3 voice message. Please try again.');
    }
  }

  Future<void> _discardRecordingOrPreview() async {
    _recordTimer?.cancel();
    _ampSub?.cancel();
    await AudioPlaybackCoordinator.instance.stop();
    await VoiceService.instance.cancelRecording(
      previewPath: _previewClip?.filePath,
    );
    if (!mounted) return;
    setState(() {
      _isRecording = false;
      _previewClip = null;
      _recordSeconds = 0;
    });
  }

  void _sendPreviewedVoiceNote() {
    final clip = _previewClip;
    if (clip == null) return;
    AudioPlaybackCoordinator.instance.stop();
    setState(() => _previewClip = null);
    widget.onSendAttachment?.call(clip.attachment);
  }

  // ── Attachment Pickers ───────────────────────────────────────────────────

  void _showErrorSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: AppColors.error),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    final res = await AttachmentService.instance.pickImageWithResult(
      source: source,
    );
    if (res.hasError) {
      _showErrorSnack(res.error!);
      return;
    }
    final attachment = res.firstOrNull;
    if (attachment == null || !mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaPreviewDialog(
          attachment: attachment,
          onSend: (caption, att) {
            widget.onSendAttachment?.call(att, caption: caption);
          },
        ),
      ),
    );
  }

  Future<void> _pickMultipleImages() async {
    final res = await AttachmentService.instance.pickMultipleImagesWithResult();
    if (res.hasError) _showErrorSnack(res.error!);
    if (res.attachments.isEmpty || !mounted) return;

    if (res.attachments.length == 1) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => MediaPreviewDialog(
            attachment: res.attachments.first,
            onSend: (caption, att) {
              widget.onSendAttachment?.call(att, caption: caption);
            },
          ),
        ),
      );
      return;
    }

    if (widget.onSendMultipleAttachments != null) {
      widget.onSendMultipleAttachments!(res.attachments);
    } else {
      for (final att in res.attachments) {
        widget.onSendAttachment?.call(att);
      }
    }
  }

  Future<void> _pickVideo(ImageSource source) async {
    final res = await AttachmentService.instance.pickVideoWithResult(
      source: source,
    );
    if (res.hasError) {
      _showErrorSnack(res.error!);
      return;
    }
    final attachment = res.firstOrNull;
    if (attachment == null || !mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaPreviewDialog(
          attachment: attachment,
          onSend: (caption, att) {
            widget.onSendAttachment?.call(att, caption: caption);
          },
        ),
      ),
    );
  }

  Future<void> _pickDocument() async {
    final res = await AttachmentService.instance.pickDocumentWithResult();
    if (res.hasError) {
      _showErrorSnack(res.error!);
      return;
    }
    final attachment = res.firstOrNull;
    if (attachment == null || !mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaPreviewDialog(
          attachment: attachment,
          onSend: (caption, att) {
            widget.onSendAttachment?.call(att, caption: caption);
          },
        ),
      ),
    );
  }

  void _showAttachmentMenu() {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 18),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.darkBorder
                        : AppColors.lightBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Wrap(
                  spacing: 18,
                  runSpacing: 16,
                  alignment: WrapAlignment.spaceEvenly,
                  children: [
                    _buildAttachmentItem(
                      icon: Icons.photo_library_rounded,
                      color: AppColors.primary,
                      label: 'Gallery',
                      onTap: () {
                        Navigator.pop(ctx);
                        _pickMultipleImages();
                      },
                      isDark: isDark,
                    ),
                    _buildAttachmentItem(
                      icon: Icons.camera_alt_rounded,
                      color: AppColors.accentTeal,
                      label: 'Camera',
                      onTap: () {
                        Navigator.pop(ctx);
                        _pickImage(ImageSource.camera);
                      },
                      isDark: isDark,
                    ),
                    _buildAttachmentItem(
                      icon: Icons.video_library_rounded,
                      color: const Color(0xFF8B5CF6),
                      label: 'Video',
                      onTap: () {
                        Navigator.pop(ctx);
                        _pickVideo(ImageSource.gallery);
                      },
                      isDark: isDark,
                    ),
                    _buildAttachmentItem(
                      icon: Icons.videocam_rounded,
                      color: const Color(0xFFEC4899),
                      label: 'Record Video',
                      onTap: () {
                        Navigator.pop(ctx);
                        _pickVideo(ImageSource.camera);
                      },
                      isDark: isDark,
                    ),
                    _buildAttachmentItem(
                      icon: Icons.insert_drive_file_rounded,
                      color: AppColors.accentOrange,
                      label: 'Document',
                      onTap: () {
                        Navigator.pop(ctx);
                        _pickDocument();
                      },
                      isDark: isDark,
                    ),
                    _buildAttachmentItem(
                      icon: Icons.mic_rounded,
                      color: AppColors.online,
                      label: 'Voice Note',
                      onTap: () {
                        Navigator.pop(ctx);
                        _startRecording();
                      },
                      isDark: isDark,
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAttachmentItem({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
    required bool isDark,
  }) {
    return SizedBox(
      width: 82,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, color: color, size: 26),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isDark
                      ? AppColors.darkTextPrimary
                      : AppColors.lightTextPrimary,
                ),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Reply / Edit Context Banners ─────────────────────────────────────────

  Widget _buildContextBanner(bool isDark) {
    if (widget.editingMessage != null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: isDark
              ? AppColors.darkSurfaceElevated
              : AppColors.lightSurfaceElevated,
          border: Border(
            top: BorderSide(
              color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
            ),
            left: const BorderSide(color: AppColors.accentTeal, width: 4),
          ),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.edit_rounded,
              size: 16,
              color: AppColors.accentTeal,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Editing message',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: AppColors.accentTeal,
                    ),
                  ),
                  Text(
                    widget.editingMessage!.cleanBody,
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark
                          ? AppColors.darkTextSecondary
                          : AppColors.lightTextSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded, size: 18),
              onPressed: widget.onCancelEdit,
            ),
          ],
        ),
      );
    }

    if (widget.replyingToMessage == null) return const SizedBox.shrink();

    final clean = widget.replyingToMessage!.cleanBody;
    final snippet = clean.isNotEmpty
        ? clean
        : (widget.replyingToMessage!.attachments.isNotEmpty
              ? ChatMessageModel.describeAttachmentPreview(
                  widget.replyingToMessage!.attachments.first,
                )
              : 'Attachment');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: isDark
            ? AppColors.darkSurfaceElevated
            : AppColors.lightSurfaceElevated,
        border: Border(
          top: BorderSide(
            color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
          ),
          left: const BorderSide(color: AppColors.primary, width: 4),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.replyingToMessage!.author.name,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  snippet,
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.lightTextSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 18),
            color: isDark
                ? AppColors.darkTextSecondary
                : AppColors.lightTextSecondary,
            onPressed: widget.onCancelReply,
          ),
        ],
      ),
    );
  }

  // ── Active Recording UI ──────────────────────────────────────────────────

  Widget _buildRecordingBar(bool isDark) {
    final minutes = (_recordSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (_recordSeconds % 60).toString().padLeft(2, '0');

    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: const BoxDecoration(
            color: Colors.redAccent,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '$minutes:$seconds',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: isDark ? Colors.white : Colors.black87,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: SizedBox(
            height: 20,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: List.generate(14, (i) {
                final barH = (16.0 * _currentAmplitude * ((i % 3) + 1) / 3.0)
                    .clamp(4.0, 20.0);
                return Container(
                  width: 3,
                  height: barH,
                  decoration: BoxDecoration(
                    color: AppColors.primary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                );
              }),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          icon: const Icon(
            Icons.delete_outline_rounded,
            color: Colors.redAccent,
          ),
          tooltip: 'Discard recording',
          onPressed: _discardRecordingOrPreview,
        ),
        IconButton(
          icon: const Icon(Icons.stop_circle_outlined, color: AppColors.primary),
          tooltip: 'Stop and preview',
          onPressed: _stopRecordingToPreview,
        ),
        FloatingActionButton.small(
          heroTag: 'send_voice_note_btn',
          backgroundColor: AppColors.primary,
          onPressed: _finishRecordingAndSendDirectly,
          child: const Icon(Icons.send_rounded, color: Colors.white, size: 18),
        ),
      ],
    );
  }

  // ── Pre-Send Voice Preview Bar ───────────────────────────────────────────

  Widget _buildVoicePreviewBar(bool isDark) {
    final clip = _previewClip!;
    final isPlaying =
        _playbackSnap.activeKey == _previewClipKey &&
        _playbackSnap.playerState == PlayerState.playing;
    final dur = clip.duration;
    final durText =
        '${dur.inMinutes.remainder(60).toString().padLeft(2, '0')}:${dur.inSeconds.remainder(60).toString().padLeft(2, '0')}';

    return Row(
      children: [
        IconButton(
          icon: const Icon(Icons.delete_outline_rounded, color: AppColors.error),
          tooltip: 'Discard voice note',
          onPressed: _discardRecordingOrPreview,
        ),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.darkSurfaceElevated
                  : AppColors.lightSurfaceElevated,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => AudioPlaybackCoordinator.instance.togglePlayPause(
                    key: _previewClipKey,
                    attachment: clip.attachment,
                  ),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: const BoxDecoration(
                      color: AppColors.primary,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        isPlaying ? 'Playing preview...' : 'Voice note ready',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? AppColors.darkTextPrimary
                              : AppColors.lightTextPrimary,
                        ),
                      ),
                      Text(
                        '$durText • MP3 • ${clip.attachment.formattedSize}',
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark
                              ? AppColors.darkTextSecondary
                              : AppColors.lightTextSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        FloatingActionButton.small(
          heroTag: 'send_voice_preview_btn',
          backgroundColor: AppColors.primary,
          onPressed: _sendPreviewedVoiceNote,
          child: const Icon(Icons.send_rounded, color: Colors.white, size: 18),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildContextBanner(isDark),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
            border: Border(
              top: BorderSide(
                color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
              ),
            ),
          ),
          child: SafeArea(
            top: false,
            child: _isRecording
                ? _buildRecordingBar(isDark)
                : _isEncodingVoice
                ? Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.primary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Encoding MP3 voice message...',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? AppColors.darkTextPrimary
                                : AppColors.lightTextPrimary,
                          ),
                        ),
                      ],
                    ),
                  )
                : _previewClip != null
                ? _buildVoicePreviewBar(isDark)
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      IconButton(
                        icon: Icon(
                          _showEmojiPicker
                              ? Icons.keyboard_rounded
                              : Icons.emoji_emotions_outlined,
                          color: isDark
                              ? AppColors.darkTextSecondary
                              : AppColors.lightTextSecondary,
                        ),
                        tooltip: 'Emoji',
                        onPressed: widget.enabled ? _toggleEmojiKeyboard : null,
                      ),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkSurfaceElevated
                                : AppColors.lightSurfaceElevated,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: isDark
                                  ? AppColors.darkBorder
                                  : AppColors.lightBorder,
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: widget.controller,
                                  focusNode: _focusNode,
                                  enabled: widget.enabled,
                                  keyboardType: TextInputType.multiline,
                                  textInputAction: TextInputAction.newline,
                                  decoration: InputDecoration(
                                    hintText: widget.editingMessage != null
                                        ? 'Edit message...'
                                        : 'Message...',
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    filled: false,
                                    hintStyle: TextStyle(
                                      color: isDark
                                          ? AppColors.darkTextSecondary
                                          : AppColors.lightTextSecondary,
                                      fontSize: 15,
                                    ),
                                    contentPadding: const EdgeInsets.symmetric(
                                      vertical: 10,
                                    ),
                                    isDense: true,
                                  ),
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: isDark
                                        ? AppColors.darkTextPrimary
                                        : AppColors.lightTextPrimary,
                                  ),
                                  maxLines: 5,
                                  minLines: 1,
                                  textCapitalization:
                                      TextCapitalization.sentences,
                                ),
                              ),
                              if (widget.editingMessage == null) ...[
                                IconButton(
                                  icon: const Icon(Icons.attach_file_rounded),
                                  tooltip: 'Attach file',
                                  color: isDark
                                      ? AppColors.darkTextSecondary
                                      : AppColors.lightTextSecondary,
                                  onPressed: widget.enabled
                                      ? _showAttachmentMenu
                                      : null,
                                ),
                                if (!_hasText)
                                  IconButton(
                                    icon: const Icon(Icons.camera_alt_outlined),
                                    tooltip: 'Camera',
                                    color: isDark
                                        ? AppColors.darkTextSecondary
                                        : AppColors.lightTextSecondary,
                                    onPressed: widget.enabled
                                        ? () => _pickImage(ImageSource.camera)
                                        : null,
                                  ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (_hasText || widget.editingMessage != null)
                        GestureDetector(
                          onTap: (widget.enabled && _hasText)
                              ? widget.onSend
                              : null,
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: _hasText
                                  ? AppColors.buttonGradient
                                  : null,
                              color: _hasText ? null : AppColors.grey,
                            ),
                            child: Icon(
                              widget.editingMessage != null
                                  ? Icons.check_rounded
                                  : Icons.send_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                        )
                      else
                        GestureDetector(
                          onTap: widget.enabled ? _startRecording : null,
                          onLongPress: widget.enabled ? _startRecording : null,
                          onLongPressEnd: (_) {
                            if (_isRecording) _stopRecordingToPreview();
                          },
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: isDark
                                  ? AppColors.darkSurfaceElevated
                                  : AppColors.lightSurfaceElevated,
                              border: Border.all(
                                color: isDark
                                    ? AppColors.darkBorder
                                    : AppColors.lightBorder,
                              ),
                            ),
                            child: const Icon(
                              Icons.mic_rounded,
                              color: AppColors.primary,
                              size: 22,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
        if (_showEmojiPicker)
          EmojiPickerWidget(
            onEmojiSelected: _onEmojiSelected,
            onBackspace: _onEmojiBackspace,
          ),
      ],
    );
  }
}
