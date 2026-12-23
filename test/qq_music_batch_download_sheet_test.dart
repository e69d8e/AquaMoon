import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aquamoon/models/qq_music_discovery.dart';
import 'package:aquamoon/models/song.dart';
import 'package:aquamoon/views/widgets/qq_music_batch_download_sheet.dart';

void main() {
  Song song(String mid, String title) => Song(
    id: 'qq_$mid',
    title: title,
    artist: '周杰伦',
    album: '我很忙',
    durationMs: 239000,
    filePath: 'qqmusic://$mid',
    dateAdded: DateTime(2026, 1, 1),
    source: SongSource.online,
    qqSongMid: mid,
  );

  testWidgets('批量下载可取消曲目并统一指定音质', (tester) async {
    QQMusicBatchDownloadSelection? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () async {
                selection = await showQQMusicBatchDownloadSheet(
                  context,
                  songs: [song('a', '青花瓷'), song('b', '东风破')],
                  initialQuality: QQMusicStreamQuality.high,
                  directoryLabel: '/downloads',
                );
              },
              child: const Text('打开批量下载'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开批量下载'));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 / 2 首 · 保存到 /downloads'), findsOneWidget);
    expect(find.text('下载 2 首'), findsOneWidget);

    await tester.tap(find.text('东风破'));
    await tester.pump();
    expect(find.text('下载 1 首'), findsOneWidget);

    await tester.tap(find.text('下载音质'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('标准 · 128K MP3').last);
    await tester.pumpAndSettle();
    expect(find.text('标准 · 128K MP3'), findsOneWidget);

    await tester.tap(find.text('下载 1 首'));
    await tester.pumpAndSettle();

    expect(selection, isNotNull);
    expect(selection!.songs.map((item) => item.title), ['青花瓷']);
    expect(selection!.quality, QQMusicStreamQuality.standard);
  });

  testWidgets('清空选择后不能提交空批次，全选可恢复', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => showQQMusicBatchDownloadSheet(
                context,
                songs: [song('a', '青花瓷')],
                initialQuality: QQMusicStreamQuality.high,
                directoryLabel: '/downloads',
              ),
              child: const Text('打开批量下载'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开批量下载'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空'));
    await tester.pump();

    final disabled = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '下载 0 首'),
    );
    expect(disabled.onPressed, isNull);

    await tester.tap(find.text('全选'));
    await tester.pump();
    final enabled = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '下载 1 首'),
    );
    expect(enabled.onPressed, isNotNull);
  });
}
