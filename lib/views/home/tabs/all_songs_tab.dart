import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_toast.dart';
import '../../../models/playlist.dart';
import '../../../models/song.dart';
import '../../../providers/audio_provider.dart';
import '../../../providers/library_provider.dart';
import '../../../providers/playlist_provider.dart';
import '../../online_search/online_search_page.dart';
import '../../settings/settings_page.dart';
import '../../widgets/debounced_search_field.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/locate_playing_button.dart';
import '../../widgets/song_tile.dart';
import '../../widgets/ui_helpers.dart';

class AllSongsTab extends ConsumerStatefulWidget {
  const AllSongsTab({super.key});

  @override
  ConsumerState<AllSongsTab> createState() => _AllSongsTabState();
}

class _AllSongsTabState extends ConsumerState<AllSongsTab>
    with SingleTickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey<DebouncedSearchFieldState> _searchFieldKey = GlobalKey();
  final Set<String> _selectedIds = {};
  bool _inSelectionMode = false;
  bool _reorderMode = false;

  /// 列表向前滚动时收起顶部搜索与快捷行，回滑或回到顶部时恢复；
  /// 用 AnimationController 驱动 SizeTransition，让搜索框 State（文本、焦点）
  /// 始终保留在树中，不会被销毁。
  late final AnimationController _searchBarController;
  late final CurvedAnimation _searchBarAnimation;
  bool _searchCollapsed = false;
  double _lastScrollOffset = 0;
  bool _isLocating = false;

  bool get _selectionMode => _inSelectionMode;

  @override
  void initState() {
    super.initState();
    _searchBarController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      value: 1,
    );
    _searchBarAnimation = CurvedAnimation(
      parent: _searchBarController,
      curve: Curves.easeOutCubic,
    );
    _scrollController.addListener(_handleScroll);
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final offset = _scrollController.offset;
    final delta = offset - _lastScrollOffset;
    _lastScrollOffset = offset;

    // 多选 / 拖动排序模式下顶部换成操作栏，搜索框本就不可见，不参与折叠。
    // 定位滚动会改变列表位置，但不能同时折叠搜索栏、改变视口中心。
    if (_selectionMode || _reorderMode || _isLocating) return;

    if (offset <= 12) {
      _setSearchCollapsed(false);
    } else if (delta > 6 && offset > 24) {
      _setSearchCollapsed(true);
    } else if (delta < -6) {
      _setSearchCollapsed(false);
    }
  }

  void _setSearchCollapsed(bool collapsed) {
    if (_searchCollapsed == collapsed) return;
    _searchCollapsed = collapsed;
    if (collapsed) {
      _searchBarController.reverse();
    } else {
      _searchBarController.forward();
    }
  }

  void _enterSelectionMode([String? songId]) {
    _setSearchCollapsed(false);
    setState(() {
      _reorderMode = false;
      _inSelectionMode = true;
      if (songId != null) {
        _selectedIds.add(songId);
      }
    });
  }

  void _exitSelectionMode() {
    _setSearchCollapsed(false);
    setState(() {
      _inSelectionMode = false;
      _selectedIds.clear();
    });
  }

  void _enterReorderMode() {
    _setSearchCollapsed(false);
    setState(() {
      _inSelectionMode = false;
      _selectedIds.clear();
      _reorderMode = true;
    });
    // 拖动排序针对完整曲库，进入时清空搜索筛选。
    if (ref.read(searchQueryProvider).isNotEmpty) {
      _searchFieldKey.currentState?.clear();
    }
  }

  void _exitReorderMode() {
    setState(() => _reorderMode = false);
  }

  /// 拖动结束后把当前显示顺序保存为手动排序，并把排序字段切到「手动排序」。
  void _handleReorder(List<Song> songs, int oldIndex, int newIndex) {
    if (oldIndex == newIndex || oldIndex < 0 || oldIndex >= songs.length) {
      return;
    }
    final reordered = List<Song>.of(songs);
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex.clamp(0, reordered.length), moved);
    final ids = [for (final song in reordered) song.id];

    ref.read(songManualOrderProvider.notifier).state = ids;
    ref.read(sortTypeProvider.notifier).state = SongSortType.manual;
    final storage = ref.read(storageServiceProvider);
    storage.saveSongManualOrder(ids);
    storage.saveSongSortTypeName(SongSortType.manual.name);
  }

  void _toggleSelection(String songId) {
    setState(() {
      if (!_selectedIds.remove(songId)) {
        _selectedIds.add(songId);
      } else if (_selectedIds.isEmpty) {
        // 取消到空时自然退出多选模式。
        _inSelectionMode = false;
      }
    });
  }

  void _selectAll(List<Song> songs) {
    setState(() {
      final allSelected =
          songs.isNotEmpty && songs.every((s) => _selectedIds.contains(s.id));
      if (allSelected) {
        // 再次点击「全选」取消全选，保留多选工具栏。
        _selectedIds.clear();
        return;
      }
      for (final song in songs) {
        _selectedIds.add(song.id);
      }
    });
  }

  Future<void> _batchDelete(List<Song> songs) async {
    final selected = songs
        .where((s) => _selectedIds.contains(s.id))
        .toList(growable: false);
    if (selected.isEmpty) return;
    final confirmed = await showDestructiveConfirmDialog(
      context,
      title: '批量移除',
      message: '确定将 ${selected.length} 首歌曲从曲库移除吗？\n\n提示：设备中的本地原音频文件不会被删除。',
      confirmLabel: '确认移除',
      icon: Icons.delete_outline_rounded,
    );
    if (!confirmed) return;
    final library = ref.read(libraryNotifierProvider.notifier);
    final count = await library.deleteSongsByIds([
      for (final s in selected) s.id,
    ]);
    if (mounted) {
      AppToast.show(
        context,
        '已从曲库移除 $count 首歌曲',
        icon: Icons.delete_sweep_rounded,
      );
      _exitSelectionMode();
    }
  }

  Future<void> _batchFavorite(List<Song> songs, bool favorite) async {
    final library = ref.read(libraryNotifierProvider.notifier);
    final count = await library.setFavorites(_selectedIds.toList(), favorite);
    if (mounted) {
      AppToast.show(
        context,
        favorite ? '已收藏 $count 首歌曲' : '已取消收藏 $count 首歌曲',
        icon: favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
      );
      _exitSelectionMode();
    }
  }

  Future<void> _batchAddToPlaylist() async {
    final playlists = ref.read(playlistNotifierProvider);
    final selectedIds = _selectedIds.toList();
    if (playlists.isEmpty || selectedIds.isEmpty) {
      AppToast.show(
        context,
        playlists.isEmpty ? '暂无自定义歌单，请先在歌单页面创建' : '未选中歌曲',
        icon: Icons.info_outline_rounded,
      );
      return;
    }

    final chosen = await showDialog<Object>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('将 ${selectedIds.length} 首歌添加到歌单'),
        content: SizedBox(
          width: 300,
          height: 280,
          child: ListView.builder(
            itemCount: playlists.length,
            itemBuilder: (c, i) {
              final pl = playlists[i];
              return ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                title: Text(pl.name),
                subtitle: Text('${pl.songIds.length} 首歌曲'),
                trailing: const Icon(Icons.add_circle_outline_rounded),
                onTap: () => Navigator.pop(ctx, pl),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
        ],
      ),
    );

    if (chosen is! Playlist || !mounted) return;
    final playlistNotifier = ref.read(playlistNotifierProvider.notifier);
    await playlistNotifier.addSongsToPlaylist(chosen.id, selectedIds);
    if (mounted) {
      AppToast.show(
        context,
        '已添加 ${selectedIds.length} 首歌曲到《${chosen.name}》',
        icon: Icons.playlist_add_check_rounded,
      );
      _exitSelectionMode();
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleScroll);
    _searchBarAnimation.dispose();
    _searchBarController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// 多选模式下的顶部操作栏：全选、批量收藏、加入歌单、批量移除、退出。
  Widget _buildSelectionBar(BuildContext context, List<Song> songs) {
    final theme = Theme.of(context);
    final appColors = AppColors.of(context);
    final controlTargetSize = MediaQuery.sizeOf(context).width >= 720
        ? 40.0
        : 48.0;
    final selectedCount = _selectedIds.length;
    final selectedSongs = songs
        .where((s) => _selectedIds.contains(s.id))
        .toList(growable: false);
    final allFavorite =
        selectedSongs.isNotEmpty && selectedSongs.every((s) => s.isFavorite);
    final allSelected =
        songs.isNotEmpty && songs.every((s) => _selectedIds.contains(s.id));

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.25),
        ),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        runSpacing: 2,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                tooltip: '退出多选',
                constraints: BoxConstraints(
                  minWidth: controlTargetSize,
                  minHeight: controlTargetSize,
                ),
                onPressed: _exitSelectionMode,
              ),
              Text(
                '已选 $selectedCount 首',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: theme.colorScheme.primary,
                ),
              ),
              IconButton(
                icon: Icon(
                  allSelected
                      ? Icons.deselect_rounded
                      : Icons.select_all_rounded,
                  size: 20,
                ),
                tooltip: allSelected ? '取消全选' : '全选',
                constraints: BoxConstraints(
                  minWidth: controlTargetSize,
                  minHeight: controlTargetSize,
                ),
                onPressed: songs.isEmpty ? null : () => _selectAll(songs),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: Icon(
                  allFavorite
                      ? Icons.favorite_border_rounded
                      : Icons.favorite_rounded,
                  size: 20,
                  color: allFavorite ? null : appColors.favorite,
                ),
                tooltip: allFavorite ? '批量取消收藏' : '批量收藏',
                constraints: BoxConstraints(
                  minWidth: controlTargetSize,
                  minHeight: controlTargetSize,
                ),
                onPressed: selectedSongs.isEmpty
                    ? null
                    : () => _batchFavorite(songs, !allFavorite),
              ),
              IconButton(
                icon: const Icon(Icons.playlist_add_rounded, size: 20),
                tooltip: '添加到歌单',
                constraints: BoxConstraints(
                  minWidth: controlTargetSize,
                  minHeight: controlTargetSize,
                ),
                onPressed: selectedSongs.isEmpty ? null : _batchAddToPlaylist,
              ),
              IconButton(
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: theme.colorScheme.error,
                ),
                tooltip: '从曲库移除',
                constraints: BoxConstraints(
                  minWidth: controlTargetSize,
                  minHeight: controlTargetSize,
                ),
                onPressed: selectedSongs.isEmpty ? null : () => _batchDelete(songs),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTopActionRow(
    BuildContext context, {
    required List<Song> songs,
    required SongSortType sortType,
    required bool sortAscending,
    required String searchQuery,
    required int totalSongCount,
    required bool isCurrentSongInList,
  }) {
    final theme = Theme.of(context);
    final countText = searchQuery.isNotEmpty
        ? '${songs.length}/$totalSongCount'
        : '$totalSongCount';

    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        runSpacing: 2,
        children: [
          // 纯图标操作区：播放全部 / 随机 / 排序 / 拖动排序 / 批量选择。
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TopBarIconButton(
                icon: Icons.play_arrow_rounded,
                tooltip: '播放全部',
                color: theme.colorScheme.primary,
                onPressed: songs.isEmpty
                    ? null
                    : () => ref
                          .read(audioControllerProvider)
                          .playSong(songs.first, queue: songs),
              ),
              TopBarIconButton(
                icon: Icons.shuffle_rounded,
                tooltip: '随机播放',
                onPressed: songs.isEmpty
                    ? null
                    : () {
                        final shuffled = List<Song>.from(songs)..shuffle();
                        ref
                            .read(audioControllerProvider)
                            .playSong(shuffled.first, queue: shuffled);
                      },
              ),
              _buildSortMenuButton(sortType, sortAscending),
              TopBarIconButton(
                icon: Icons.swap_vert_rounded,
                tooltip: '拖动排序',
                onPressed: songs.isEmpty ? null : _enterReorderMode,
              ),
              TopBarIconButton(
                icon: Icons.checklist_rounded,
                tooltip: '批量选择',
                onPressed: songs.isEmpty ? null : () => _enterSelectionMode(),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 歌曲数量从搜索框右侧移到操作行，与收藏页保持一致。
              Icon(
                Icons.library_music_rounded,
                size: 14,
                color: theme.colorScheme.primary.withValues(alpha: 0.85),
              ),
              const SizedBox(width: 4),
              Text(
                countText,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              _buildMoreMenuButton(
                songs: songs,
                searchQuery: searchQuery,
                isCurrentSongInList: isCurrentSongInList,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSortMenuButton(SongSortType sortType, bool sortAscending) {
    final theme = Theme.of(context);
    return PopupMenuButton<String>(
      icon: Icon(
        Icons.sort_rounded,
        size: 20,
        color: theme.colorScheme.onSurfaceVariant,
      ),
      tooltip: '排序方式：${_sortLabel(sortType)}',
      position: PopupMenuPosition.under,
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        minimumSize: const Size(40, 40),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      onSelected: _handleSortSelection,
      itemBuilder: (context) => [
        _buildSortItem(
          SongSortType.dateAdded,
          '按添加时间',
          sortType,
          sortAscending,
        ),
        _buildSortItem(
          SongSortType.playCount,
          '按播放次数',
          sortType,
          sortAscending,
        ),
        _buildSortItem(
          SongSortType.title,
          '按歌曲名称',
          sortType,
          sortAscending,
        ),
        _buildSortItem(
          SongSortType.artist,
          '按歌手名字',
          sortType,
          sortAscending,
        ),
        _buildSortItem(
          SongSortType.duration,
          '按歌曲时长',
          sortType,
          sortAscending,
        ),
        _buildSortItem(SongSortType.manual, '手动排序', sortType, sortAscending),
      ],
    );
  }

  Widget _buildMoreMenuButton({
    required List<Song> songs,
    required String searchQuery,
    required bool isCurrentSongInList,
  }) {
    final theme = Theme.of(context);
    return PopupMenuButton<String>(
      icon: Icon(
        Icons.more_vert_rounded,
        size: 20,
        color: theme.colorScheme.onSurfaceVariant,
      ),
      tooltip: '更多操作',
      position: PopupMenuPosition.under,
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        minimumSize: const Size(40, 40),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      onSelected: (value) => _handleMenuSelection(value, songs),
      itemBuilder: (context) => [
        PopupMenuItem<String>(
          enabled: false,
          child: Text(
            searchQuery.isNotEmpty
                ? '匹配到 ${songs.length} 首'
                : '曲库共 ${songs.length} 首',
            style: TextStyle(
              fontSize: 12,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: 'play_all',
          child: Row(
            children: [
              Icon(Icons.play_arrow_rounded, size: 18),
              SizedBox(width: 10),
              Text('播放全部'),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'play_shuffled',
          child: Row(
            children: [
              Icon(Icons.shuffle_rounded, size: 18),
              SizedBox(width: 10),
              Text('随机播放'),
            ],
          ),
        ),
        if (isCurrentSongInList)
          const PopupMenuItem(
            value: 'locate',
            child: Row(
              children: [
                Icon(Icons.my_location_rounded, size: 18),
                SizedBox(width: 10),
                Text('定位当前播放'),
              ],
            ),
          ),
        const PopupMenuItem(
          value: 'rescan',
          child: Row(
            children: [
              Icon(Icons.refresh_rounded, size: 18),
              SizedBox(width: 10),
              Text('重新扫描曲库'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildReorderBar(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.22),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.swap_vert_rounded,
            size: 18,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '拖动歌曲右侧手柄调整顺序',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          TextButton(
            onPressed: _exitReorderMode,
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 36),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  Future<void> _scrollToCurrentPlaying(
    String currentSongId,
    List<Song> songs,
  ) async {
    final index = songs.indexWhere((s) => s.id == currentSongId);
    if (index >= 0 && _scrollController.hasClients) {
      final itemHeight = SongTile.listItemExtent(context);
      final viewportHeight = _scrollController.position.viewportDimension;
      final targetOffset =
          (index * itemHeight) - (viewportHeight / 2) + (itemHeight / 2);
      final clamped = targetOffset.clamp(
        0.0,
        _scrollController.position.maxScrollExtent,
      );

      AppToast.show(
        context,
        '已定位至第 ${index + 1} 首',
        icon: Icons.my_location_rounded,
      );

      _isLocating = true;
      try {
        await _scrollController.animateTo(
          clamped,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeOutCubic,
        );
      } finally {
        _isLocating = false;
      }
    }
  }

  String _sortLabel(SongSortType type) {
    switch (type) {
      case SongSortType.dateAdded:
        return '添加时间';
      case SongSortType.playCount:
        return '播放次数';
      case SongSortType.title:
        return '歌曲名称';
      case SongSortType.artist:
        return '歌手名字';
      case SongSortType.duration:
        return '歌曲时长';
      case SongSortType.manual:
        return '手动排序';
    }
  }

  PopupMenuItem<String> _buildSortItem(
    SongSortType type,
    String label,
    SongSortType currentType,
    bool ascending,
  ) {
    final theme = Theme.of(context);
    final isActive = currentType == type;
    return PopupMenuItem<String>(
      value: 'sort_${type.name}',
      child: Row(
        children: [
          SizedBox(
            width: 22,
            child: isActive
                ? Icon(
                    Icons.check_rounded,
                    size: 16,
                    color: theme.colorScheme.primary,
                  )
                : null,
          ),
          Text(label),
          const Spacer(),
          if (isActive)
            Icon(
              ascending
                  ? Icons.arrow_upward_rounded
                  : Icons.arrow_downward_rounded,
              size: 14,
              color: theme.colorScheme.onSurfaceVariant,
            ),
        ],
      ),
    );
  }

  void _handleSortSelection(String value) {
    final type = SongSortType.values.firstWhere(
      (t) => 'sort_${t.name}' == value,
    );
    final storage = ref.read(storageServiceProvider);
    if (ref.read(sortTypeProvider) == type) {
      // 手动排序没有升降序概念，重复点按不做切换。
      if (type == SongSortType.manual) return;
      final next = !ref.read(sortAscendingProvider);
      ref.read(sortAscendingProvider.notifier).state = next;
      storage.saveSongSortAscending(next);
    } else {
      ref.read(sortTypeProvider.notifier).state = type;
      storage.saveSongSortTypeName(type.name);
    }
  }

  /// Single dispatcher for the unified library menu: 'sort_*' values toggle
  /// the sort field (tap again to flip direction), the rest are actions.
  void _handleMenuSelection(String value, List<Song> songs) {
    if (value.startsWith('sort_')) {
      _handleSortSelection(value);
      return;
    }

    switch (value) {
      case 'play_all':
        if (songs.isEmpty) return;
        ref.read(audioControllerProvider).playSong(songs.first, queue: songs);
        break;
      case 'play_shuffled':
        if (songs.isEmpty) return;
        final shuffled = List<Song>.from(songs)..shuffle();
        ref
            .read(audioControllerProvider)
            .playSong(shuffled.first, queue: shuffled);
        break;
      case 'locate':
        final currentSongId = ref.read(currentSongProvider).valueOrNull?.id;
        if (currentSongId != null) {
          _scrollToCurrentPlaying(currentSongId, songs);
        }
        break;
      case 'multi_select':
        if (songs.isNotEmpty) _enterSelectionMode();
        break;
      case 'rescan':
        _rescanLibrary();
        break;
    }
  }

  Future<void> _rescanLibrary() async {
    try {
      final count = await ref
          .read(libraryNotifierProvider.notifier)
          .scanSystemMusicDirectory();
      if (mounted && count == 0) {
        AppToast.show(context, '未发现新歌曲', icon: Icons.done_all_rounded);
      }
    } on StoragePermissionDeniedException {
      if (mounted) {
        AppToast.show(
          context,
          '存储权限未授予，无法扫描',
          icon: Icons.error_outline_rounded,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Select individual scan fields instead of watching the whole LibraryState
    // so the progress updates during a scan don't rebuild the entire list.
    final isScanning = ref.watch(
      libraryNotifierProvider.select((s) => s.isScanning),
    );
    final scanProgressText = ref.watch(
      libraryNotifierProvider.select((s) => s.scanProgressText),
    );
    final scanProgressPercent = ref.watch(
      libraryNotifierProvider.select((s) => s.scanProgressPercent),
    );
    final songs = ref.watch(filteredSongsProvider);
    final totalSongCount = ref.watch(
      libraryNotifierProvider.select((s) => s.songs.length),
    );
    final searchQuery = ref.watch(searchQueryProvider);
    final sortType = ref.watch(sortTypeProvider);
    final sortAscending = ref.watch(sortAscendingProvider);
    final currentSongId = ref.watch(
      currentSongProvider.select((a) => a.valueOrNull?.id),
    );

    final theme = Theme.of(context);
    final isCurrentSongInList =
        currentSongId != null && songs.any((s) => s.id == currentSongId);

    return ResponsivePageContainer(
      child: Column(
        children: [
          // 顶部区：默认是「整行搜索框 + 图标操作行」；多选 / 拖动排序时
          // 换成对应的操作条。
          if (_selectionMode)
            _buildSelectionBar(context, songs)
          else if (_reorderMode)
            _buildReorderBar(context)
          else
            CollapsibleSection(
              animation: _searchBarAnimation,
              collapsed: _searchCollapsed,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DebouncedSearchField(
                      key: _searchFieldKey,
                      initialQuery: searchQuery,
                      hintText: '搜索音乐、歌手、专辑...',
                      onQueryChanged: (val) {
                        ref.read(searchQueryProvider.notifier).state = val;
                      },
                    ),
                    const SizedBox(height: 4),
                    _buildTopActionRow(
                      context,
                      songs: songs,
                      sortType: sortType,
                      sortAscending: sortAscending,
                      searchQuery: searchQuery,
                      totalSongCount: totalSongCount,
                      isCurrentSongInList: isCurrentSongInList,
                    ),
                  ],
                ),
              ),
            ),

        // Scanning Indicator Bar
        if (isScanning)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: theme.colorScheme.primary.withValues(alpha: 0.22),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        scanProgressText ?? '正在处理...',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                if (scanProgressPercent != null) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(value: scanProgressPercent),
                  ),
                ],
              ],
            ),
          ),

        // Songs List
        Expanded(
          child: Stack(
            children: [
              if (songs.isEmpty)
                _buildEmptyState(context, ref, searchQuery.isNotEmpty)
              else if (_reorderMode)
                ReorderableListView.builder(
                  scrollController: _scrollController,
                  itemExtent: SongTile.listItemExtent(context),
                  // 底部留白 = 底部导航栏(MediaQuery 抬升量)+ 迷你播放器。
                  padding: EdgeInsets.only(
                    top: 2,
                    bottom: MediaQuery.paddingOf(context).bottom + 104,
                  ),
                  buildDefaultDragHandles: false,
                  itemCount: songs.length,
                  onReorderItem: (oldIndex, newIndex) =>
                      _handleReorder(songs, oldIndex, newIndex),
                  proxyDecorator: (child, index, animation) {
                    return AnimatedBuilder(
                      animation: animation,
                      builder: (context, child) {
                        final t = Curves.easeInOut.transform(animation.value);
                        return Material(
                          elevation: 6 * t,
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                          child: child,
                        );
                      },
                      child: child,
                    );
                  },
                  itemBuilder: (context, index) {
                    final song = songs[index];
                    return SongTile(
                      key: ValueKey('all_songs_reorder_${song.id}'),
                      song: song,
                      contextQueue: songs,
                      index: index,
                      reorderMode: true,
                    );
                  },
                )
              else
                ListView.builder(
                  controller: _scrollController,
                  itemExtent: SongTile.listItemExtent(context),
                  // 底部留白 = 底部导航栏(MediaQuery 抬升量)+ 迷你播放器。
                  padding: EdgeInsets.only(
                    top: 2,
                    bottom: MediaQuery.paddingOf(context).bottom + 104,
                  ),
                  itemCount: songs.length,
                  itemBuilder: (context, index) {
                    final song = songs[index];
                    return SongTile(
                      song: song,
                      contextQueue: songs,
                      index: index,
                      selectionMode: _selectionMode,
                      isSelected: _selectedIds.contains(song.id),
                      onSelectionToggle: () => _toggleSelection(song.id),
                      onLongPress: () => _enterSelectionMode(song.id),
                    );
                  },
                ),
              if (isCurrentSongInList && !_reorderMode)
                Positioned(
                  right: 16,
                  bottom: MediaQuery.paddingOf(context).bottom + 98,
                  child: LocatePlayingButton(
                    onPressed: () =>
                        _scrollToCurrentPlaying(currentSongId, songs),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    WidgetRef ref,
    bool isSearching,
  ) {
    final searchQuery = ref.watch(searchQueryProvider);
    if (isSearching) {
      return SongSearchEmptyState(
        message: '本地曲库中未找到「$searchQuery」相关歌曲',
        onClearSearch: () => _searchFieldKey.currentState?.clear(),
        onSecondaryAction: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => OnlineSearchPage(initialQuery: searchQuery),
            ),
          );
        },
        secondaryLabel: '全网在线检索「$searchQuery」',
      );
    }

    return EmptyStateView(
      icon: Icons.music_note_rounded,
      title: '曲库暂无音乐',
      subtitle: '选择本地音频文件或扫描音乐目录，即可开启静心聆听',
      actions: [
        FilledButton.icon(
          onPressed: () =>
              ref.read(libraryNotifierProvider.notifier).importFiles(),
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('添加本地歌曲'),
        ),
        OutlinedButton.icon(
          onPressed: () {
            Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const SettingsPage()));
          },
          icon: const Icon(Icons.folder_open_rounded, size: 18),
          label: const Text('管理导入'),
        ),
      ],
    );
  }
}
