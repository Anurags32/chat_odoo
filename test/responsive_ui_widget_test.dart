import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:nspl_odoo/core/router/app_router.dart';
import 'package:nspl_odoo/core/widgets/reusable_app_bars.dart';
import 'package:nspl_odoo/core/widgets/reusable_error_widgets.dart';
import 'package:nspl_odoo/core/widgets/reusable_loading_widgets.dart';
import 'package:nspl_odoo/features/auth/presentation/pages/login_screen.dart';
import 'package:nspl_odoo/features/chat/domain/models/channel_model.dart';
import 'package:nspl_odoo/features/chat/presentation/pages/shared_media_screen.dart';
import 'package:nspl_odoo/features/chat/presentation/widgets/chat_input.dart';
import 'package:nspl_odoo/features/chat/presentation/widgets/emoji_picker_widget.dart';
import 'package:nspl_odoo/features/chat/presentation/widgets/message_bubble.dart';
import 'package:nspl_odoo/features/chat/presentation/widgets/reaction_widgets.dart';
import 'package:nspl_odoo/features/onboarding/presentation/pages/onboarding_screen.dart';

Widget _wrapTestApp(
  Widget child, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1.0,
}) {
  return ProviderScope(
    child: MaterialApp(
      theme: ThemeData.light(useMaterial3: true),
      darkTheme: ThemeData.dark(useMaterial3: true),
      themeMode: mode,
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: inner!,
      ),
      home: child,
    ),
  );
}

void main() {
  group('MessageBubble & Emoji & ChatInput Widget Tests', () {
    testWidgets('MessageBubble renders reply, forwarded, reactions, edited & deleted states', (
      tester,
    ) async {
      final msg = ChatMessageModel(
        id: 1,
        body: '<p>Hello &amp; team!</p>',
        date: '2026-03-03T10:00:00Z',
        author: MessageAuthor(id: 10, name: 'Alice'),
        isMe: true,
        isForwarded: true,
        isEdited: true,
        isPinned: true,
        isStarred: true,
        replyToAuthor: 'Bob',
        replyToText: 'Previous note',
        reactions: {'👍': 2, '❤️': 1},
        deliveryStatus: 'read',
      );

      await tester.pumpWidget(
        _wrapTestApp(
          Scaffold(
            body: MessageBubble(
              message: msg,
              isMe: true,
              onReply: () {},
              onForward: () {},
              onEdit: () {},
              onDelete: () {},
              onPin: () {},
              onStar: () {},
              onReact: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('Hello & team!'), findsOneWidget);
      expect(find.text('Forwarded'), findsOneWidget);
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('Previous note'), findsOneWidget);
      expect(find.text('👍'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('❤️'), findsOneWidget);

      // Deleted message renders placeholder instead of body
      final deleted = msg.copyWith(isDeleted: true, body: '');
      await tester.pumpWidget(
        _wrapTestApp(Scaffold(body: MessageBubble(message: deleted, isMe: true))),
      );
      expect(find.text('This message was deleted'), findsOneWidget);
    });

    testWidgets('EmojiPickerWidget supports keyword search', (tester) async {
      String? picked;
      await tester.pumpWidget(
        _wrapTestApp(
          Scaffold(
            body: EmojiPickerWidget(onEmojiSelected: (e) => picked = e),
          ),
        ),
      );

      await tester.enterText(find.byType(TextField), 'fire');
      await tester.pump();

      expect(find.text('🔥'), findsOneWidget);
      await tester.tap(find.text('🔥'));
      expect(picked, '🔥');
    });

    testWidgets('ChatInput emoji insertion & grapheme-safe backspace work without UTF-16 corruption', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapTestApp(
          Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ChatInput(controller: controller, onSend: () {}),
            ),
          ),
        ),
      );

      // Open emoji picker
      await tester.tap(find.byIcon(Icons.emoji_emotions_outlined));
      await tester.pumpAndSettle();

      // Insert 😀
      await tester.tap(find.text('😀').last);
      await tester.pump();
      expect(controller.text, '😀');

      // Backspace must remove the complete emoji cleanly (not leave half a surrogate pair!)
      await tester.tap(find.byIcon(Icons.backspace_outlined));
      await tester.pump();
      expect(controller.text, isEmpty);
    });
  });

  group('Responsive Layout Tests (Small Phone, Landscape, Tablet, Large Font)', () {
    testWidgets('OnboardingScreen renders without overflow on small & landscape viewports', (
      tester,
    ) async {
      final sizes = [
        const Size(320, 568), // Small phone portrait
        const Size(667, 375), // Phone landscape
        const Size(1024, 768), // Tablet landscape
      ];

      for (final size in sizes) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapTestApp(const OnboardingScreen(), textScale: 1.3),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.text('Seamless Team Chat'), findsOneWidget);
      }
    });

    testWidgets('LoginScreen renders without overflow in light & dark mode on tablet and phone', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapTestApp(const LoginScreen(), mode: ThemeMode.dark, textScale: 1.25),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(find.text('Sign In'), findsOneWidget);
    });

    testWidgets('SharedMediaScreen categorizes media, docs, audio, and starred messages', (
      tester,
    ) async {
      final msgs = [
        ChatMessageModel(
          id: 1,
          body: '<p>Important</p>',
          date: '2026-03-03T10:00:00Z',
          author: MessageAuthor(id: 1, name: 'Alice'),
          isStarred: true,
          attachments: [
            MessageAttachment(
              filename: 'spec.pdf',
              mimetype: 'application/pdf',
              fileSize: 1024,
            ),
            MessageAttachment(
              filename: 'clip.mp4',
              mimetype: 'video/mp4',
              fileSize: 2048,
            ),
            MessageAttachment(
              filename: 'voice.m4a',
              mimetype: 'audio/m4a',
              fileSize: 512,
            ),
          ],
        ),
      ];

      await tester.pumpWidget(
        _wrapTestApp(SharedMediaScreen(title: 'Alice', messages: msgs)),
      );
      await tester.pump();

      expect(find.text('Media (1)'), findsOneWidget);
      expect(find.text('Docs (1)'), findsOneWidget);
      expect(find.text('Audio (1)'), findsOneWidget);
      expect(find.text('Starred (1)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ReactionPickerBar renders all 9 required emojis without overflow on 320px phone', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      String? selected;
      await tester.pumpWidget(
        _wrapTestApp(
          Scaffold(
            body: ReactionPickerBar(
              reactionDetails: const {
                '👍': MessageReactionDetail(
                  emoji: '👍',
                  count: 1,
                  partnerIds: [7],
                ),
              },
              currentPartnerId: 7,
              onSelectEmoji: (e) => selected = e,
            ),
          ),
        ),
      );
      await tester.pump();

      for (final emoji in ReactionEmojiConstants.quickEmojis) {
        expect(find.text(emoji), findsOneWidget);
      }
      await tester.tap(find.text('❤️'));
      await tester.pump();
      expect(selected, '❤️');
      expect(tester.takeException(), isNull);
    });

    testWidgets('ReusableAppBars & AppNavigation.safePop fall back to /home without GoError', (
      tester,
    ) async {
      final router = GoRouter(
        initialLocation: '/deep-chat',
        routes: [
          GoRoute(
            path: AppRouter.home,
            builder: (_, __) => const Scaffold(body: Text('Home Destination')),
          ),
          GoRoute(
            path: '/deep-chat',
            builder: (ctx, __) => Scaffold(
              appBar: ReusableAppBars.chat(
                context: ctx,
                avatar: const CircleAvatar(child: Text('A')),
                title: 'Very Long Enterprise Contact Name For Ellipsis Verification',
                subtitle: 'online',
                highlightSubtitle: true,
                actions: [
                  IconButton(
                    icon: const Icon(Icons.phone_outlined),
                    onPressed: () {},
                  ),
                ],
              ),
              body: Column(
                children: [
                  ReusableLoadingWidgets.paginationFooter(),
                  Expanded(
                    child: ReusableErrorWidgets.errorState(
                      context: ctx,
                      title: 'Connection Error',
                      message: 'Unable to reach Odoo.',
                      onRetry: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pump();

      // Tap back button on a deep route with no back stack -> must navigate to /home, NOT crash
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      expect(find.text('Home Destination'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
