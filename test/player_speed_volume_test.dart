import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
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

class _TestStorage extends StorageService {
  double savedVolume = 1.0;

  @override
  LyricsDisplaySettings getSavedLyricsDisplaySettings() =>
      LyricsDisplaySettings.defaults;

  @override
  Future<void> saveLyricsDisplaySettings(
    LyricsDisplaySettings settings,
  ) async {}

  @override
  Future<void> saveVolume(double volume) async {
    savedVolume = volume;
  }
}

class _FakeHandler implements SoundCraftAudioHandler {
  final Song song;
  final BehaviorSubject<PlaybackState> _state;

  double speed = 1.0;
  double _volume = 1.0;
  int speedCalls = 0;
  int volumeCalls = 0;

  _FakeHandler(this.song)
    : _state = BehaviorSubject.seeded(
        PlaybackState(
          playing: true,
          processingState: AudioProcessingState.ready,
        ),
      );

  @override
  BehaviorSubject<PlaybackState> get playbackState => _state;

  @override
  Stream<Song?> get currentSongStream => BehaviorSubject<Song?>.seeded(song);

  @override
  Stream<PlaybackMode> get playbackModeStream =>
      BehaviorSubject<PlaybackMode>.seeded(PlaybackMode.sequence);

  @override
  Stream<List<Song>> get playlistStream =>
      BehaviorSubject<List<Song>>.seeded([song]);

  @override
  Stream<PlaybackProgress> get progressStream =>
      BehaviorSubject<PlaybackProgress>.seeded(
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
  double get volume => _volume;

  @override
  Future<void> setSpeed(double value) async {
    speed = value;
    speedCalls++;
  }

  @override
  Future<void> setVolume(double value) async {
    _volume = value;
    volumeCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  final sampleSong = Song(
    id: 'speed-volume-song',
    title: '青花瓷',
    artist: '周杰伦',
    album: '我很忙',
    durationMs: 239000,
    filePath: '/music/qhc.flac',
    dateAdded: DateTime(2026, 3, 1),
    lrcContent: '[00:00.00]素胚勾勒出青花笔锋浓转淡',
  );

  Future<_FakeHandler> pumpPlayer(
    WidgetTester tester,
    _TestStorage storage,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final handler = _FakeHandler(sampleSong);
    final container = ProviderContainer(
      overrides: [
        storageServiceProvider.overrideWithValue(storage),
        audioHandlerProvider.overrideWithValue(handler),
        lyricsNotifierProvider.overrideWith(
          (ref) => LyricsNotifier(OnlineMetadataService(), ref),
        ),
        lyricsDisplaySettingsProvider.overrideWith(
          (ref) => LyricsDisplaySettingsNotifier(storage),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.lightTheme(AppPalette.inkwash.light),
          home: const FullPlayerPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return handler;
  }

  testWidgets('全屏播放页更多菜单提供播放速度与音量调节；速度预设可调用 setSpeed', (tester) async {
    final storage = _TestStorage();
    final handler = await pumpPlayer(tester, storage);

    await tester.tap(find.byTooltip('更多操作与下载'));
    await tester.pumpAndSettle();
    expect(find.text('播放速度'), findsOneWidget);
    expect(find.text('音量调节'), findsOneWidget);

    await tester.tap(find.text('播放速度'));
    await tester.pumpAndSettle();
    final sliderFinder = find.byKey(const ValueKey('player_speed_slider'));
    expect(sliderFinder, findsOneWidget);
    final slider = tester.widget<Slider>(sliderFinder);
    expect(slider.min, 0.5);
    expect(slider.max, 2.0);
    expect(slider.divisions, 15);

    await tester.tap(find.widgetWithText(ChoiceChip, '1.5×'));
    await tester.pumpAndSettle();
    expect(handler.speed, 1.5);
    expect(handler.speedCalls, 1);

    // 关闭弹窗后再次打开更多菜单，验证音量弹窗同样可用。
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多操作与下载'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('音量调节'));
    await tester.pumpAndSettle();

    final volumeSlider = find.byKey(const ValueKey('player_volume_slider'));
    expect(volumeSlider, findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, '50%'));
    await tester.pumpAndSettle();
    expect(handler.volume, 0.5);
    expect(handler.volumeCalls, 1);
  });
}
