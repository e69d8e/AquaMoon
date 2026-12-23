import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:aquamoon/models/qq_music_config.dart';
import 'package:aquamoon/models/qq_music_discovery.dart';
import 'package:aquamoon/models/song.dart';
import 'package:aquamoon/providers/library_provider.dart';
import 'package:aquamoon/providers/qq_music_download_provider.dart';
import 'package:aquamoon/services/qq_music_download_notification_service.dart';
import 'package:aquamoon/services/qq_music_download_service.dart';
import 'package:aquamoon/services/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('download notification aggregation', () {
    test('combines finished, current and queued tasks into one snapshot', () {
      final notification = QQMusicDownloadNotification.aggregate([
        _item('done-1', QQMusicDownloadNotificationItemStatus.completed),
        _item('done-2', QQMusicDownloadNotificationItemStatus.completed),
        _item('failed', QQMusicDownloadNotificationItemStatus.failed),
        _item(
          'current',
          QQMusicDownloadNotificationItemStatus.downloading,
          title: '青花瓷',
          progress: 0.5,
        ),
        _item('queued', QQMusicDownloadNotificationItemStatus.queued),
      ]);

      expect(notification.title, '正在下载 3/5');
      expect(notification.text, '当前：青花瓷 · 70%');
      expect(notification.progressPercent, 70);
      expect(notification.finishedCount, 3);
      expect(notification.isActive, isTrue);
      expect(notification.toMethodArguments(), {
        'title': '正在下载 3/5',
        'text': '当前：青花瓷 · 70%',
        'isActive': true,
        'progressPercent': 70,
      });
    });

    test(
      'uses indeterminate progress when current content length is unknown',
      () {
        final notification = QQMusicDownloadNotification.aggregate([
          _item('done', QQMusicDownloadNotificationItemStatus.completed),
          _item(
            'current',
            QQMusicDownloadNotificationItemStatus.downloading,
            title: '未知长度',
          ),
          _item('queued', QQMusicDownloadNotificationItemStatus.queued),
        ]);

        expect(notification.title, '正在下载 1/3');
        expect(notification.text, '当前：未知长度');
        expect(notification.progressPercent, isNull);
        expect(
          notification.toMethodArguments().containsKey('progressPercent'),
          isTrue,
        );
      },
    );

    test('builds a success and failure summary after the queue drains', () {
      final notification = QQMusicDownloadNotification.aggregate([
        _item('done-1', QQMusicDownloadNotificationItemStatus.completed),
        _item('done-2', QQMusicDownloadNotificationItemStatus.completed),
        _item('failed', QQMusicDownloadNotificationItemStatus.failed),
      ]);

      expect(notification.title, '下载完成');
      expect(notification.text, '成功 2 首，失败 1 首');
      expect(notification.isActive, isFalse);
      expect(notification.progressPercent, isNull);
    });
  });

  group('download notification throttling', () {
    test('keeps only the latest progress frame inside the interval', () async {
      final sink = _RecordingNotificationSink();
      var now = DateTime(2026, 1, 1);
      final controller = QQMusicDownloadNotificationController(
        sink,
        now: () => now,
      );
      addTearDown(controller.dispose);

      controller.update(_activeNotification(progress: 0));
      await controller.settled;
      expect(sink.updates, hasLength(1));

      controller.update(_activeNotification(progress: 10));
      await controller.settled;
      expect(sink.updates, hasLength(1));

      now = now.add(const Duration(milliseconds: 749));
      controller.update(_activeNotification(progress: 20));
      await controller.settled;
      expect(sink.updates, hasLength(1));

      now = now.add(const Duration(milliseconds: 1));
      controller.flushPending();
      await controller.settled;
      expect(sink.updates, hasLength(2));
      expect(sink.updates.last.progressPercent, 20);
    });

    test('queued to downloading and final summary bypass throttling', () async {
      final sink = _RecordingNotificationSink();
      final controller = QQMusicDownloadNotificationController(sink);
      addTearDown(controller.dispose);
      final queued = QQMusicDownloadNotification.aggregate([
        _item('current', QQMusicDownloadNotificationItemStatus.queued),
      ]);
      final downloading = QQMusicDownloadNotification.aggregate([
        _item(
          'current',
          QQMusicDownloadNotificationItemStatus.downloading,
          progress: 0,
        ),
      ]);
      final laterProgress = QQMusicDownloadNotification.aggregate([
        _item(
          'current',
          QQMusicDownloadNotificationItemStatus.downloading,
          progress: 0.1,
        ),
      ]);
      final completed = QQMusicDownloadNotification.aggregate([
        _item('current', QQMusicDownloadNotificationItemStatus.completed),
      ]);

      controller.update(queued);
      controller.update(downloading);
      controller.update(laterProgress);
      controller.update(completed);
      await controller.settled;

      expect(sink.updates, [queued, downloading, completed]);
      controller.flushPending();
      await controller.settled;
      expect(sink.updates, hasLength(3));
    });

    test('sink failures are contained and do not block later calls', () async {
      final sink = _RecordingNotificationSink(throwOnUpdate: true);
      final controller = QQMusicDownloadNotificationController(sink);
      addTearDown(controller.dispose);

      controller.update(_activeNotification(progress: 0));
      controller.update(_activeNotification(progress: 100));
      await expectLater(controller.settled, completes);
      await expectLater(controller.cancel(), completes);
      expect(sink.updateAttempts, 1);
      expect(sink.cancelCount, 1);
    });
  });

  group('download notifier notification integration', () {
    late Directory tempDir;
    late StorageService storage;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp(
        'qq_download_notification_',
      );
      storage = StorageService();
      await storage.init(tempDir.path);
      await storage.saveQQMusicDownloadAddToLibrary(false);
    });

    tearDown(() async {
      await Hive.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test(
      'posts one final aggregate and cancels when records are cleared',
      () async {
        final sink = _RecordingNotificationSink();
        final controller = QQMusicDownloadNotificationController(sink);
        final service = _FakeDownloadService();
        final library = LibraryNotifier(storage);
        final notifier = QQMusicDownloadNotifier(
          storage,
          service,
          library,
          notificationController: controller,
        );
        addTearDown(() {
          notifier.dispose();
          library.dispose();
          service.dispose();
        });

        final result = await notifier.enqueueAll([
          _onlineSong(),
          _onlineSong(title: '东风破', mid: '002qU5aY3Qu24y'),
        ]);
        await controller.settled;

        expect(result.successCount, 2);
        expect(sink.updates.last.title, '下载完成');
        expect(sink.updates.last.text, '成功 2 首，失败 0 首');
        expect(
          sink.updates.where((notification) => notification.isActive),
          isNotEmpty,
        );

        notifier.clearFinished();
        await controller.settled;
        expect(notifier.state.tasks, isEmpty);
        expect(sink.cancelCount, 1);
      },
    );

    test('platform notification errors never fail an actual queue', () async {
      final sink = _RecordingNotificationSink(
        throwOnUpdate: true,
        throwOnCancel: true,
      );
      final controller = QQMusicDownloadNotificationController(sink);
      final service = _FakeDownloadService();
      final library = LibraryNotifier(storage);
      final notifier = QQMusicDownloadNotifier(
        storage,
        service,
        library,
        notificationController: controller,
      );
      addTearDown(() {
        notifier.dispose();
        library.dispose();
        service.dispose();
      });

      final result = await notifier.enqueueAll([_onlineSong()]);
      await controller.settled;

      expect(result.successCount, 1);
      expect(result.failedCount, 0);
      expect(service.downloadCount, 1);
      notifier.clearFinished();
      await expectLater(controller.settled, completes);
    });

    test(
      'a later batch excludes completed history from earlier batches',
      () async {
        final sink = _RecordingNotificationSink();
        final controller = QQMusicDownloadNotificationController(sink);
        final service = _FakeDownloadService();
        final library = LibraryNotifier(storage);
        final notifier = QQMusicDownloadNotifier(
          storage,
          service,
          library,
          notificationController: controller,
        );
        addTearDown(() {
          notifier.dispose();
          library.dispose();
          service.dispose();
        });

        final firstResult = await notifier.enqueueAll([
          _onlineSong(),
          _onlineSong(title: '东风破', mid: '002qU5aY3Qu24y'),
        ]);
        await controller.settled;
        final firstBatchUpdateCount = sink.updates.length;

        final secondTask = await notifier.enqueue(
          _onlineSong(title: '七里香', mid: '004Z8Ihr0JIu5s'),
        );
        await controller.settled;
        final secondBatchUpdates = sink.updates
            .skip(firstBatchUpdateCount)
            .toList(growable: false);

        expect(firstResult.successCount, 2);
        expect(secondTask.isCompleted, isTrue);
        expect(
          secondBatchUpdates
              .where((update) => update.isActive)
              .map((u) => u.title),
          contains('正在下载 0/1'),
        );
        expect(
          secondBatchUpdates.map((update) => update.title),
          isNot(contains('正在下载 0/3')),
        );
        expect(secondBatchUpdates.last.totalCount, 1);
        expect(secondBatchUpdates.last.text, '成功 1 首，失败 0 首');
        // 通知按批隔离，但保留下载记录供现有界面继续使用。
        expect(notifier.state.tasks, hasLength(3));
      },
    );
  });
}

QQMusicDownloadNotificationItem _item(
  String key,
  QQMusicDownloadNotificationItemStatus status, {
  String title = '歌曲',
  double? progress,
}) {
  return QQMusicDownloadNotificationItem(
    key: key,
    songTitle: title,
    status: status,
    progress: progress,
  );
}

QQMusicDownloadNotification _activeNotification({required int progress}) {
  return QQMusicDownloadNotification.aggregate([
    _item(
      'current',
      QQMusicDownloadNotificationItemStatus.downloading,
      title: '当前歌曲',
      progress: progress / 100,
    ),
  ]);
}

Song _onlineSong({String title = '青花瓷', String mid = '003OUlho2HcRHC'}) {
  return Song(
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
}

class _RecordingNotificationSink implements QQMusicDownloadNotificationSink {
  _RecordingNotificationSink({
    this.throwOnUpdate = false,
    this.throwOnCancel = false,
  });

  final bool throwOnUpdate;
  final bool throwOnCancel;
  final List<QQMusicDownloadNotification> updates = [];
  int updateAttempts = 0;
  int cancelCount = 0;

  @override
  Future<void> update(QQMusicDownloadNotification notification) async {
    updateAttempts++;
    if (throwOnUpdate) throw StateError('notification unavailable');
    updates.add(notification);
  }

  @override
  Future<void> cancel() async {
    cancelCount++;
    if (throwOnCancel) throw StateError('notification unavailable');
  }
}

class _FakeDownloadService extends QQMusicDownloadService {
  int downloadCount = 0;

  @override
  Future<QQMusicDownloadResult> downloadSong({
    required Song song,
    required QQMusicStreamQuality quality,
    String? targetDirectory,
    QQMusicConfig config = const QQMusicConfig(),
    bool saveLyrics = true,
    void Function(int receivedBytes, int? totalBytes)? onProgress,
  }) async {
    downloadCount++;
    await Future<void>.delayed(Duration.zero);
    onProgress?.call(64, 128);
    onProgress?.call(128, 128);
    return QQMusicDownloadResult(
      filePath: '/downloads/${song.qqSongMid}.${quality.extension}',
      directory: '/downloads',
      quality: quality,
      actualQuality: quality,
      bytes: 128,
    );
  }
}
