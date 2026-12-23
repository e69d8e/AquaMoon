import 'package:flutter/material.dart';

import '../../core/utils/formatters.dart';
import '../../models/qq_music_discovery.dart';
import '../../models/song.dart';
import '../../providers/qq_music_download_provider.dart';
import 'qq_music_quality_picker.dart';
import 'song_artwork.dart';

class QQMusicBatchDownloadSelection {
  const QQMusicBatchDownloadSelection({
    required this.songs,
    required this.quality,
  });

  final List<Song> songs;
  final QQMusicStreamQuality quality;
}

/// 选择一批歌曲和统一音质。曲目默认全选，也可以逐首取消。
Future<QQMusicBatchDownloadSelection?> showQQMusicBatchDownloadSheet(
  BuildContext context, {
  required List<Song> songs,
  required QQMusicStreamQuality initialQuality,
  required String directoryLabel,
  bool hasCookie = false,
}) {
  return showModalBottomSheet<QQMusicBatchDownloadSelection>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.95,
      builder: (context, scrollController) => QQMusicBatchDownloadSheet(
        songs: songs,
        initialQuality: initialQuality,
        directoryLabel: directoryLabel,
        hasCookie: hasCookie,
        scrollController: scrollController,
      ),
    ),
  );
}

class QQMusicBatchDownloadSheet extends StatefulWidget {
  const QQMusicBatchDownloadSheet({
    super.key,
    required this.songs,
    required this.initialQuality,
    required this.directoryLabel,
    required this.hasCookie,
    required this.scrollController,
  });

  final List<Song> songs;
  final QQMusicStreamQuality initialQuality;
  final String directoryLabel;
  final bool hasCookie;
  final ScrollController scrollController;

  @override
  State<QQMusicBatchDownloadSheet> createState() =>
      _QQMusicBatchDownloadSheetState();
}

class _QQMusicBatchDownloadSheetState extends State<QQMusicBatchDownloadSheet> {
  late final Set<String> _selectedKeys;
  late QQMusicStreamQuality _quality;

  @override
  void initState() {
    super.initState();
    _selectedKeys = widget.songs.map(QQMusicDownloadNotifier.keyFor).toSet();
    _quality = widget.initialQuality;
  }

  bool _isSelected(Song song) =>
      _selectedKeys.contains(QQMusicDownloadNotifier.keyFor(song));

  void _setSongSelected(Song song, bool selected) {
    final key = QQMusicDownloadNotifier.keyFor(song);
    setState(() {
      if (selected) {
        _selectedKeys.add(key);
      } else {
        _selectedKeys.remove(key);
      }
    });
  }

  Future<void> _pickQuality() async {
    final picked = await showQQMusicQualityPicker(
      context,
      title: '批量下载音质',
      subtitle: '本次选中的歌曲统一使用此音质',
      selected: _quality,
      hasCookie: widget.hasCookie,
    );
    if (picked == null || !mounted) return;
    setState(() => _quality = picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selectedCount = _selectedKeys.length;
    final allSelected = selectedCount == widget.songs.length;
    final noneSelected = selectedCount == 0;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '批量下载',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '已选 $selectedCount / ${widget.songs.length} 首 · 保存到 ${widget.directoryLabel}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
        ListTile(
          dense: true,
          leading: const Icon(Icons.high_quality_rounded),
          title: const Text('下载音质'),
          subtitle: Text(_quality.label),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: _pickQuality,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              Expanded(
                child: CheckboxListTile(
                  dense: true,
                  title: const Text('全选'),
                  controlAffinity: ListTileControlAffinity.leading,
                  tristate: true,
                  value: allSelected ? true : (noneSelected ? false : null),
                  onChanged: (_) {
                    setState(() {
                      if (allSelected) {
                        _selectedKeys.clear();
                      } else {
                        _selectedKeys.addAll(
                          widget.songs.map(QQMusicDownloadNotifier.keyFor),
                        );
                      }
                    });
                  },
                ),
              ),
              if (!noneSelected)
                TextButton(
                  onPressed: () => setState(_selectedKeys.clear),
                  child: const Text('清空'),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            controller: widget.scrollController,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            itemCount: widget.songs.length,
            itemBuilder: (context, index) {
              final song = widget.songs[index];
              return CheckboxListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                controlAffinity: ListTileControlAffinity.leading,
                secondary: SongArtwork(song: song, size: 42, borderRadius: 8),
                title: Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${song.artist} · ${Formatters.formatDuration(song.duration)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                value: _isSelected(song),
                onChanged: (selected) =>
                    _setSongSelected(song, selected ?? false),
              );
            },
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: noneSelected
                  ? null
                  : () {
                      final selectedSongs = widget.songs
                          .where(_isSelected)
                          .toList(growable: false);
                      Navigator.of(context).pop(
                        QQMusicBatchDownloadSelection(
                          songs: selectedSongs,
                          quality: _quality,
                        ),
                      );
                    },
              icon: const Icon(Icons.download_for_offline_outlined),
              label: Text('下载 $selectedCount 首'),
            ),
          ),
        ),
      ],
    );
  }
}
