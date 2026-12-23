import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_toast.dart';
import '../../../models/song.dart';
import '../../../providers/audio_provider.dart';
import '../../../providers/playlist_provider.dart';
import '../../../providers/qq_music_download_provider.dart';
import '../../../providers/qq_music_provider.dart';
import '../../online_search/online_search_page.dart';
import '../../widgets/debounced_search_field.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/locate_playing_button.dart';
import '../../widgets/qq_music_auth_dialog.dart';
import '../../widgets/qq_music_sync_helpers.dart';
import '../../widgets/song_tile.dart';
import '../../widgets/ui_helpers.dart';

class FavoritesTab extends ConsumerStatefulWidget {
  const FavoritesTab({super.key});

  @override
  ConsumerState<FavoritesTab> createState() => _FavoritesTabState();
}

class _FavoritesTabState extends ConsumerState<FavoritesTab>
    with SingleTickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey<DebouncedSearchFieldState> _searchFieldKey = GlobalKey();

  /// 列表向前滚动时收起搜索框，回滑或回到顶部时恢复；
  /// 搜索框 State 始终保留在树中，不会丢失输入内容与焦点。
  late final AnimationController _searchBarController;
  late final CurvedAnimation _searchBarAnimation;
  bool _searchCollapsed = false;
  double _lastScrollOffset = 0;
  final Set<String> _selectedIds = {};
  bool _inSelectionMode = false;
  bool _reorderMode = false;
  bool _isLocating = false;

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

  @override
  void dispose() {
    _scrollController.removeListener(_handleScroll);
    _searchBarAnimation.dispose();
    _searchBarController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final offset = _scrollController.offset;
    final delta = offset - _lastScrollOffset;
    _lastScrollOffset = offset;

    // 多选/拖动排序模式下顶部换成操作栏，不参与搜索框折叠；
    // 定位动画期间也保持不变，否则视口高度变化会让居中目标偏移。
    if (_inSelectionMode || _reorderMode || _isLocating) return;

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
    // 拖动排序针对完整收藏列表，进入时清空搜索筛选。
    if (ref.read(favoritesSearchQueryProvider).isNotEmpty) {
      _searchFieldKey.currentState?.clear();
    }
  }

  void _exitReorderMode() {
    setState(() => _reorderMode = false);
  }

  /// 拖动结束后把当前顺序保存为收藏的固定顺序（无需额外的排序字段）。
  void _handleReorder(List<Song> songs, int oldIndex, int newIndex) {
    if (oldIndex == newIndex || oldIndex < 0 || oldIndex >= songs.length) {
      return;
    }
    final reordered = List<Song>.of(songs);
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex.clamp(0, reordered.length), moved);
    final ids = [for (final song in reordered) song.id];

    ref.read(favoritesManualOrderProvider.notifier).state = ids;
    ref.read(storageServiceProvider).saveFavoritesManualOrder(ids);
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

  /// 批量下载仅针对选中且尚未匹配本地文件的 QQ 收藏。
  Future<void> _batchDownload(List<Song> songs) async {
    final downloadableIds = ref
        .read(unmatchedFavoritesProvider)
        .map((s) => s.id)
        .toSet();
    final targets = [
      for (final song in songs)
        if (_selectedIds.contains(song.id) && downloadableIds.contains(song.id))
          song,
    ];
    if (targets.isEmpty) {
      AppToast.show(context, '所选歌曲均已匹配本地音频');
      return;
    }
    setState(() {
      _inSelectionMode = false;
      _selectedIds.clear();
    });
    await _downloadQQFavorites(targets);
  }

  /// 一键下载所有尚未匹配到本地文件的 QQ 收藏，直接使用下载设置中的
  /// 默认音质。已有本地文件和正在下载的曲目都不会重复入队。
  Future<void> _downloadQQFavorites(List<Song> songs) async {
    if (songs.isEmpty) {
      AppToast.show(context, 'QQ 收藏均已匹配本地音频');
      return;
    }

    final quality = ref.read(qqMusicDownloadSettingsProvider).quality;
    AppToast.show(
      context,
      '已提交 ${songs.length} 首收藏 · ${quality.label}',
      icon: Icons.download_for_offline_outlined,
    );
    final result = await ref
        .read(qqMusicDownloadProvider.notifier)
        .enqueueAll(songs, quality: quality);
    if (!mounted) return;

    final summary = StringBuffer('收藏下载完成：成功 ${result.successCount} 首');
    if (result.failedCount > 0) summary.write('，失败 ${result.failedCount} 首');
    if (result.downgradedCount > 0) {
      summary.write('，${result.downgradedCount} 首实际音质有降级');
    }
    if (result.failedCount == 0 && result.directory != null) {
      summary.write('\n保存到 ${result.directory}');
    }
    AppToast.show(
      context,
      summary.toString(),
      icon: result.failedCount == 0
          ? Icons.download_done_rounded
          : Icons.error_outline_rounded,
      duration: const Duration(milliseconds: 4200),
      maxLines: 3,
    );
  }

  @override
  Widget build(BuildContext context) {
    final allFavorites = ref.watch(favoritesSongsProvider);
    final favorites = ref.watch(filteredFavoritesSongsProvider);
    final downloadableQQFavorites = ref.watch(unmatchedFavoritesProvider);
    final searchQuery = ref.watch(favoritesSearchQueryProvider);
    final trimmedQuery = searchQuery.trim();
    final qqMeta = ref.watch(
      qqMusicFavoritesProvider.select(
        (s) => (
          isBound: s.isBound,
          isSyncing: s.isSyncing,
          syncError: s.syncError,
          displayLabel: s.config.displayLabel,
          localMatchedCount: s.localMatchedCount,
        ),
      ),
    );
    // Only depend on the current song's id: full-object updates (e.g. the
    // syncSong broadcast after a favorite toggle) must not rebuild this page.
    final currentSongId = ref.watch(
      currentSongProvider.select((a) => a.valueOrNull?.id),
    );

    final theme = Theme.of(context);
    final isCurrentSongInList =
        currentSongId != null && favorites.any((s) => s.id == currentSongId);

    if (allFavorites.isEmpty) {
      return _buildEmptyState(context, theme, qqMeta);
    }

    return ResponsivePageContainer(
      child: Column(
        children: [
          // 搜索框独占一整行；图标操作、数量与更多菜单放到下一行。
          if (_inSelectionMode)
            _buildSelectionBar(context, favorites)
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
                      hintText: '搜索收藏歌曲、歌手、专辑...',
                      onQueryChanged: (val) {
                        ref
                                .read(favoritesSearchQueryProvider.notifier)
                                .state =
                            val;
                      },
                    ),
                    const SizedBox(height: 4),
                    _buildTopActionRow(
                      context,
                      favorites: favorites,
                      allFavorites: allFavorites,
                      searchQuery: searchQuery,
                      downloadableQQFavorites: downloadableQQFavorites,
                      isCurrentSongInList: isCurrentSongInList,
                    ),
                  ],
                ),
              ),
            ),

          if (qqMeta.syncError != null)
            QQMusicSyncErrorBanner(message: qqMeta.syncError!),

          Expanded(
            child: Stack(
              children: [
                if (favorites.isEmpty)
                  _buildSearchEmptyState(context, theme, trimmedQuery)
                else if (_reorderMode)
                  ReorderableListView.builder(
                    scrollController: _scrollController,
                    itemExtent: SongTile.listItemExtent(context),
                    padding: EdgeInsets.only(
                      top: 2,
                      bottom: MediaQuery.paddingOf(context).bottom + 104,
                    ),
                    buildDefaultDragHandles: false,
                    itemCount: favorites.length,
                    onReorderItem: (oldIndex, newIndex) =>
                        _handleReorder(favorites, oldIndex, newIndex),
                    proxyDecorator: (child, index, animation) =>
                        AnimatedBuilder(
                          animation: animation,
                          builder: (context, child) => Material(
                            elevation: 6 * animation.value,
                            color: Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                            child: child,
                          ),
                          child: child,
                        ),
                    itemBuilder: (context, index) {
                      final song = favorites[index];
                      return SongTile(
                        key: ValueKey('favorites_reorder_${song.id}'),
                        song: song,
                        contextQueue: favorites,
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
                    itemCount: favorites.length,
                    itemBuilder: (context, index) {
                      final song = favorites[index];
                      return SongTile(
                        song: song,
                        contextQueue: favorites,
                        index: index,
                        selectionMode: _inSelectionMode,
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
                          _scrollToCurrentPlaying(currentSongId, favorites),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 顶部纯图标操作行：播放全部 / 随机 / 一键下载 / 拖动排序 / 批量选择，
  /// 右侧是收藏数量与更多菜单。
  Widget _buildTopActionRow(
    BuildContext context, {
    required List<Song> favorites,
    required List<Song> allFavorites,
    required String searchQuery,
    required List<Song> downloadableQQFavorites,
    required bool isCurrentSongInList,
  }) {
    final theme = Theme.of(context);
    final appColors = AppColors.of(context);
    final isSearching = searchQuery.trim().isNotEmpty;
    final qqMeta = ref.watch(
      qqMusicFavoritesProvider.select(
        (s) => (
          isBound: s.isBound,
          isSyncing: s.isSyncing,
          displayLabel: s.config.displayLabel,
          localMatchedCount: s.localMatchedCount,
        ),
      ),
    );

    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        runSpacing: 2,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TopBarIconButton(
                icon: Icons.play_arrow_rounded,
                tooltip: '播放全部',
                color: theme.colorScheme.primary,
                onPressed: favorites.isEmpty
                    ? null
                    : () => ref
                          .read(audioControllerProvider)
                          .playSong(favorites.first, queue: favorites),
              ),
              TopBarIconButton(
                icon: Icons.shuffle_rounded,
                tooltip: '随机播放',
                onPressed: favorites.isEmpty
                    ? null
                    : () {
                        final shuffled = List<Song>.from(favorites)
                          ..shuffle();
                        ref
                            .read(audioControllerProvider)
                            .playSong(shuffled.first, queue: shuffled);
                      },
              ),
              if (downloadableQQFavorites.isNotEmpty)
                TopBarIconButton(
                  icon: Icons.download_for_offline_outlined,
                  tooltip: '一键下载 QQ 收藏',
                  onPressed: () =>
                      _downloadQQFavorites(downloadableQQFavorites),
                ),
              TopBarIconButton(
                icon: Icons.swap_vert_rounded,
                tooltip: '拖动排序',
                onPressed: favorites.isEmpty ? null : _enterReorderMode,
              ),
              TopBarIconButton(
                icon: Icons.checklist_rounded,
                tooltip: '批量选择',
                onPressed: favorites.isEmpty
                    ? null
                    : () => _enterSelectionMode(),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 收藏歌曲数从搜索框右侧移到操作行。
              Icon(
                Icons.favorite_rounded,
                size: 14,
                color: appColors.favorite.withValues(alpha: 0.90),
              ),
              const SizedBox(width: 4),
              Text(
                isSearching
                    ? '${favorites.length}/${allFavorites.length}'
                    : '${allFavorites.length}',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              PopupMenuButton<String>(
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                tooltip: '收藏操作',
                position: PopupMenuPosition.under,
                padding: EdgeInsets.zero,
                style: IconButton.styleFrom(
                  minimumSize: const Size(40, 40),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
                onSelected: (value) {
                  final currentSongId = ref
                      .read(currentSongProvider)
                      .valueOrNull
                      ?.id;
                  switch (value) {
                    case 'play_all':
                      if (favorites.isEmpty) return;
                      ref
                          .read(audioControllerProvider)
                          .playSong(favorites.first, queue: favorites);
                      break;
                    case 'play_shuffled':
                      if (favorites.isEmpty) return;
                      final shuffled = List<Song>.from(favorites)..shuffle();
                      ref
                          .read(audioControllerProvider)
                          .playSong(shuffled.first, queue: shuffled);
                      break;
                    case 'qq_download':
                      _downloadQQFavorites(downloadableQQFavorites);
                      break;
                    case 'locate':
                      if (currentSongId != null) {
                        _scrollToCurrentPlaying(currentSongId, favorites);
                      }
                      break;
                    case 'qq_sync':
                      if (!qqMeta.isSyncing) {
                        triggerQQMusicSync(context, ref);
                      }
                      break;
                    case 'qq_account':
                    case 'qq_connect':
                      QQMusicAuthDialog.show(context);
                      break;
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem<String>(
                    enabled: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          isSearching
                              ? '匹配到 ${favorites.length} 首 / 共 ${allFavorites.length} 首'
                              : '收藏共 ${allFavorites.length} 首',
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (qqMeta.isBound) ...[
                          const SizedBox(height: 2),
                          Text(
                            'QQ音乐 · ${qqMeta.displayLabel}'
                            '${qqMeta.localMatchedCount > 0 ? ' (本地 ${qqMeta.localMatchedCount})' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const PopupMenuDivider(),
                  if (favorites.isNotEmpty) ...[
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
                  ],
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
                  if (downloadableQQFavorites.isNotEmpty)
                    const PopupMenuItem(
                      value: 'qq_download',
                      child: Row(
                        children: [
                          Icon(Icons.download_for_offline_outlined, size: 18),
                          SizedBox(width: 10),
                          Text('一键下载 QQ 收藏'),
                        ],
                      ),
                    ),
                  if (qqMeta.isBound) ...[
                    PopupMenuItem(
                      value: 'qq_sync',
                      enabled: !qqMeta.isSyncing,
                      child: Row(
                        children: [
                          if (qqMeta.isSyncing)
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          else
                            const Icon(Icons.sync_rounded, size: 18),
                          const SizedBox(width: 10),
                          Text(qqMeta.isSyncing ? '正在同步...' : '同步 QQ 音乐收藏'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'qq_account',
                      child: Row(
                        children: [
                          Icon(Icons.account_circle_outlined, size: 18),
                          SizedBox(width: 10),
                          Text('QQ 音乐账号配置'),
                        ],
                      ),
                    ),
                  ] else
                    const PopupMenuItem(
                      value: 'qq_connect',
                      child: Row(
                        children: [
                          Icon(Icons.add_link_rounded, size: 18),
                          SizedBox(width: 10),
                          Text('接入 QQ 音乐收藏'),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSelectionBar(BuildContext context, List<Song> favorites) {
    final theme = Theme.of(context);
    final controlTargetSize = MediaQuery.sizeOf(context).width >= 720
        ? 40.0
        : 48.0;
    final selectedCount = _selectedIds.length;
    final selectedSongs = favorites
        .where((s) => _selectedIds.contains(s.id))
        .toList(growable: false);
    final allSelected =
        favorites.isNotEmpty && favorites.every((s) => _selectedIds.contains(s.id));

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
      child: Row(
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
            onPressed: favorites.isEmpty ? null : () => _selectAll(favorites),
          ),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.download_for_offline_outlined, size: 20),
            tooltip: '批量下载',
            constraints: BoxConstraints(
              minWidth: controlTargetSize,
              minHeight: controlTargetSize,
            ),
            onPressed: selectedSongs.isEmpty
                ? null
                : () => _batchDownload(favorites),
          ),
        ],
      ),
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

  Widget _buildSearchEmptyState(
    BuildContext context,
    ThemeData theme,
    String query,
  ) {
    return SongSearchEmptyState(
      message: '收藏中未找到「$query」相关歌曲',
      onClearSearch: () => _searchFieldKey.currentState?.clear(),
      onSecondaryAction: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => OnlineSearchPage(initialQuery: query),
          ),
        );
      },
      secondaryLabel: '全网在线检索「$query」',
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    ThemeData theme,
    ({
      bool isBound,
      bool isSyncing,
      String? syncError,
      String displayLabel,
      int localMatchedCount,
    })
    qqMeta,
  ) {
    if (qqMeta.isSyncing) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              '正在同步 QQ 音乐「我喜欢」歌单...',
              style: TextStyle(
                fontSize: 14,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    if (qqMeta.isBound) {
      return EmptyStateView(
        icon: qqMeta.syncError != null
            ? Icons.cloud_off_rounded
            : Icons.favorite_border_rounded,
        title: qqMeta.syncError != null ? '同步 QQ 音乐收藏遇到问题' : '「我喜欢」歌单暂无歌曲',
        subtitle: qqMeta.syncError ?? '已连接 ${qqMeta.displayLabel}，可刷新同步或检查账号配置',
        actions: [
          FilledButton.icon(
            onPressed: () => triggerQQMusicSync(context, ref),
            icon: const Icon(Icons.sync_rounded, size: 18),
            label: const Text('立即同步'),
          ),
          OutlinedButton.icon(
            onPressed: () => QQMusicAuthDialog.show(context),
            icon: const Icon(Icons.settings_outlined, size: 18),
            label: const Text('账号配置'),
          ),
        ],
      );
    }

    return EmptyStateView(
      icon: Icons.favorite_border_rounded,
      title: '接入 QQ 音乐「我喜欢」',
      subtitle: '绑定 QQ 号或歌单链接同步你的收藏，自动关联本地无损音频，未下载曲目支持在线流式播放',
      actions: [
        FilledButton.icon(
          onPressed: () => QQMusicAuthDialog.show(context),
          icon: const Icon(Icons.add_link_rounded, size: 19),
          label: const Text('连接 QQ 音乐收藏'),
        ),
      ],
    );
  }
}
