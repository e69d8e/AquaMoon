import 'package:flutter_test/flutter_test.dart';

import 'package:aquamoon/core/theme/source_colors.dart';
import 'package:aquamoon/core/utils/song_order.dart';
import 'package:aquamoon/core/utils/song_query.dart';
import 'package:aquamoon/models/song.dart';

Song _song(
  String id, {
  String title = 't',
  String artist = 'a',
  String album = '',
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    album: album,
    durationMs: 1000,
    filePath: '/tmp/$id.mp3',
    dateAdded: DateTime(2024),
  );
}

void main() {
  group('songMatchesQuery', () {
    final song = _song(
      '1',
      title: 'Moon River',
      artist: 'Audrey',
      album: 'Breakfast',
    );

    test('空关键词匹配所有歌曲', () {
      expect(songMatchesQuery(song, ''), isTrue);
    });

    test('标题、歌手、专辑大小写不敏感匹配', () {
      expect(songMatchesQuery(song, 'moon'), isTrue);
      expect(songMatchesQuery(song, 'audrey'), isTrue);
      expect(songMatchesQuery(song, 'breakfast'), isTrue);
      expect(songMatchesQuery(song, 'river'), isTrue);
    });

    test('无匹配返回 false', () {
      expect(songMatchesQuery(song, 'lunch'), isFalse);
    });
  });

  group('applyManualSongOrder', () {
    final songs = [_song('a'), _song('b'), _song('c')];

    test('按 order 的 id 顺序重排', () {
      final result = applyManualSongOrder(songs, ['c', 'a', 'b']);
      expect(result.map((s) => s.id).toList(), ['c', 'a', 'b']);
    });

    test('order 中不存在的 id 被忽略，未列出的歌曲保持原顺序排末尾', () {
      final result = applyManualSongOrder(songs, ['ghost', 'b']);
      expect(result.map((s) => s.id).toList(), ['b', 'a', 'c']);
    });

    test('空 order 或少于两首歌时原样返回', () {
      expect(identical(applyManualSongOrder(songs, []), songs), isTrue);
      final one = [_song('a')];
      expect(identical(applyManualSongOrder(one, ['a']), one), isTrue);
    });

    test('重复 id 只取第一次出现的位置', () {
      final result = applyManualSongOrder(songs, ['b', 'b', 'a']);
      expect(result.map((s) => s.id).toList(), ['b', 'a', 'c']);
    });
  });

  group('onlineSourceColor', () {
    test('各来源颜色互不相同且未知来源回退', () {
      final colors = [
        onlineSourceColor('QQ音乐'),
        onlineSourceColor('网易云音乐'),
        onlineSourceColor('Apple Music'),
        onlineSourceColor('LRCLIB'),
      ];
      expect(colors.toSet().length, 4);
      expect(onlineSourceColor('unknown'), isNot(colors.first));
    });
  });
}
