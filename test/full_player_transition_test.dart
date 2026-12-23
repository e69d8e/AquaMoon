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
import 'package:flutter/rendering.dart';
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
  id: 'player-transition-song',
  title: '封面歌词过渡',
  artist: 'AquaMoon',
  album: '水墨禅意',
  durationMs: 240000,
  filePath: '/tmp/player-transition.mp3',
  dateAdded: DateTime(2026),
  lrcContent: List.generate(
    20,
    (index) =>
        '[00:${(index * 2).toString().padLeft(2, '0')}.00]第 ${index + 1} 行歌词',
  ).join('\n'),
);

const _coverKey = ValueKey('player_page_mode_cover');
const _lyricsKey = ValueKey('player_page_mode_lyrics');
const _indicatorKey = ValueKey('player_page_mode_indicator');

Future<void> _pumpFullPlayer(
  WidgetTester tester, {
  bool disableAnimations = false,
  bool accessibleNavigation = false,
}) async {
  tester.view.physicalSize = const Size(390, 844);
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
          data: MediaQuery.of(context).copyWith(
            disableAnimations: disableAnimations,
            accessibleNavigation: accessibleNavigation,
          ),
          child: child!,
        ),
        home: const FullPlayerPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

PageController _pageController(WidgetTester tester) {
  return tester.widget<PageView>(find.byType(PageView)).controller!;
}

double _centerX(WidgetTester tester, Key key) {
  return tester.getRect(find.byKey(key)).center.dx;
}

void _expectSemantics(WidgetTester tester, {required bool coverSelected}) {
  final cover = tester.getSemantics(find.byKey(_coverKey));
  final lyrics = tester.getSemantics(find.byKey(_lyricsKey));

  expect(cover.label, '封面');
  expect(lyrics.label, '歌词');
  for (final node in [cover, lyrics]) {
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
  }
  expect(cover.flagsCollection.isSelected.toBoolOrNull(), coverSelected);
  expect(lyrics.flagsCollection.isSelected.toBoolOrNull(), !coverSelected);
}

void main() {
  testWidgets('分段控件与封面歌词内容随按钮过渡连续更新', (tester) async {
    final semanticsHandle = tester.ensureSemantics();
    await _pumpFullPlayer(tester);

    final coverX = _centerX(tester, _coverKey);
    final lyricsX = _centerX(tester, _lyricsKey);
    expect(_centerX(tester, _indicatorKey), closeTo(coverX, 0.01));
    _expectSemantics(tester, coverSelected: true);

    await tester.tap(find.byKey(_lyricsKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    final page = _pageController(tester).page!;
    expect(page, greaterThan(0));
    expect(page, lessThan(1));
    expect(_centerX(tester, _indicatorKey), greaterThan(coverX));
    expect(_centerX(tester, _indicatorKey), lessThan(lyricsX));
    expect(
      tester
          .widget<Opacity>(find.byKey(const ValueKey('player_page_opacity_0')))
          .opacity,
      lessThan(1),
    );
    expect(
      tester
          .widget<Opacity>(find.byKey(const ValueKey('player_page_opacity_1')))
          .opacity,
      lessThan(1),
    );

    await tester.pumpAndSettle();

    expect(_pageController(tester).page, 1);
    expect(find.byType(LyricsView), findsOneWidget);
    expect(_centerX(tester, _indicatorKey), closeTo(lyricsX, 0.01));
    expect(
      tester
          .widget<Opacity>(find.byKey(const ValueKey('player_page_opacity_1')))
          .opacity,
      1,
    );
    _expectSemantics(tester, coverSelected: false);
    expect(tester.takeException(), isNull);
    semanticsHandle.dispose();
  });

  testWidgets('横向拖动手势驱动同一枚选中底衬并保留 PageView 定位', (tester) async {
    await _pumpFullPlayer(tester);
    await tester.tap(find.byKey(_lyricsKey));
    await tester.pumpAndSettle();

    final coverX = _centerX(tester, _coverKey);
    final lyricsX = _centerX(tester, _lyricsKey);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PageView)) - const Offset(120, 0),
    );
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(140, 0));
    await tester.pump();

    final page = _pageController(tester).page!;
    expect(page, greaterThan(0));
    expect(page, lessThan(1));
    expect(_centerX(tester, _indicatorKey), greaterThan(coverX));
    expect(_centerX(tester, _indicatorKey), lessThan(lyricsX));

    await gesture.moveBy(const Offset(100, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(_pageController(tester).page, 0);
    expect(_centerX(tester, _indicatorKey), closeTo(coverX, 0.01));
    expect(tester.takeException(), isNull);
  });

  for (final setting in [
    (label: 'disableAnimations', disableAnimations: true, accessible: false),
    (label: 'accessibleNavigation', disableAnimations: false, accessible: true),
  ]) {
    testWidgets('${setting.label} 下按钮与内容立即切换且不加过渡', (tester) async {
      await _pumpFullPlayer(
        tester,
        disableAnimations: setting.disableAnimations,
        accessibleNavigation: setting.accessible,
      );

      await tester.tap(find.byKey(_lyricsKey));
      await tester.pump();

      expect(_pageController(tester).page, 1);
      expect(find.byType(LyricsView), findsOneWidget);
      expect(
        tester
            .widget<Opacity>(
              find.byKey(const ValueKey('player_page_opacity_1')),
            )
            .opacity,
        1,
      );
      final lyricsX = _centerX(tester, _lyricsKey);
      expect(_centerX(tester, _indicatorKey), closeTo(lyricsX, 0.01));
      expect(tester.takeException(), isNull);
    });
  }
}
