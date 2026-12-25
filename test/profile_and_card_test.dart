import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yohaku/catalog.dart';
import 'package:yohaku/core/theme/app_theme.dart';
import 'package:yohaku/features/profile/user_profile_store.dart';
import 'package:yohaku/features/statistics/reading_session.dart';
import 'package:yohaku/features/statistics/reading_session_store.dart';
import 'package:yohaku/features/statistics/reading_summary_card.dart';

void main() {
  group('UserProfileStore', () {
    test(
      'persists displayName, bio, and managed local avatar file copy',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();
        final tempDir = await Directory.systemTemp.createTemp(
          'yohaku_profile_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final store = await UserProfileStore.load(prefs, tempDir);
        expect(store.profile.effectiveName, 'Yohaku Reader');
        expect(store.profile.avatarPath, isNull);

        await store.updateProfile(
          displayName: 'Eurekaimer',
          bio: 'Quiet reader',
        );
        expect(store.profile.effectiveName, 'Eurekaimer');
        expect(store.profile.bio, 'Quiet reader');

        // Simulate selecting a local avatar file and verify managed copy + cleanup.
        final src1 = File('${tempDir.path}/src1.png');
        await src1.writeAsBytes(<int>[
          137,
          80,
          78,
          71,
          13,
          10,
          26,
          10,
          1,
          2,
          3,
        ]);
        await store.setAvatarFromFile(src1.path);
        final firstManagedPath = store.profile.avatarPath;
        expect(firstManagedPath, isNotNull);
        expect(firstManagedPath, isNot(src1.path));
        expect(await File(firstManagedPath!).exists(), isTrue);

        // Reload from SharedPreferences to verify persistence.
        final reloaded = await UserProfileStore.load(prefs, tempDir);
        expect(reloaded.profile.displayName, 'Eurekaimer');
        expect(reloaded.profile.bio, 'Quiet reader');
        expect(reloaded.profile.avatarPath, firstManagedPath);

        // Clear avatar removes managed file cleanly.
        await reloaded.clearAvatar();
        expect(reloaded.profile.avatarPath, isNull);
        expect(await File(firstManagedPath).exists(), isFalse);
      },
    );
  });

  group('YohakuReadingCardExportSheet', () {
    testWidgets('renders monthly and yearly cards with custom user profile', (
      tester,
    ) async {
      final sessionStore = ReadingSessionStore.inMemory();
      await sessionStore.addSession(
        ReadingSession(
          id: 'sess-card-1',
          bookId: '101',
          startedAt: DateTime(2026, 12, 15, 20, 0),
          endedAt: DateTime(2026, 12, 15, 21, 30),
          durationSeconds: 5400,
          source: ReadingSessionSource.manual,
          createdAt: DateTime(2026, 12, 15, 21, 30),
          updatedAt: DateTime(2026, 12, 15, 21, 30),
        ),
      );
      final profileStore = UserProfileStore.inMemory(
        const UserProfile(displayName: 'Eurekaimer', bio: '慢慢读书'),
      );
      const books = <Novel>[
        Novel(
          id: 101,
          title: '一周一次买下同班同学的那些事',
          author: '羽田宇佐',
          genre: '轻小说',
          summary: '',
          colors: <Color>[Color(0xFF526B89)],
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildYohakuTheme(Brightness.light),
          home: Scaffold(
            body: YohakuReadingCardExportSheet(
              sessionStore: sessionStore,
              profileStore: profileStore,
              books: books,
              initialYear: 2026,
              initialMonth: 12,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Custom profile info and book title appear on the monthly card.
      expect(find.text('Eurekaimer'), findsOneWidget);
      expect(find.text('慢慢读书'), findsOneWidget);
      expect(find.text('一周一次买下同班同学的那些事'), findsOneWidget);
      expect(find.text('分享卡片'), findsOneWidget);
      expect(find.text('保存到相册'), findsOneWidget);

      // Switch to yearly card mode.
      await tester.tap(find.text('年度卡片'));
      await tester.pumpAndSettle();
      expect(find.text('2026'), findsAtLeastNWidgets(1));
      expect(find.text('Eurekaimer'), findsOneWidget);

      sessionStore.dispose();
      profileStore.dispose();
    });
  });
}
