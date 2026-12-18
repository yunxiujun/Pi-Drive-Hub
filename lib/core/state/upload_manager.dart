/// 上传管理器：管理多个上传任务，支持暂停/继续/重试/删除与安全退出等待。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../providers/auth_error.dart';
import '../providers/cloud_provider.dart';
import 'download_manager.dart';

enum UploadStatus { queued, uploading, paused, done, failed, canceled }

class UploadTask {
  final String id;
  final String providerId;
  final String localPath;
  final String name;
  final String remoteDir;
  final DateTime createdAt;
  DateTime? finishedAt;

  UploadStatus status = UploadStatus.queued;
  int sent = 0;
  int? total;
  String? error;
  String? errorCategory;

  DateTime _lastSample = DateTime.now();
  int _lastBytes = 0;
  double _speedBps = 0;

  UploadTask({
    required this.id,
    required this.providerId,
    required this.localPath,
    required this.name,
    required this.remoteDir,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  double get progress {
    if (status == UploadStatus.done) return 1.0;
    final t = total;
    if (t == null || t == 0) return 0;
    return (sent / t).clamp(0.0, 1.0);
  }

  double get speedBps => status == UploadStatus.uploading ? _speedBps : 0;

  String get speedText => DownloadTask.formatSpeed(speedBps);

  String get remotePath => remoteDir == '/' ? '/$name' : '$remoteDir/$name';

  void resetSpeedWindow() {
    _lastSample = DateTime.now();
    _lastBytes = sent;
    _speedBps = 0;
  }

  String get statusText {
    switch (status) {
      case UploadStatus.queued:
        return '等待调度';
      case UploadStatus.uploading:
        return '上传中 ${DownloadTask.formatBytes(sent)}${total != null ? ' / ${DownloadTask.formatBytes(total!)}' : ''}';
      case UploadStatus.paused:
        return '已暂停${sent > 0 ? ' · ${DownloadTask.formatBytes(sent)}' : ''}';
      case UploadStatus.done:
        return '已上传${total != null ? ' · ${DownloadTask.formatBytes(total!)}' : ''}';
      case UploadStatus.failed:
        return '上传失败';
      case UploadStatus.canceled:
        return '已取消';
    }
  }

  bool updateProgress(int done, int? totalBytes) {
    final now = DateTime.now();
    final dt = now.difference(_lastSample).inMilliseconds;
    final delta = done - _lastBytes;
    if (dt >= 200 && delta >= 0) {
      _speedBps = delta / (dt / 1000.0);
      _lastSample = now;
      _lastBytes = done;
    }
    sent = done;
    total = totalBytes;
    return dt >= 200;
  }

  Map<String, dynamic> toPublicJson() => {
        'id': id,
        'type': 'upload',
        'provider': providerId,
        'local_path': localPath,
        'remote_dir': remoteDir,
        'remote_path': remotePath,
        'name': name,
        'status': status.name,
        'sent_bytes': sent,
        'total_bytes': total,
        'progress': double.parse((progress * 100).toStringAsFixed(1)),
        'speed_bps': speedBps.round(),
        'error_category': errorCategory,
        'error': error,
        'created_at': createdAt.toIso8601String(),
        'finished_at': finishedAt?.toIso8601String(),
      };
}

class UploadManager extends ChangeNotifier {
  final List<UploadTask> tasks = [];

  final Map<String, CloudProvider> _taskProviders = {};
  final Map<String, Future<void>> _runningFutures = {};
  final Set<String> _canceledIds = {};
  final Map<String, int> _generations = {};

  int _seq = 0;
  int _activeCount = 0;
  bool _shuttingDown = false;

  /// 同时上传的任务数量上限（默认 3）
  int maxConcurrent = 3;

  int get activeCount => _activeCount;

  int get runningOrQueuedCount => tasks
      .where((t) =>
          t.status == UploadStatus.uploading ||
          t.status == UploadStatus.queued)
      .length;

  double get totalSpeedBps =>
      tasks.fold<double>(0, (sum, t) => sum + t.speedBps);

  /// 添加任务（进入排队，返回任务对象供 UI 或 MCP 追踪）
  UploadTask add(
    CloudProvider provider,
    String localPath,
    String remoteDir,
  ) {
    _shuttingDown = false;
    final segs = localPath.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty);
    final name = segs.isEmpty ? File(localPath).uri.pathSegments.last : segs.last;
    final id = 'ul_${DateTime.now().millisecondsSinceEpoch}_${++_seq}';
    final task = UploadTask(
      id: id,
      providerId: provider.id,
      localPath: localPath,
      name: name,
      remoteDir: remoteDir,
    );
    _taskProviders[id] = provider;
    _generations[id] = 0;
    tasks.add(task);
    notifyListeners();
    _schedule();
    return task;
  }

  UploadTask? findById(String id) {
    for (final t in tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  void _schedule() {
    if (_shuttingDown) return;
    while (_activeCount < maxConcurrent) {
      UploadTask? next;
      for (final t in tasks) {
        if (t.status == UploadStatus.queued) {
          next = t;
          break;
        }
      }
      if (next == null) break;
      final provider = _taskProviders[next.id];
      if (provider == null) {
        next.status = UploadStatus.failed;
        next.errorCategory = 'missing_provider';
        next.error = '网盘驱动不可用';
        continue;
      }
      _activeCount++;
      final future = _run(provider, next);
      _runningFutures[next.id] = future;
    }
  }

  Future<void> _run(CloudProvider provider, UploadTask task) async {
    task.status = UploadStatus.uploading;
    task.error = null;
    task.errorCategory = null;
    task.resetSpeedWindow();
    final myGeneration = _generations[task.id] ?? 0;
    notifyListeners();

    bool isInterrupted() =>
        _shuttingDown ||
        _canceledIds.contains(task.id) ||
        _generations[task.id] != myGeneration;

    try {
      await provider.upload(
        task.localPath,
        task.remoteDir,
        onProgress: (done, total) {
          if (task.updateProgress(done, total)) {
            notifyListeners();
          }
          if (isInterrupted()) {
            throw StateError('上传已中断');
          }
        },
      );
      if (!isInterrupted()) {
        task.finishedAt = DateTime.now();
        task.status = UploadStatus.done;
      }
    } catch (e) {
      if (_generations[task.id] != myGeneration) {
        // 旧协程让位
      } else if (task.status == UploadStatus.paused) {
        // 保持暂停
      } else if (task.status == UploadStatus.canceled || _shuttingDown) {
        task.status = UploadStatus.canceled;
      } else {
        final classified = classifyAuthError(e);
        task.status = UploadStatus.failed;
        task.errorCategory = classified.code;
        task.error = sanitizeErrorText(e);
      }
    } finally {
      _activeCount = (_activeCount - 1).clamp(0, 1 << 20);
      _runningFutures.remove(task.id);
      notifyListeners();
      if (!_shuttingDown) {
        _schedule();
      }
    }
  }

  void pause(String id) {
    final t = findById(id);
    if (t == null) return;
    if (t.status != UploadStatus.uploading && t.status != UploadStatus.queued) {
      return;
    }
    _generations[id] = (_generations[id] ?? 0) + 1;
    _canceledIds.add(id);
    t.status = UploadStatus.paused;
    t.resetSpeedWindow();
    notifyListeners();
  }

  void resume(String id) {
    final t = findById(id);
    if (t == null || t.status != UploadStatus.paused) return;
    _canceledIds.remove(id);
    _generations[id] = (_generations[id] ?? 0) + 1;
    t.status = UploadStatus.queued;
    t.error = null;
    t.errorCategory = null;
    t.sent = 0;
    t.total = null;
    notifyListeners();
    _schedule();
  }

  void retry(String id) {
    final t = findById(id);
    if (t == null) return;
    if (t.status != UploadStatus.failed && t.status != UploadStatus.canceled) {
      return;
    }
    _canceledIds.remove(id);
    _generations[id] = (_generations[id] ?? 0) + 1;
    t.status = UploadStatus.queued;
    t.error = null;
    t.errorCategory = null;
    t.sent = 0;
    t.total = null;
    t.finishedAt = null;
    notifyListeners();
    _schedule();
  }

  void cancel(String id) {
    final t = findById(id);
    if (t == null || t.status == UploadStatus.done) return;
    _generations[id] = (_generations[id] ?? 0) + 1;
    _canceledIds.add(id);
    t.status = UploadStatus.canceled;
    t.resetSpeedWindow();
    notifyListeners();
  }

  void remove(String id) {
    final t = findById(id);
    if (t == null) return;
    _generations[id] = (_generations[id] ?? 0) + 1;
    _canceledIds.add(id);
    if (t.status != UploadStatus.done) {
      t.status = UploadStatus.canceled;
    }
    tasks.remove(t);
    _taskProviders.remove(id);
    notifyListeners();
    _schedule();
  }

  List<UploadTask> get sortedTasks {
    int rank(UploadStatus st) {
      switch (st) {
        case UploadStatus.uploading:
          return 0;
        case UploadStatus.queued:
          return 1;
        case UploadStatus.paused:
          return 2;
        case UploadStatus.failed:
          return 3;
        case UploadStatus.done:
          return 4;
        case UploadStatus.canceled:
          return 5;
      }
    }

    final list = List<UploadTask>.from(tasks);
    list.sort((a, b) {
      final r = rank(a.status).compareTo(rank(b.status));
      return r != 0 ? r : b.createdAt.compareTo(a.createdAt);
    });
    return list;
  }

  void clearFinished() {
    tasks.removeWhere((t) =>
        t.status == UploadStatus.done ||
        t.status == UploadStatus.failed ||
        t.status == UploadStatus.canceled);
    notifyListeners();
  }

  void cancelAll() {
    for (final t in tasks) {
      if (t.status != UploadStatus.done) {
        _generations[t.id] = (_generations[t.id] ?? 0) + 1;
        _canceledIds.add(t.id);
        t.status = UploadStatus.canceled;
      }
    }
    tasks.clear();
    _taskProviders.clear();
    notifyListeners();
  }

  Future<void> cancelAllAndWait({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    _shuttingDown = true;
    for (final t in tasks) {
      if (t.status == UploadStatus.uploading ||
          t.status == UploadStatus.queued ||
          t.status == UploadStatus.paused) {
        _generations[t.id] = (_generations[t.id] ?? 0) + 1;
        _canceledIds.add(t.id);
        t.status = UploadStatus.canceled;
      }
    }
    final pending = List<Future<void>>.from(_runningFutures.values);
    if (pending.isNotEmpty) {
      try {
        await Future.wait(pending).timeout(timeout);
      } catch (_) {}
    }
    notifyListeners();
  }
}
