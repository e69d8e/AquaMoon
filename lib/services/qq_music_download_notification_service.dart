import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// 通知聚合所需的最小任务信息，避免平台桥依赖 Riverpod provider。
enum QQMusicDownloadNotificationItemStatus {
  queued,
  downloading,
  completed,
  failed,
}

class QQMusicDownloadNotificationItem {
  const QQMusicDownloadNotificationItem({
    required this.key,
    required this.songTitle,
    required this.status,
    this.progress,
  });

  final String key;
  final String songTitle;
  final QQMusicDownloadNotificationItemStatus status;

  /// 0..1；正在下载但服务器未返回总长度时为 null。
  final double? progress;

  bool get isActive =>
      status == QQMusicDownloadNotificationItemStatus.queued ||
      status == QQMusicDownloadNotificationItemStatus.downloading;
}

/// 一条聚合下载通知的完整展示快照。
class QQMusicDownloadNotification {
  const QQMusicDownloadNotification._({
    required this.title,
    required this.text,
    required this.isActive,
    required this.totalCount,
    required this.completedCount,
    required this.failedCount,
    required this.currentTaskKey,
    required this.currentTaskStatus,
    required this.progressPercent,
  });

  factory QQMusicDownloadNotification.aggregate(
    Iterable<QQMusicDownloadNotificationItem> source,
  ) {
    final tasks = source.toList(growable: false);
    if (tasks.isEmpty) {
      throw ArgumentError.value(source, 'source', '至少需要一个下载任务');
    }

    final completedCount = tasks
        .where(
          (task) =>
              task.status == QQMusicDownloadNotificationItemStatus.completed,
        )
        .length;
    final failedCount = tasks
        .where(
          (task) => task.status == QQMusicDownloadNotificationItemStatus.failed,
        )
        .length;
    final totalCount = tasks.length;
    final hasActive = tasks.any((task) => task.isActive);

    if (!hasActive) {
      return QQMusicDownloadNotification._(
        title: '下载完成',
        text: '成功 $completedCount 首，失败 $failedCount 首',
        isActive: false,
        totalCount: totalCount,
        completedCount: completedCount,
        failedCount: failedCount,
        currentTaskKey: null,
        currentTaskStatus: null,
        progressPercent: null,
      );
    }

    QQMusicDownloadNotificationItem? current;
    for (final task in tasks) {
      if (task.status == QQMusicDownloadNotificationItemStatus.downloading) {
        current = task;
        break;
      }
    }
    if (current == null) {
      for (final task in tasks) {
        if (task.status == QQMusicDownloadNotificationItemStatus.queued) {
          current = task;
          break;
        }
      }
    }

    final finishedCount = completedCount + failedCount;
    double? overallProgress = 0;
    for (final task in tasks) {
      switch (task.status) {
        case QQMusicDownloadNotificationItemStatus.completed:
        case QQMusicDownloadNotificationItemStatus.failed:
          if (overallProgress != null) overallProgress += 1;
        case QQMusicDownloadNotificationItemStatus.downloading:
          final progress = task.progress;
          if (progress == null) {
            overallProgress = null;
          } else if (overallProgress != null) {
            overallProgress += progress.clamp(0.0, 1.0);
          }
        case QQMusicDownloadNotificationItemStatus.queued:
          break;
      }
    }

    final progressPercent = overallProgress == null
        ? null
        : ((overallProgress / totalCount) * 100).floor().clamp(0, 100);
    final songTitle = current?.songTitle.trim().isNotEmpty == true
        ? current!.songTitle.trim()
        : 'QQ 音乐曲目';
    final progressLabel = progressPercent == null ? '' : ' · $progressPercent%';

    return QQMusicDownloadNotification._(
      title: '正在下载 $finishedCount/$totalCount',
      text: '当前：$songTitle$progressLabel',
      isActive: true,
      totalCount: totalCount,
      completedCount: completedCount,
      failedCount: failedCount,
      currentTaskKey: current?.key,
      currentTaskStatus: current?.status,
      progressPercent: progressPercent,
    );
  }

  final String title;
  final String text;
  final bool isActive;
  final int totalCount;
  final int completedCount;
  final int failedCount;
  final String? currentTaskKey;
  final QQMusicDownloadNotificationItemStatus? currentTaskStatus;

  /// 0..100；下载中但总长度未知时为 null，原生显示不确定进度。
  final int? progressPercent;

  int get finishedCount => completedCount + failedCount;

  /// 任务状态、数量或当前歌曲变化时必须绕过进度节流。
  bool hasSameStructure(QQMusicDownloadNotification other) {
    return isActive == other.isActive &&
        totalCount == other.totalCount &&
        completedCount == other.completedCount &&
        failedCount == other.failedCount &&
        currentTaskKey == other.currentTaskKey &&
        currentTaskStatus == other.currentTaskStatus;
  }

  Map<String, Object?> toMethodArguments() => {
    'title': title,
    'text': text,
    'isActive': isActive,
    'progressPercent': progressPercent,
  };

  @override
  bool operator ==(Object other) {
    return other is QQMusicDownloadNotification &&
        title == other.title &&
        text == other.text &&
        isActive == other.isActive &&
        totalCount == other.totalCount &&
        completedCount == other.completedCount &&
        failedCount == other.failedCount &&
        currentTaskKey == other.currentTaskKey &&
        currentTaskStatus == other.currentTaskStatus &&
        progressPercent == other.progressPercent;
  }

  @override
  int get hashCode => Object.hash(
    title,
    text,
    isActive,
    totalCount,
    completedCount,
    failedCount,
    currentTaskKey,
    currentTaskStatus,
    progressPercent,
  );
}

abstract interface class QQMusicDownloadNotificationSink {
  Future<void> update(QQMusicDownloadNotification notification);

  Future<void> cancel();
}

/// 下载通知的平台桥。平台不可用、未注册通道或系统拒绝通知均静默处理。
class QQMusicDownloadNotificationService
    implements QQMusicDownloadNotificationSink {
  static const MethodChannel _channel = MethodChannel(
    'com.aquamoon.app/downloads',
  );

  @override
  Future<void> update(QQMusicDownloadNotification notification) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>(
        'updateDownloadNotification',
        notification.toMethodArguments(),
      );
    } catch (_) {
      // 通知只是辅助反馈，任何平台异常都不能中断下载。
    }
  }

  @override
  Future<void> cancel() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('cancelDownloadNotification');
    } catch (_) {}
  }
}

/// 聚合通知的节流与串行写入。
///
/// 状态/数量/当前歌曲变化立即发送；单纯百分比变化最多每
/// [progressUpdateInterval] 发送一次，并保留最后一次进度，避免尾部丢失。
class QQMusicDownloadNotificationController {
  QQMusicDownloadNotificationController(
    this._sink, {
    DateTime Function()? now,
    this.progressUpdateInterval = const Duration(milliseconds: 750),
  }) : _now = now ?? DateTime.now;

  final QQMusicDownloadNotificationSink _sink;
  final DateTime Function() _now;
  final Duration progressUpdateInterval;

  QQMusicDownloadNotification? _lastSent;
  QQMusicDownloadNotification? _pending;
  DateTime? _lastSentAt;
  Timer? _progressTimer;
  Future<void> _writes = Future<void>.value();
  bool _disposed = false;

  void update(QQMusicDownloadNotification notification) {
    if (_disposed) return;
    if (_pending == notification) return;
    if (_pending == null && _lastSent == notification) return;

    final lastSent = _lastSent;
    final lastSentAt = _lastSentAt;
    final structureChanged =
        lastSent == null || !lastSent.hasSameStructure(notification);
    final elapsed = lastSentAt == null
        ? progressUpdateInterval
        : _now().difference(lastSentAt);

    if (structureChanged || elapsed >= progressUpdateInterval) {
      _progressTimer?.cancel();
      _progressTimer = null;
      _pending = null;
      _send(notification);
      return;
    }

    _pending = notification;
    if (_progressTimer != null) return;
    final remaining = progressUpdateInterval - elapsed;
    _progressTimer = Timer(
      remaining.isNegative ? Duration.zero : remaining,
      flushPending,
    );
  }

  /// 立即发送已暂存的最后一帧进度；测试也可用它确定地刷新节流队列。
  void flushPending() {
    _progressTimer?.cancel();
    _progressTimer = null;
    final pending = _pending;
    _pending = null;
    if (_disposed || pending == null) return;
    _send(pending);
  }

  void _send(QQMusicDownloadNotification notification) {
    _lastSent = notification;
    _lastSentAt = _now();
    _enqueue(() => _sink.update(notification));
  }

  Future<void> cancel() {
    _progressTimer?.cancel();
    _progressTimer = null;
    _pending = null;
    _lastSent = null;
    _lastSentAt = null;
    _enqueue(_sink.cancel);
    return _writes;
  }

  Future<void> dispose() {
    if (_disposed) return _writes;
    final writes = cancel();
    _disposed = true;
    return writes;
  }

  /// 等待已提交的平台调用完成；注入的通道异常会在这里被隔离。
  Future<void> get settled => _writes;

  void _enqueue(Future<void> Function() operation) {
    _writes = _writes
        .then<void>((_) => operation())
        .then<void>(
          (_) {},
          onError: (Object _, StackTrace _) {
            // 包括测试替身在内的通知实现失败都不能传导到下载队列。
          },
        );
  }
}
