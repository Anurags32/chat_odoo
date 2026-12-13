import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';

class _EmojiEntry {
  final String emoji;
  final String keywords;
  const _EmojiEntry(this.emoji, this.keywords);
}

class EmojiPickerWidget extends StatefulWidget {
  final Function(String emoji) onEmojiSelected;
  final VoidCallback? onBackspace;

  const EmojiPickerWidget({
    super.key,
    required this.onEmojiSelected,
    this.onBackspace,
  });

  @override
  State<EmojiPickerWidget> createState() => _EmojiPickerWidgetState();
}

class _EmojiPickerWidgetState extends State<EmojiPickerWidget>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  static const List<_EmojiEntry> _smileys = [
    _EmojiEntry('😀', 'grin smile happy face'),
    _EmojiEntry('😃', 'smile happy grin joy'),
    _EmojiEntry('😄', 'laugh happy smile'),
    _EmojiEntry('😁', 'grin teeth happy'),
    _EmojiEntry('😆', 'laugh xd funny'),
    _EmojiEntry('😅', 'sweat nervous laugh'),
    _EmojiEntry('😂', 'joy tears laugh funny lol'),
    _EmojiEntry('🤣', 'rofl laugh funny lol'),
    _EmojiEntry('😊', 'blush smile warm happy'),
    _EmojiEntry('😇', 'angel halo innocent'),
    _EmojiEntry('🙂', 'smile slight ok'),
    _EmojiEntry('😉', 'wink flirt'),
    _EmojiEntry('😌', 'relieved calm'),
    _EmojiEntry('😍', 'love heart eyes crush'),
    _EmojiEntry('🥰', 'love hearts adore'),
    _EmojiEntry('😘', 'kiss love'),
    _EmojiEntry('😋', 'yum delicious tongue'),
    _EmojiEntry('😜', 'wink tongue playful'),
    _EmojiEntry('🤪', 'crazy goofy silly'),
    _EmojiEntry('🧐', 'monocle inspect curious'),
    _EmojiEntry('🤓', 'nerd glasses geek'),
    _EmojiEntry('😎', 'cool sunglasses awesome'),
    _EmojiEntry('🤩', 'star excited wow'),
    _EmojiEntry('🥳', 'party celebrate birthday'),
    _EmojiEntry('😏', 'smirk sly'),
    _EmojiEntry('😒', 'unamused annoyed'),
    _EmojiEntry('😔', 'sad pensive sorry'),
    _EmojiEntry('😕', 'confused unsure'),
    _EmojiEntry('🥺', 'pleading puppy please'),
    _EmojiEntry('😢', 'cry sad tear'),
    _EmojiEntry('😭', 'sob crying sad'),
    _EmojiEntry('😤', 'huff angry frustrated'),
    _EmojiEntry('😠', 'angry mad'),
    _EmojiEntry('😡', 'rage furious angry'),
    _EmojiEntry('🤯', 'mind blown shocked'),
    _EmojiEntry('😳', 'flushed embarrassed'),
    _EmojiEntry('😱', 'scream fear omg shocked'),
    _EmojiEntry('🤗', 'hug warm welcome'),
    _EmojiEntry('🤔', 'think hmm wonder'),
    _EmojiEntry('🤭', 'oops giggle'),
    _EmojiEntry('🤫', 'shh quiet secret'),
    _EmojiEntry('😶', 'speechless silent'),
    _EmojiEntry('🙄', 'eye roll whatever'),
    _EmojiEntry('😴', 'sleep tired zzz'),
    _EmojiEntry('🤒', 'sick fever ill'),
  ];

  static const List<_EmojiEntry> _gestures = [
    _EmojiEntry('👍', 'thumbs up yes ok good like approve'),
    _EmojiEntry('👎', 'thumbs down no bad dislike'),
    _EmojiEntry('👊', 'fist bump punch'),
    _EmojiEntry('✊', 'fist power'),
    _EmojiEntry('🤞', 'fingers crossed luck hope'),
    _EmojiEntry('✌️', 'peace victory two'),
    _EmojiEntry('🤟', 'love you rock'),
    _EmojiEntry('👌', 'ok perfect nice'),
    _EmojiEntry('👈', 'point left'),
    _EmojiEntry('👉', 'point right'),
    _EmojiEntry('👆', 'point up'),
    _EmojiEntry('👇', 'point down'),
    _EmojiEntry('✋', 'stop high five hand'),
    _EmojiEntry('👋', 'wave hello hi bye'),
    _EmojiEntry('🤙', 'call me shaka'),
    _EmojiEntry('💪', 'strong muscle gym power'),
    _EmojiEntry('✍️', 'write note sign'),
    _EmojiEntry('🙏', 'pray thanks please namaste'),
    _EmojiEntry('👏', 'clap applause bravo congrats'),
    _EmojiEntry('🤝', 'handshake deal agree partner'),
    _EmojiEntry('🙌', 'celebrate hooray praise'),
    _EmojiEntry('🫡', 'salute respect yes sir'),
  ];

  static const List<_EmojiEntry> _hearts = [
    _EmojiEntry('❤️', 'red heart love'),
    _EmojiEntry('🧡', 'orange heart'),
    _EmojiEntry('💛', 'yellow heart'),
    _EmojiEntry('💚', 'green heart'),
    _EmojiEntry('💙', 'blue heart'),
    _EmojiEntry('💜', 'purple heart'),
    _EmojiEntry('🖤', 'black heart'),
    _EmojiEntry('🤍', 'white heart'),
    _EmojiEntry('💔', 'broken heart sad'),
    _EmojiEntry('💕', 'two hearts love'),
    _EmojiEntry('💖', 'sparkling heart'),
    _EmojiEntry('💘', 'cupid arrow heart'),
    _EmojiEntry('💝', 'gift ribbon heart'),
    _EmojiEntry('💯', '100 perfect score'),
    _EmojiEntry('💥', 'boom collision bang'),
    _EmojiEntry('💫', 'dizzy star sparkle'),
    _EmojiEntry('💬', 'speech chat message'),
    _EmojiEntry('✅', 'check done yes complete'),
    _EmojiEntry('❌', 'cross no wrong cancel'),
    _EmojiEntry('⚠️', 'warning alert caution'),
    _EmojiEntry('❗', 'exclamation important'),
    _EmojiEntry('❓', 'question help'),
  ];

  static const List<_EmojiEntry> _animals = [
    _EmojiEntry('🐶', 'dog puppy pet'),
    _EmojiEntry('🐱', 'cat kitty pet'),
    _EmojiEntry('🐭', 'mouse'),
    _EmojiEntry('🐰', 'rabbit bunny'),
    _EmojiEntry('🦊', 'fox'),
    _EmojiEntry('🐻', 'bear'),
    _EmojiEntry('🐼', 'panda'),
    _EmojiEntry('🐨', 'koala'),
    _EmojiEntry('🐯', 'tiger'),
    _EmojiEntry('🦁', 'lion'),
    _EmojiEntry('🐸', 'frog'),
    _EmojiEntry('🐵', 'monkey'),
    _EmojiEntry('🐧', 'penguin'),
    _EmojiEntry('🦅', 'eagle bird'),
    _EmojiEntry('🦉', 'owl'),
    _EmojiEntry('🦋', 'butterfly'),
    _EmojiEntry('🐝', 'bee honey'),
    _EmojiEntry('🐢', 'turtle slow'),
    _EmojiEntry('🐬', 'dolphin'),
    _EmojiEntry('🦄', 'unicorn magic'),
  ];

  static const List<_EmojiEntry> _activities = [
    _EmojiEntry('⚽', 'soccer football sport'),
    _EmojiEntry('🏀', 'basketball sport'),
    _EmojiEntry('🏏', 'cricket sport'),
    _EmojiEntry('🎾', 'tennis sport'),
    _EmojiEntry('🏓', 'ping pong table tennis'),
    _EmojiEntry('🏸', 'badminton'),
    _EmojiEntry('🎯', 'target bullseye goal'),
    _EmojiEntry('🎮', 'game controller video game'),
    _EmojiEntry('🎸', 'guitar music'),
    _EmojiEntry('🎵', 'music note song'),
    _EmojiEntry('🎬', 'movie film cinema'),
    _EmojiEntry('📚', 'books study read'),
    _EmojiEntry('🏆', 'trophy win award champion'),
    _EmojiEntry('🥇', 'gold medal first winner'),
    _EmojiEntry('🚀', 'rocket launch fast startup'),
    _EmojiEntry('✈️', 'airplane travel flight'),
    _EmojiEntry('☕', 'coffee tea break cafe'),
    _EmojiEntry('🍕', 'pizza food lunch'),
    _EmojiEntry('🎂', 'cake birthday party'),
  ];

  static const List<_EmojiEntry> _objects = [
    _EmojiEntry('🔥', 'fire hot lit awesome'),
    _EmojiEntry('✨', 'sparkles magic shine new'),
    _EmojiEntry('🎉', 'party popper congrats celebrate'),
    _EmojiEntry('🎊', 'confetti celebrate'),
    _EmojiEntry('🎈', 'balloon party'),
    _EmojiEntry('🎁', 'gift present'),
    _EmojiEntry('📱', 'phone mobile'),
    _EmojiEntry('💻', 'laptop computer code work'),
    _EmojiEntry('🖥️', 'desktop monitor'),
    _EmojiEntry('📷', 'camera photo'),
    _EmojiEntry('💡', 'idea bulb light tip'),
    _EmojiEntry('📅', 'calendar schedule date meeting'),
    _EmojiEntry('📌', 'pin important'),
    _EmojiEntry('📎', 'paperclip attach file'),
    _EmojiEntry('📁', 'folder file document'),
    _EmojiEntry('🔒', 'lock secure private'),
    _EmojiEntry('🔑', 'key access password'),
    _EmojiEntry('⏰', 'alarm clock time reminder'),
    _EmojiEntry('⚡', 'lightning fast zap energy'),
    _EmojiEntry('🌟', 'star glow favorite'),
  ];

  static final List<_EmojiEntry> _allEmojis = [
    ..._smileys,
    ..._gestures,
    ..._hearts,
    ..._animals,
    ..._activities,
    ..._objects,
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 6, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Widget _buildEmojiGrid(List<_EmojiEntry> entries) {
    if (entries.isEmpty) {
      return const Center(
        child: Text(
          'No matching emojis',
          style: TextStyle(fontSize: 13, color: AppColors.grey),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = (constraints.maxWidth / 46).floor().clamp(6, 12);
        return GridView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
          ),
          itemCount: entries.length,
          itemBuilder: (context, index) {
            final entry = entries[index];
            return InkWell(
              onTap: () => widget.onEmojiSelected(entry.emoji),
              borderRadius: BorderRadius.circular(8),
              child: Center(
                child: Text(entry.emoji, style: const TextStyle(fontSize: 25)),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final q = _searchQuery.trim().toLowerCase();

    return Container(
      height: 270,
      color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    height: 36,
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.darkSurfaceElevated
                          : AppColors.lightSurfaceElevated,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: TextField(
                      controller: _searchController,
                      onChanged: (val) => setState(() => _searchQuery = val),
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark
                            ? AppColors.darkTextPrimary
                            : AppColors.lightTextPrimary,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Search emoji (e.g. smile, heart, fire)...',
                        hintStyle: TextStyle(fontSize: 12),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        prefixIcon: Icon(Icons.search_rounded, size: 16),
                        prefixIconConstraints: BoxConstraints(minWidth: 24),
                      ),
                    ),
                  ),
                ),
                if (widget.onBackspace != null) ...[
                  const SizedBox(width: 6),
                  IconButton(
                    icon: const Icon(Icons.backspace_outlined, size: 20),
                    tooltip: 'Backspace',
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.lightTextSecondary,
                    onPressed: widget.onBackspace,
                  ),
                ],
              ],
            ),
          ),
          if (q.isNotEmpty)
            Expanded(
              child: _buildEmojiGrid(
                _allEmojis
                    .where(
                      (e) =>
                          e.emoji.contains(q) ||
                          e.keywords.toLowerCase().contains(q),
                    )
                    .toList(),
              ),
            )
          else ...[
            TabBar(
              controller: _tabController,
              isScrollable: false,
              indicatorColor: AppColors.primary,
              indicatorWeight: 2,
              tabs: const [
                Tab(text: '😀'),
                Tab(text: '👍'),
                Tab(text: '❤️'),
                Tab(text: '🐶'),
                Tab(text: '⚽'),
                Tab(text: '💡'),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildEmojiGrid(_smileys),
                  _buildEmojiGrid(_gestures),
                  _buildEmojiGrid(_hearts),
                  _buildEmojiGrid(_animals),
                  _buildEmojiGrid(_activities),
                  _buildEmojiGrid(_objects),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
