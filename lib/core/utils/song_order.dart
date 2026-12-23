import '../../models/song.dart';

/// 按用户拖拽排序保存的 id 顺序重排歌曲列表。
///
/// - [order] 里已经不存在于 [songs] 的 id 会被忽略；
/// - 不在 [order] 里的歌曲（例如新加入曲库/收藏的歌）保持原有相对顺序
///   排在末尾，不会因为排序被隐藏。
List<Song> applyManualSongOrder(List<Song> songs, List<String> order) {
  if (order.isEmpty || songs.length < 2) return songs;

  final rank = <String, int>{};
  for (var i = 0; i < order.length; i++) {
    rank.putIfAbsent(order[i], () => i);
  }

  final indices = List<int>.generate(songs.length, (i) => i);
  indices.sort((a, b) {
    final rankA = rank[songs[a].id];
    final rankB = rank[songs[b].id];
    if (rankA == null && rankB == null) return a.compareTo(b);
    if (rankA == null) return 1;
    if (rankB == null) return -1;
    return rankA.compareTo(rankB);
  });
  return [for (final index in indices) songs[index]];
}
