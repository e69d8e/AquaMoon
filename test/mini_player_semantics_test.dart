import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';

import 'package:aquamoon/core/audio/audio_player_handler.dart';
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
import 'package:aquamoon/views/player/mini_player.dart';

final _song = Song(
  id: 'semantic-song',
  title: '青花瓷',
  artist: '周杰伦',
  album: '我很忙',
  durationMs: 239000,
  filePath: '/music/qhc.flac',
  dateAdded: DateTime(2026, 3, 1),
);

const _openFullPlayerLabel = '打开全屏播放页，青花瓷，周杰伦';

class _InMemoryStorage extends StorageService {
  @override
  String? getSavedThemeId() => AppPalette.defaultId;

  @override
  ThemeMode getSavedThemeMode() => ThemeMode.light;

  @override
  LyricsDisplaySettings getSavedLyricsDisplaySettings() =>
      LyricsDisplaySettings.defaults;
}

class _FakeHandler implements SoundCraftAudioHandler {
  final BehaviorSubject<PlaybackState> _state = BehaviorSubject.seeded(
    PlaybackState(playing: false, processingState: AudioProcessingState.ready),
  );

  @override
  BehaviorSubject<PlaybackState> get playbackState => _state;

  @override
  Stream<Song?> get currentSongStream => BehaviorSubject<Song?>.seeded(_song);

  @override
  Stream<PlaybackMode> get playbackModeStream =>
      BehaviorSubject.seeded(PlaybackMode.sequence);

  @override
  Stream<List<Song>> get playlistStream => BehaviorSubject.seeded([_song]);

  @override
  Stream<PlaybackProgress> get progressStream => BehaviorSubject.seeded(
    const PlaybackProgress(
      position: Duration(seconds: 40),
      bufferedPosition: Duration(seconds: 95),
      duration: Duration(minutes: 3, seconds: 59),
    ),
  );

  @override
  Stream<Duration?> get sleepTimerStream =>
      BehaviorSubject<Duration?>.seeded(null);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _SpyAudioController extends AudioPlayerController {
  int nextCount = 0;
  int previousCount = 0;
  int togglePlayPauseCount = 0;

  _SpyAudioController(super.handler);

  @override
  Future<void> next() async => nextCount++;

  @override
  Future<void> previous() async => previousCount++;

  @override
  Future<void> togglePlayPause() async => togglePlayPauseCount++;
}

Future<void> _pumpMiniPlayer(
  WidgetTester tester,
  _FakeHandler handler,
  _SpyAudioController controller,
) async {
  final storage = _InMemoryStorage();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        storageServiceProvider.overrideWithValue(storage),
        audioHandlerProvider.overrideWithValue(handler),
        audioControllerProvider.overrideWithValue(controller),
        lyricsNotifierProvider.overrideWith(
          (ref) => LyricsNotifier(OnlineMetadataService(), ref),
        ),
        lyricsDisplaySettingsProvider.overrideWith(
          (ref) => LyricsDisplaySettingsNotifier(storage),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme(AppPalette.inkwash.light),
        home: const Scaffold(body: Align(child: MiniPlayer())),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('歌曲信息的标签与全屏 tap 同节点，四个控制各自独立', (tester) async {
    final semanticsHandle = tester.ensureSemantics();
    final handler = _FakeHandler();
    final controller = _SpyAudioController(handler);
    await _pumpMiniPlayer(tester, handler, controller);

    final openFullPlayer = find.semantics.byLabel(_openFullPlayerLabel);
    expect(openFullPlayer, findsOne);
    expect(
      openFullPlayer.evaluate().single,
      isSemantics(
        label: _openFullPlayerLabel,
        isButton: true,
        hasTapAction: true,
      ),
    );

    final tapNodes = find.semantics
        .byAction(SemanticsAction.tap)
        .evaluate()
        .toList();
    expect(
      tapNodes.map((node) => node.label.isEmpty ? node.tooltip : node.label),
      unorderedEquals([_openFullPlayerLabel, '上一首', '播放', '下一首']),
    );
    for (final node in tapNodes) {
      expect(node, isSemantics(isButton: true, hasTapAction: true));
    }

    expect(find.semantics.byLabel('青花瓷'), findsNothing);
    expect(find.semantics.byLabel('周杰伦'), findsNothing);
    semanticsHandle.dispose();
  });

  testWidgets('语义 tap 分别触发上一首、播放暂停、下一首和全屏路由', (tester) async {
    final semanticsHandle = tester.ensureSemantics();
    final handler = _FakeHandler();
    final controller = _SpyAudioController(handler);
    await _pumpMiniPlayer(tester, handler, controller);

    tester.semantics.tap(
      find.semantics.byPredicate((node) => node.tooltip == '上一首'),
    );
    await tester.pump();
    expect(controller.previousCount, 1);
    expect(controller.togglePlayPauseCount, 0);
    expect(controller.nextCount, 0);

    tester.semantics.tap(find.semantics.byLabel('播放'));
    await tester.pump();
    expect(controller.previousCount, 1);
    expect(controller.togglePlayPauseCount, 1);
    expect(controller.nextCount, 0);

    tester.semantics.tap(
      find.semantics.byPredicate((node) => node.tooltip == '下一首'),
    );
    await tester.pump();
    expect(controller.previousCount, 1);
    expect(controller.togglePlayPauseCount, 1);
    expect(controller.nextCount, 1);

    tester.semantics.tap(find.semantics.byLabel(_openFullPlayerLabel));
    await tester.pumpAndSettle();
    expect(find.byType(FullPlayerPage), findsOneWidget);
    expect(controller.previousCount, 1);
    expect(controller.togglePlayPauseCount, 1);
    expect(controller.nextCount, 1);
    semanticsHandle.dispose();
  });
}
