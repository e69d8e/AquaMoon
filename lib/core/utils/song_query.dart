import '../../models/song.dart';

/// 歌曲列表通用关键词匹配：按标题、歌手、专辑进行大小写不敏感子串过滤。
///
/// [normalizedQuery] 需由调用方预先 trim 并转小写，避免在循环里重复转换。
bool songMatchesQuery(Song song, String normalizedQuery) {
  if (normalizedQuery.isEmpty) return true;
  return song.title.toLowerCase().contains(normalizedQuery) ||
      song.artist.toLowerCase().contains(normalizedQuery) ||
      song.album.toLowerCase().contains(normalizedQuery);
}
