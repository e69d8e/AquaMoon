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
import 'package:aquamoon/views/widgets/glass_container.dart';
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
  _MemoryStorageService([List<Song> songs = const <Song>[]])
    : _songs = List<Song>.of(songs);

  final List<Song> _songs;

  @override
  List<Song> getAllSongs() => _songs;

  @override
  Future<void> deleteSongs(List<String> songIds) async {
    _songs.removeWhere((s) => songIds.contains(s.id));
  }

  @override
  Song? getSong(String id) {
    for (final song in _songs) {
      if (song.id == id) return song;
    }
    return null;
  }

  final List<String> _songManualOrder = [];
  final List<String> _favoritesManualOrder = [];
  String? _songSortTypeName;
  bool _songSortAscending = false;

  @override
  String? getSongSortTypeName() => _songSortTypeName;

  @override
  Future<void> saveSongSortTypeName(String name) async {
    _songSortTypeName = name;
  }

  @override
  bool getSongSortAscending() => _songSortAscending;

  @override
  Future<void> saveSongSortAscending(bool ascending) async {
    _songSortAscending = ascending;
  }

  @override
  List<String> getSongManualOrder() => _songManualOrder;

  @override
  Future<void> saveSongManualOrder(List<String> songIds) async {
    _songManualOrder
      ..clear()
      ..addAll(songIds);
  }

  @override
  List<String> getFavoritesManualOrder() => _favoritesManualOrder;

  @override
  Future<void> saveFavoritesManualOrder(List<String> songIds) async {
    _favoritesManualOrder
      ..clear()
      ..addAll(songIds);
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

    // 定位当前播放只保留一个裸图标，不再有磨砂按钮底托。
    final locateButton = find.byTooltip('定位当前播放');
    expect(
      find.ancestor(of: locateButton, matching: find.byType(GlassContainer)),
      findsNothing,
    );
    expect(tester.getSize(locateButton), const Size(40, 40));

    await tester.tap(locateButton);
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
    'AllSongsTab top controls are compact icon buttons on mobile and desktop',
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

      const iconTooltips = ['播放全部', '随机播放', '拖动排序', '批量选择'];
      for (final tooltip in iconTooltips) {
        expect(find.byTooltip(tooltip), findsOneWidget, reason: tooltip);
      }
      expect(find.byTooltip('排序方式：添加时间'), findsOneWidget);
      expect(find.byTooltip('更多操作'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.byType(ActionPillButton), findsNothing);

      // 顶部操作改用 40x40 的纯图标按钮，不再是整行大按钮。
      for (final tooltip in [
        ...iconTooltips,
        '排序方式：添加时间',
        '更多操作',
      ]) {
        expect(
          tester.getSize(find.byTooltip(tooltip)).height,
          lessThanOrEqualTo(40),
          reason: tooltip,
        );
      }

      // 排序菜单仍然可用，并新增「手动排序」。
      await tester.tap(find.byTooltip('排序方式：添加时间'));
      await tester.pumpAndSettle();
      expect(find.text('手动排序'), findsOneWidget);
      await tester.tap(find.text('按添加时间'));
      await tester.pumpAndSettle();

      // 批量选择入口是图标按钮，进入后保留完整的多选操作条。
      await tester.tap(find.byTooltip('批量选择'));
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
      expect(find.byTooltip('播放全部'), findsOneWidget);
      expect(find.byTooltip('批量选择'), findsOneWidget);

      // 拖动排序入口：进入后显示提示条与每行的拖动手柄。
      await tester.tap(find.byTooltip('拖动排序'));
      await tester.pumpAndSettle();
      expect(find.text('拖动歌曲右侧手柄调整顺序'), findsOneWidget);
      expect(find.byIcon(Icons.drag_handle_rounded), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('拖动排序'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('AllSongsTab reorder mode drags a row and persists manual order', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final storage = _MemoryStorageService(List<Song>.generate(3, _song));
    await tester.pumpWidget(
      ProviderScope(
        overrides: _allSongsOverrides(storage, null),
        child: _app(child: const Scaffold(body: AllSongsTab())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('拖动排序'));
    await tester.pumpAndSettle();
    expect(find.text('拖动歌曲右侧手柄调整顺序'), findsOneWidget);
    expect(find.byIcon(Icons.drag_handle_rounded), findsNWidgets(3));

    final handle = find.byIcon(Icons.drag_handle_rounded).first;
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.moveBy(const Offset(0, 130));
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(storage.getSongSortTypeName(), 'manual');
    expect(storage.getSongManualOrder(), ['song-1', 'song-0', 'song-2']);
    final titles = tester
        .widgetList<SongTile>(find.byType(SongTile))
        .map((tile) => tile.song.title)
        .toList();
    expect(titles, ['Song 001', 'Song 000', 'Song 002']);

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('拖动排序'), findsOneWidget);
  });

  testWidgets('AllSongsTab batch selection deletes only checked songs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final storage = _MemoryStorageService(List<Song>.generate(3, _song));
    await tester.pumpWidget(
      ProviderScope(
        overrides: _allSongsOverrides(storage, null),
        child: _app(child: const Scaffold(body: AllSongsTab())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('批量选择'));
    await tester.pumpAndSettle();
    expect(find.text('已选 0 首'), findsOneWidget);

    await tester.tap(find.text('Song 000'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 首'), findsOneWidget);

    await tester.tap(find.byTooltip('从曲库移除'));
    await tester.pumpAndSettle();
    expect(find.text('批量移除'), findsOneWidget);
    await tester.tap(find.text('确认移除'));
    await tester.pumpAndSettle();

    expect(find.text('Song 000'), findsNothing);
    expect(find.byType(SongTile), findsNWidgets(2));
    expect(storage.getAllSongs().map((s) => s.id), ['song-1', 'song-2']);
  });

  testWidgets('AllSongsTab select-all toggles off without leaving selection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final storage = _MemoryStorageService(List<Song>.generate(3, _song));
    await tester.pumpWidget(
      ProviderScope(
        overrides: _allSongsOverrides(storage, null),
        child: _app(child: const Scaffold(body: AllSongsTab())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('批量选择'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('全选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 3 首'), findsOneWidget);
    expect(find.byTooltip('取消全选'), findsOneWidget);

    await tester.tap(find.byTooltip('取消全选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 0 首'), findsOneWidget);
    expect(find.byTooltip('全选'), findsOneWidget);

    // 取消全选后仍然可以再次全选。
    await tester.tap(find.byTooltip('全选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 3 首'), findsOneWidget);
  });

  testWidgets('AllSongsTab reorder mode scroll does not collapse search bar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final storage = _MemoryStorageService(List<Song>.generate(30, _song));
    await tester.pumpWidget(
      ProviderScope(
        overrides: _allSongsOverrides(storage, null),
        child: _app(child: const Scaffold(body: AllSongsTab())),
      ),
    );
    await tester.pumpAndSettle();

    final expandedHeight = tester
        .getSize(find.byType(CollapsibleSection))
        .height;
    expect(expandedHeight, greaterThan(60));

    // 基线：普通模式下向下滚动会把搜索区折叠（高度收为 0）。
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(CollapsibleSection)).height, 0);

    // 回到顶部重新展开搜索区，再进入拖动排序。
    tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position
        .jumpTo(0);
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(CollapsibleSection)).height,
      expandedHeight,
    );

    await tester.tap(find.byTooltip('拖动排序'));
    await tester.pumpAndSettle();
    expect(find.text('拖动歌曲右侧手柄调整顺序'), findsOneWidget);

    final reorderScrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(ReorderableListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    reorderScrollable.position.jumpTo(300);
    await tester.pumpAndSettle();

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    // 退出排序后搜索区应仍保持展开，而不是被滚动折叠。
    expect(find.byType(CollapsibleSection), findsOneWidget);
    expect(
      tester.getSize(find.byType(CollapsibleSection)).height,
      expandedHeight,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('AllSongsTab has no pull-to-refresh', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final storage = _MemoryStorageService(List<Song>.generate(3, _song));
    await tester.pumpWidget(
      ProviderScope(
        overrides: _allSongsOverrides(storage, null),
        child: _app(child: const Scaffold(body: AllSongsTab())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(RefreshIndicator), findsNothing);
  });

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
