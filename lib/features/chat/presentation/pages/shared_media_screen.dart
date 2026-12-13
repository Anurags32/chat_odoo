import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/date_time_utils.dart';
import '../../domain/models/channel_model.dart';
import '../widgets/media_viewer/document_bubble_widget.dart';
import '../widgets/media_viewer/image_bubble_widget.dart';
import '../widgets/media_viewer/video_bubble_widget.dart';
import '../widgets/media_viewer/voice_note_bubble_widget.dart';

/// Shared Media, Documents, Voice Notes & Starred Messages gallery for any conversation.
class SharedMediaScreen extends StatelessWidget {
  final String title;
  final List<ChatMessageModel> messages;

  const SharedMediaScreen({
    super.key,
    required this.title,
    required this.messages,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final mediaItems = <MessageAttachment>[];
    final docItems = <MessageAttachment>[];
    final audioItems = <MessageAttachment>[];
    final starredMsgs = <ChatMessageModel>[];

    for (final m in messages.reversed) {
      if (m.isDeleted) continue;
      if (m.isStarred) starredMsgs.add(m);
      for (final a in m.attachments) {
        if (a.isImage || a.isVideo) {
          mediaItems.add(a);
        } else if (a.isAudio) {
          audioItems.add(a);
        } else {
          docItems.add(a);
        }
      }
    }

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        backgroundColor: isDark ? AppColors.darkBg : AppColors.lightBg,
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Shared Media & Docs', style: TextStyle(fontSize: 17)),
              Text(
                title,
                style: TextStyle(
                  fontSize: 12,
                  color: isDark
                      ? AppColors.darkTextSecondary
                      : AppColors.lightTextSecondary,
                ),
              ),
            ],
          ),
          bottom: TabBar(
            indicatorColor: AppColors.primary,
            labelColor: AppColors.primary,
            unselectedLabelColor: isDark
                ? AppColors.darkTextSecondary
                : AppColors.lightTextSecondary,
            tabs: [
              Tab(text: 'Media (${mediaItems.length})'),
              Tab(text: 'Docs (${docItems.length})'),
              Tab(text: 'Audio (${audioItems.length})'),
              Tab(text: 'Starred (${starredMsgs.length})'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildMediaGrid(mediaItems),
            _buildDocumentsList(docItems),
            _buildAudioList(audioItems),
            _buildStarredList(starredMsgs, isDark),
          ],
        ),
      ),
    );
  }

  Widget _buildMediaGrid(List<MessageAttachment> items) {
    if (items.isEmpty) {
      return _emptyPlaceholder(Icons.photo_library_outlined, 'No shared photos or videos');
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = (constraints.maxWidth / 130).floor().clamp(2, 5);
        return GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
          ),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final att = items[index];
            return att.isImage
                ? ImageBubbleWidget(attachment: att, isMe: false)
                : VideoBubbleWidget(attachment: att, isMe: false);
          },
        );
      },
    );
  }

  Widget _buildDocumentsList(List<MessageAttachment> items) {
    if (items.isEmpty) {
      return _emptyPlaceholder(Icons.description_outlined, 'No shared documents');
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, index) => Align(
        alignment: Alignment.centerLeft,
        child: DocumentBubbleWidget(attachment: items[index], isMe: false),
      ),
    );
  }

  Widget _buildAudioList(List<MessageAttachment> items) {
    if (items.isEmpty) {
      return _emptyPlaceholder(Icons.mic_none_rounded, 'No shared voice messages');
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, index) => Align(
        alignment: Alignment.centerLeft,
        child: VoiceNoteBubbleWidget(attachment: items[index], isMe: false),
      ),
    );
  }

  Widget _buildStarredList(List<ChatMessageModel> items, bool isDark) {
    if (items.isEmpty) {
      return _emptyPlaceholder(Icons.star_outline_rounded, 'No starred messages');
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final m = items[index];
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    m.author.name,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                      fontSize: 13,
                    ),
                  ),
                  Text(
                    DateTimeUtils.formatMessageTime(m.date),
                    style: const TextStyle(fontSize: 11, color: AppColors.grey),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                m.cleanBody.isNotEmpty
                    ? m.cleanBody
                    : (m.attachments.isNotEmpty
                          ? '📎 ${m.attachments.first.filename}'
                          : ''),
                style: TextStyle(
                  fontSize: 14,
                  color: isDark
                      ? AppColors.darkTextPrimary
                      : AppColors.lightTextPrimary,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _emptyPlaceholder(IconData icon, String label) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 52, color: AppColors.grey.withValues(alpha: 0.6)),
          const SizedBox(height: 12),
          Text(label, style: const TextStyle(color: AppColors.grey)),
        ],
      ),
    );
  }
}
