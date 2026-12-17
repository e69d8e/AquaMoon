import 'package:aquamoon/core/theme/app_palette.dart';
import 'package:aquamoon/core/theme/app_theme.dart';
import 'package:aquamoon/models/qq_music_config.dart';
import 'package:aquamoon/models/qq_music_discovery.dart';
import 'package:aquamoon/models/song.dart';
import 'package:aquamoon/providers/audio_provider.dart';
import 'package:aquamoon/providers/qq_music_discovery_provider.dart';
import 'package:aquamoon/services/qq_music_discovery_service.dart';
import 'package:aquamoon/services/storage_service.dart';
import 'package:aquamoon/views/home/tabs/all_songs_tab.dart';
import 'package:aquamoon/views/player/mini_player.dart';
import 'package:aquamoon/views/qq_music/qq_music_discovery_page.dart';
import 'package:aquamoon/views/widgets/song_tile.dart';
import 'package:aquamoon/views/widgets/ui_helpers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Song _song(int index) {
  return Song(
    id: 'song-$index',
    title: 'Song ${index.toString().padLeft(3, '0')}',
    artist: 'Artist',
    album: 'Album',
    durationMs: 180000,
    filePath: '/music/song-$index.mp3',
    dateAdded: DateTime(2026, 1, 1).subtract(Duration(minutes: index)),
  );
}

class _MemoryStorageService extends StorageService {
  _MemoryStorageService([this._songs = const <Song>[]]);

  final List<Song> _songs;

  @override
  List<Song> getAllSongs() => _songs;

  @override
  Song? getSong(String id) {
    for (final song in _songs) {
      if (song.id == id) return song;
    }
    return null;
  }

  @override
  QQMusicConfig getQQMusicConfig() => const QQMusicConfig();

  @override
  String getQQMusicDesktopGuid() => 'test-desktop-guid';

  @override
  QQMusicStreamQuality getQQMusicStreamQuality() =>
      QQMusicStreamQuality.standard;
}

class _FixedDiscoveryNotifier extends QQMusicDiscoveryNotifier {
  _FixedDiscoveryNotifier(StorageService storage, List<Song> songs)
    : super(storage: storage, service: QQMusicDiscoveryService()) {
    state = QQMusicDiscoveryState(
      tab: QQMusicDiscoveryTab.songs,
      songs: songs,
      hasMore: false,
    );
  }

  @override
  Future<void> setTab(QQMusicDiscoveryTab tab) async {}
}

Widget _app({required Widget child, double bottomPadding = 0}) {
  return MaterialApp(
    theme: AppTheme.lightTheme(AppPalette.inkwash.light),
    builder: (context, appChild) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(padding: EdgeInsets.only(bottom: bottomPadding)),
      child: appChild!,
    ),
    home: child,
  );
}

List<Override> _allSongsOverrides(StorageService storage, Song? currentSong) {
  return [
    storageServiceProvider.overrideWithValue(storage),
    currentSongProvider.overrideWith(
      (ref) => currentSong == null
          ? const Stream.empty()
          : Stream.value(currentSong),
    ),
    playbackStateStreamProvider.overrideWith((ref) => const Stream.empty()),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('AllSongsTab locates a distant song using the real row extent', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final songs = List<Song>.generate(200, _song);
    await tester.pumpWidget(
      ProviderScope(
        overrides: _allSongsOverrides(_MemoryStorageService(songs), songs[120]),
        child: _app(child: const Scaffold(body: AllSongsTab())),
      ),
    );
    await tester.pumpAndSettle();

    final listView = tester.widget<ListView>(find.byType(ListView));
    expect(listView.itemExtent, 60);
    expect(
      listView.itemExtent,
      SongTile.listItemExtent(tester.element(find.byType(ListView))),
    );

    await tester.tap(find.byTooltip('定位当前播放'));
    await tester.pumpAndSettle();

    final targetTile = find.widgetWithText(SongTile, 'Song 120');
    expect(targetTile, findsOneWidget);
    final listRect = tester.getRect(find.byType(ListView));
    final targetRect = tester.getRect(targetTile);
    expect(
      (targetRect.center.dy - listRect.center.dy).abs(),
      lessThanOrEqualTo(2.1),
      reason: 'Only the list’s 2dp top padding may offset the centered row.',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'AllSongsTab controls are touch-sized on mobile and compact on desktop',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: _allSongsOverrides(
            _MemoryStorageService([_song(0)]),
            null,
          ),
          child: _app(child: const Scaffold(body: AllSongsTab())),
        ),
      );
      await tester.pumpAndSettle();

      ConstrainedBox pillConstraints() => tester.widget<ConstrainedBox>(
        find.descendant(
          of: find.widgetWithText(ActionPillButton, '播放全部'),
          matching: find.byType(ConstrainedBox),
        ),
      );

      ConstrainedBox sortConstraints() {
        final sortButton = find.ancestor(
          of: find.text('添加时间'),
          matching: find.byType(InkWell),
        );
        return tester.widget<ConstrainedBox>(
          find.descendant(
            of: sortButton,
            matching: find.byType(ConstrainedBox),
          ),
        );
      }

      expect(pillConstraints().constraints.minHeight, 48);
      expect(sortConstraints().constraints.minHeight, 48);

      await tester.tap(find.byTooltip('排序与更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('批量管理（多选）'));
      await tester.pumpAndSettle();

      const selectionTooltips = ['退出多选', '全选', '批量收藏', '添加到歌单', '从曲库移除'];
      Finder selectionButton(String tooltip) => find.ancestor(
        of: find.byTooltip(tooltip),
        matching: find.byType(IconButton),
      );
      for (final tooltip in selectionTooltips) {
        final finder = selectionButton(tooltip);
        final button = tester.widget<IconButton>(finder);
        expect(button.constraints?.minWidth, 48, reason: tooltip);
        expect(button.constraints?.minHeight, 48, reason: tooltip);
        expect(tester.getSize(finder).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(finder).height, greaterThanOrEqualTo(48));
      }

      tester.view.physicalSize = const Size(1100, 720);
      await tester.pumpAndSettle();
      for (final tooltip in selectionTooltips) {
        final button = tester.widget<IconButton>(selectionButton(tooltip));
        expect(button.constraints?.minWidth, 40, reason: tooltip);
        expect(button.constraints?.minHeight, 40, reason: tooltip);
      }

      await tester.tap(find.byTooltip('退出多选'));
      await tester.pumpAndSettle();
      expect(pillConstraints().constraints.minHeight, 36);
      expect(sortConstraints().constraints.minHeight, 36);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('QQ discovery list scrolls its final content above MiniPlayer', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final storage = _MemoryStorageService();
    final songs = List<Song>.generate(12, _song);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          qqMusicDiscoveryProvider.overrideWith(
            (ref) => _FixedDiscoveryNotifier(storage, songs),
          ),
          currentSongProvider.overrideWith((ref) => Stream.value(_song(999))),
          playbackStateStreamProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
          playbackProgressStreamProvider.overrideWith(
            (ref) => const Stream.empty(),
          ),
        ],
        child: _app(bottomPadding: 24, child: const QQMusicDiscoveryPage()),
      ),
    );
    await tester.pumpAndSettle();

    final listView = tester.widget<ListView>(find.byType(ListView));
    expect(listView.padding, const EdgeInsets.fromLTRB(12, 4, 12, 128));

    final controller = listView.controller!;
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();

    final miniPlayerRect = tester.getRect(find.byType(MiniPlayer));
    final lastSongRect = tester.getRect(
      find
          .ancestor(of: find.text('Song 011'), matching: find.byType(InkWell))
          .first,
    );
    final finalItemRect = tester.getRect(
      find
          .ancestor(of: find.text('没有更多结果了'), matching: find.byType(Padding))
          .first,
    );
    expect(lastSongRect.bottom, lessThanOrEqualTo(miniPlayerRect.top));
    expect(finalItemRect.bottom, lessThanOrEqualTo(miniPlayerRect.top));
    expect(tester.takeException(), isNull);
  });
}
