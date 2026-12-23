import 'package:audio_service/audio_service.dart';
import 'package:aquamoon/core/theme/app_palette.dart';
import 'package:aquamoon/core/theme/app_theme.dart';
import 'package:aquamoon/models/lyrics_display_settings.dart';
import 'package:aquamoon/models/playback_mode.dart';
import 'package:aquamoon/models/playback_progress.dart';
import 'package:aquamoon/models/song.dart';
import 'package:aquamoon/providers/audio_provider.dart';
import 'package:aquamoon/providers/lyrics_provider.dart';
import 'package:aquamoon/providers/lyrics_settings_provider.dart';
import 'package:aquamoon/services/online_metadata_service.dart';
import 'package:aquamoon/services/storage_service.dart';
import 'package:aquamoon/views/player/full_player_page.dart';
import 'package:aquamoon/views/player/lyrics_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestStorage extends StorageService {
  @override
  LyricsDisplaySettings getSavedLyricsDisplaySettings() =>
      LyricsDisplaySettings.defaults;

  @override
  Future<void> saveLyricsDisplaySettings(
    LyricsDisplaySettings settings,
  ) async {}
}

final _song = Song(
  id: 'landscape-layout-song',
  title: '横屏布局回归',
  artist: 'AquaMoon',
  album: '响应式播放器',
  durationMs: 240000,
  filePath: '/tmp/landscape-layout.mp3',
  dateAdded: DateTime(2026),
  lrcContent: List.generate(
    20,
    (index) =>
        '[00:${(index * 2).toString().padLeft(2, '0')}.00]第 ${index + 1} 行歌词',
  ).join('\n'),
);

Future<void> _pumpFullPlayer(
  WidgetTester tester,
  Size size, {
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final onlineService = OnlineMetadataService();
  addTearDown(onlineService.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentSongProvider.overrideWith((ref) => Stream.value(_song)),
        playbackStateStreamProvider.overrideWith(
          (ref) => Stream.value(
            PlaybackState(
              playing: false,
              processingState: AudioProcessingState.ready,
            ),
          ),
        ),
        playbackModeStreamProvider.overrideWith(
          (ref) => Stream.value(PlaybackMode.sequence),
        ),
        playbackProgressStreamProvider.overrideWith(
          (ref) => Stream.value(
            const PlaybackProgress(
              position: Duration(seconds: 12),
              duration: Duration(minutes: 4),
            ),
          ),
        ),
        sleepTimerStreamProvider.overrideWith(
          (ref) => Stream<Duration?>.value(null),
        ),
        lyricsNotifierProvider.overrideWith(
          (ref) => LyricsNotifier(onlineService, ref),
        ),
        lyricsDisplaySettingsProvider.overrideWith(
          (ref) => LyricsDisplaySettingsNotifier(_TestStorage()),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme(AppPalette.inkwash.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const FullPlayerPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _expectPinnedPlayVisible(WidgetTester tester, double screenHeight) {
  for (final control in [find.byTooltip('播放'), find.byTooltip('收藏')]) {
    expect(control, findsOneWidget);
    expect(
      find.ancestor(of: control, matching: find.byType(SingleChildScrollView)),
      findsNothing,
      reason: '播放与收藏必须固定在滚动区域外，不能初始裁切或藏在屏外。',
    );
    final rect = tester.getRect(control);
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(screenHeight));
  }
}

void main() {
  testWidgets('914x411 低高度横屏使用紧凑双栏且播控完整可见', (tester) async {
    await _pumpFullPlayer(tester, const Size(914, 411));

    expect(tester.takeException(), isNull);
    expect(find.byType(LyricsView), findsOneWidget);
    expect(find.byKey(const ValueKey('player_page_mode_cover')), findsNothing);
    expect(find.byKey(const ValueKey('player_page_mode_lyrics')), findsNothing);

    _expectPinnedPlayVisible(tester, 411);
    final subtitle = find.text('AquaMoon · 响应式播放器');
    expect(
      find.ancestor(of: subtitle, matching: find.byType(SingleChildScrollView)),
      findsNothing,
    );
    final subtitleRect = tester.getRect(subtitle);
    expect(subtitleRect.top, greaterThanOrEqualTo(0));
    expect(subtitleRect.bottom, lessThanOrEqualTo(411));
  });

  testWidgets('极矮横屏左栏内容可滚动且播控固定可见', (tester) async {
    await _pumpFullPlayer(tester, const Size(740, 320));

    expect(tester.takeException(), isNull);
    final leftColumnScroller = find.byType(SingleChildScrollView);
    expect(leftColumnScroller, findsOneWidget);

    await tester.drag(leftColumnScroller, const Offset(0, -80));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    _expectPinnedPlayVisible(tester, 320);
  });

  testWidgets('568x320 小屏手机横屏保留固定播控与可滚动内容', (tester) async {
    await _pumpFullPlayer(tester, const Size(568, 320));

    expect(tester.takeException(), isNull);
    expect(find.byType(LyricsView), findsOneWidget);
    final leftColumnScroller = find.byType(SingleChildScrollView);
    expect(leftColumnScroller, findsOneWidget);

    await tester.drag(leftColumnScroller, const Offset(0, -80));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    _expectPinnedPlayVisible(tester, 320);
  });

  testWidgets('914x411 两倍字体下内容可滚动且播控固定可见', (tester) async {
    await _pumpFullPlayer(tester, const Size(914, 411), textScale: 2);

    expect(tester.takeException(), isNull);
    final leftColumnScroller = find.byType(SingleChildScrollView);
    final scrollable = find.descendant(
      of: leftColumnScroller,
      matching: find.byType(Scrollable),
    );
    expect(
      tester.state<ScrollableState>(scrollable).position.maxScrollExtent,
      greaterThan(0),
    );

    await tester.drag(leftColumnScroller, const Offset(0, -80));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    _expectPinnedPlayVisible(tester, 411);
  });

  testWidgets('390x844 竖屏保留封面歌词切换单列布局', (tester) async {
    await _pumpFullPlayer(tester, const Size(390, 844));

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('player_page_mode_cover')), findsOneWidget);
    expect(find.byKey(const ValueKey('player_page_mode_lyrics')), findsOneWidget);
    expect(find.byType(LyricsView), findsNothing);
    expect(find.byTooltip('播放'), findsOneWidget);
  });

  testWidgets('1100x720 正常桌面保留双栏布局', (tester) async {
    await _pumpFullPlayer(tester, const Size(1100, 720));

    expect(tester.takeException(), isNull);
    expect(find.byType(LyricsView), findsOneWidget);
    expect(find.byKey(const ValueKey('player_page_mode_cover')), findsNothing);
    expect(find.byKey(const ValueKey('player_page_mode_lyrics')), findsNothing);
    expect(find.byTooltip('播放'), findsOneWidget);
  });
}
