/// 下载管理器：管理多个下载任务，支持暂停/继续/重试/删除，
/// 采用 .pidrive.part 临时文件原子落盘，确保完成状态与磁盘文件完全一致，
/// 绝不把未完成的半成品文件误报为完成或交给外部 AI。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../constants.dart';
import '../providers/auth_error.dart';
import '../providers/cloud_provider.dart';

enum DownloadStatus { queued, downloading, paused, done, failed, canceled }

class DownloadTask {
  final String id;
  final String providerId;
  final String remotePath;
  final String name;
  final String localDir;

  /// 最终落盘完整路径（不覆盖已有文件，自动避冲突）
  final String localPath;

  /// 下载期间使用的临时文件路径，完成后校验并原子重命名为 [localPath]
  final String partPath;

  final DateTime createdAt;
  DateTime? finishedAt;

  DownloadStatus status = DownloadStatus.queued;
  int received = 0;
  int? total;
  String? error;
  String? errorCategory;

  DateTime _lastSample = DateTime.now();
  int _lastBytes = 0;
  double _speedBps = 0;

  /// 断点续传：已完成的分片索引（暂停时保存，继续时跳过）
  Set<int> completedBlocks = {};

  DownloadTask({
    required this.id,
    required this.providerId,
    required this.remotePath,
    required this.name,
    required this.localDir,
    required this.localPath,
    required this.partPath,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  double get speedBps => status == DownloadStatus.downloading ? _speedBps : 0;

  String get speedText => formatSpeed(speedBps);

  static String formatSpeed(double bytesPerSecond) {
    if (bytesPerSecond <= 0) return '0 B/s';
    if (bytesPerSecond < 1024) return '${bytesPerSecond.toStringAsFixed(0)} B/s';
    if (bytesPerSecond < 1024 * 1024) {
      return '${(bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
    }
    return '${(bytesPerSecond / 1024 / 1024).toStringAsFixed(1)} MB/s';
  }

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  void resetSpeedWindow() {
    _lastSample = DateTime.now();
    _lastBytes = received;
    _speedBps = 0;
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
    received = done;
    total = totalBytes;
    return dt >= 200;
  }

  double get progress {
    if (status == DownloadStatus.done) return 1.0;
    final t = total;
    if (t == null || t == 0) return 0;
    return (received / t).clamp(0.0, 1.0);
  }

  /// 仅当任务真正落盘完成后才对外暴露已完成路径（防止外部拿到半成品）。
  String? get completedLocalPath =>
      status == DownloadStatus.done ? localPath : null;

  String get statusText {
    switch (status) {
      case DownloadStatus.queued:
        return '等待调度';
      case DownloadStatus.downloading:
        return '下载中 ${formatBytes(received)}${total != null ? ' / ${formatBytes(total!)}' : ''}';
      case DownloadStatus.paused:
        return '已暂停${received > 0 ? ' · ${formatBytes(received)}' : ''}';
      case DownloadStatus.done:
        return '已完成${total != null ? ' · ${formatBytes(total!)}' : ''}';
      case DownloadStatus.failed:
        return '下载失败';
      case DownloadStatus.canceled:
        return '已取消';
    }
  }

  Map<String, dynamic> toPublicJson() => {
        'id': id,
        'type': 'download',
        'provider': providerId,
        'remote_path': remotePath,
        'name': name,
        'status': status.name,
        'received_bytes': received,
        'total_bytes': total,
        'progress': double.parse((progress * 100).toStringAsFixed(1)),
        'speed_bps': speedBps.round(),
        'local_dir': localDir,
        'local_path': completedLocalPath,
        'error_category': errorCategory,
        'error': error,
        'created_at': createdAt.toIso8601String(),
        'finished_at': finishedAt?.toIso8601String(),
      };
}

class DownloadManager extends ChangeNotifier {
  final List<DownloadTask> tasks = [];

  final Map<String, CloudProvider> _taskProviders = {};
  final Map<String, Future<void>> _runningFutures = {};
  final Set<String> _canceledIds = {};
  final Map<String, int> _generations = {};

  int _seq = 0;
  int _activeCount = 0;
  bool _shuttingDown = false;

  /// 同时下载的任务数量上限（SVIP 可调大，普通账号受限）
  int maxConcurrent = 1;

  int get activeCount => _activeCount;

  int get queuedCount =>
      tasks.where((t) => t.status == DownloadStatus.queued).length;

  int get runningOrQueuedCount => tasks
      .where((t) =>
          t.status == DownloadStatus.downloading ||
          t.status == DownloadStatus.queued)
      .length;

  double get totalSpeedBps => tasks.fold<double>(
        0,
        (sum, t) => sum + t.speedBps,
      );

  /// 设置并发上限并立即重新调度
  void setMaxConcurrent(int n) {
    maxConcurrent = n < 1 ? 1 : n;
    notifyListeners();
    _schedule();
  }

  /// 根据账号类型设置并发上限：SVIP(vipType>=2) 最多 8 路，普通账号 1 路
  void applyVipConcurrency(int vipType) {
    setMaxConcurrent((vipType >= 2) ? kSvipMaxConcurrent : kNormalMaxConcurrent);
  }

  /// 生成不与已有文件或当前队列任务冲突的目标落盘路径。
  String _allocateNonConflictingPath(String localDir, String fileName) {
    final cleanDir = localDir.replaceAll(RegExp(r'[/\\]+$'), '');
    final sep = Platform.pathSeparator;
    final reserved = tasks.map((t) => t.localPath.toLowerCase()).toSet();

    String candidate = '$cleanDir$sep$fileName';
    if (!File(candidate).existsSync() &&
        !File('$candidate.pidrive.part').existsSync() &&
        !reserved.contains(candidate.toLowerCase())) {
      return candidate;
    }

    final dot = fileName.lastIndexOf('.');
    final hasExt = dot > 0 && dot < fileName.length - 1;
    final base = hasExt ? fileName.substring(0, dot) : fileName;
    final ext = hasExt ? fileName.substring(dot) : '';

    for (var idx = 1; idx <= 999; idx++) {
      candidate = '$cleanDir$sep$base ($idx)$ext';
      if (!File(candidate).existsSync() &&
          !File('$candidate.pidrive.part').existsSync() &&
          !reserved.contains(candidate.toLowerCase())) {
        return candidate;
      }
    }
    return '$cleanDir$sep${base}_${DateTime.now().millisecondsSinceEpoch}$ext';
  }

  /// 添加下载任务（进入排队，返回任务对象供 UI 或 MCP 追踪）
  DownloadTask add(
    CloudProvider provider,
    String remotePath,
    String localDir,
    String name,
  ) {
    _shuttingDown = false;
    final id = 'dl_${DateTime.now().millisecondsSinceEpoch}_${++_seq}';
    final localPath = _allocateNonConflictingPath(localDir, name);
    final partPath = '$localPath.pidrive.part';

    final task = DownloadTask(
      id: id,
      providerId: provider.id,
      remotePath: remotePath,
      name: name,
      localDir: localDir,
      localPath: localPath,
      partPath: partPath,
    );
    _taskProviders[id] = provider;
    _generations[id] = 0;
    tasks.add(task);
    notifyListeners();
    _schedule();
    return task;
  }

  DownloadTask? findById(String id) {
    for (final t in tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  void _schedule() {
    if (_shuttingDown) return;
    while (_activeCount < maxConcurrent) {
      DownloadTask? next;
      for (final t in tasks) {
        if (t.status == DownloadStatus.queued) {
          next = t;
          break;
        }
      }
      if (next == null) break;
      final provider = _taskProviders[next.id];
      if (provider == null) {
        next.status = DownloadStatus.failed;
        next.errorCategory = 'missing_provider';
        next.error = '网盘驱动不可用';
        continue;
      }
      _activeCount++;
      final future = _run(provider, next);
      _runningFutures[next.id] = future;
    }
  }

  Future<void> _run(CloudProvider provider, DownloadTask task) async {
    task.status = DownloadStatus.downloading;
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
      await Directory(task.localDir).create(recursive: true);

      await provider.download(
        task.remotePath,
        task.localDir,
        targetFilePath: task.partPath,
        onProgress: (done, total) {
          if (task.updateProgress(done, total)) {
            notifyListeners();
          }
        },
        isCanceled: isInterrupted,
        completedBlocks: task.completedBlocks,
        onBlocks: (done, blocks) {
          task.completedBlocks = blocks;
        },
      );

      if (isInterrupted()) {
        // 已被暂停/取消/退出，绝不标记为完成
        return;
      }

      // 校验临时文件已完整落盘后再原子重命名为最终路径
      final partFile = File(task.partPath);
      if (!await partFile.exists()) {
        throw const FileSystemException('下载临时文件缺失，无法确认落盘完整性');
      }
      final actualLen = await partFile.length();
      if (task.total != null && task.total! > 0 && actualLen != task.total!) {
        throw FileSystemException(
          '文件大小校验不一致（已写入 $actualLen 字节，期望 ${task.total} 字节）',
          task.partPath,
        );
      }

      final finalFile = File(task.localPath);
      if (await finalFile.exists()) {
        // 极端并发下再次避让，绝不覆盖已有文件
        final safePath = _allocateNonConflictingPath(task.localDir, task.name);
        await partFile.rename(safePath);
      } else {
        await partFile.rename(task.localPath);
      }

      task.received = actualLen;
      task.total ??= actualLen;
      task.finishedAt = DateTime.now();
      task.status = DownloadStatus.done;
    } catch (e) {
      if (_generations[task.id] != myGeneration) {
        // 旧代协程被暂停/重试淘汰，忽略异常
      } else if (task.status == DownloadStatus.paused) {
        // 保持暂停态与 .part 断点文件
      } else if (task.status == DownloadStatus.canceled || _shuttingDown) {
        task.status = DownloadStatus.canceled;
        _cleanupPartFile(task);
      } else {
        final classified = classifyAuthError(e);
        task.status = DownloadStatus.failed;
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

  /// 暂停任务（保留 .pidrive.part 临时文件和已完成分片以便断点续传）
  void pause(String id) {
    final t = findById(id);
    if (t == null) return;
    if (t.status != DownloadStatus.downloading &&
        t.status != DownloadStatus.queued) {
      return;
    }
    _generations[id] = (_generations[id] ?? 0) + 1;
    _canceledIds.add(id);
    t.status = DownloadStatus.paused;
    t.resetSpeedWindow();
    notifyListeners();
  }

  /// 继续任务（断点续传：保留已完成分片）
  void resume(String id) {
    final t = findById(id);
    if (t == null || t.status != DownloadStatus.paused) return;
    _canceledIds.remove(id);
    _generations[id] = (_generations[id] ?? 0) + 1;
    t.status = DownloadStatus.queued;
    t.error = null;
    t.errorCategory = null;
    notifyListeners();
    _schedule();
  }

  /// 重试失败或已取消的任务
  void retry(String id) {
    final t = findById(id);
    if (t == null) return;
    if (t.status != DownloadStatus.failed &&
        t.status != DownloadStatus.canceled) {
      return;
    }
    _canceledIds.remove(id);
    _generations[id] = (_generations[id] ?? 0) + 1;
    t.status = DownloadStatus.queued;
    t.error = null;
    t.errorCategory = null;
    t.finishedAt = null;
    notifyListeners();
    _schedule();
  }

  /// 取消任务并清理未完成临时文件
  void cancel(String id) {
    final t = findById(id);
    if (t == null || t.status == DownloadStatus.done) return;
    _generations[id] = (_generations[id] ?? 0) + 1;
    _canceledIds.add(id);
    t.status = DownloadStatus.canceled;
    t.resetSpeedWindow();
    _cleanupPartFile(t);
    notifyListeners();
  }

  /// 删除任务记录（已完成文件保留；未完成清理临时 .part 文件）
  void remove(String id) {
    final t = findById(id);
    if (t == null) return;
    _generations[id] = (_generations[id] ?? 0) + 1;
    _canceledIds.add(id);
    if (t.status != DownloadStatus.done) {
      t.status = DownloadStatus.canceled;
      _cleanupPartFile(t);
    }
    tasks.remove(t);
    _taskProviders.remove(id);
    notifyListeners();
    _schedule();
  }

  void _cleanupPartFile(DownloadTask t) {
    try {
      final f = File(t.partPath);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  /// 任务排序：下载中/排队在前，暂停其次，已完成/失败沉底
  List<DownloadTask> get sortedTasks {
    int rank(DownloadStatus st) {
      switch (st) {
        case DownloadStatus.downloading:
          return 0;
        case DownloadStatus.queued:
          return 1;
        case DownloadStatus.paused:
          return 2;
        case DownloadStatus.failed:
          return 3;
        case DownloadStatus.done:
          return 4;
        case DownloadStatus.canceled:
          return 5;
      }
    }

    final list = List<DownloadTask>.from(tasks);
    list.sort((a, b) {
      final r = rank(a.status).compareTo(rank(b.status));
      return r != 0 ? r : b.createdAt.compareTo(a.createdAt);
    });
    return list;
  }

  /// 清除已完成/失败/取消的任务
  void clearFinished() {
    tasks.removeWhere((t) =>
        t.status == DownloadStatus.done ||
        t.status == DownloadStatus.failed ||
        t.status == DownloadStatus.canceled);
    notifyListeners();
  }

  /// 取消所有任务并清空列表（切换账号/注销时调用）
  void cancelAll() {
    for (final t in tasks) {
      if (t.status != DownloadStatus.done) {
        _generations[t.id] = (_generations[t.id] ?? 0) + 1;
        _canceledIds.add(t.id);
        t.status = DownloadStatus.canceled;
        _cleanupPartFile(t);
      }
    }
    tasks.clear();
    _taskProviders.clear();
    notifyListeners();
  }

  /// 退出前优雅中断所有活跃下载，等待正在写入的文件句柄刷盘并安全关闭。
  Future<void> cancelAllAndWait({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    _shuttingDown = true;
    for (final t in tasks) {
      if (t.status == DownloadStatus.downloading ||
          t.status == DownloadStatus.queued ||
          t.status == DownloadStatus.paused) {
        _generations[t.id] = (_generations[t.id] ?? 0) + 1;
        _canceledIds.add(t.id);
        t.status = DownloadStatus.canceled;
      }
    }
    final pending = List<Future<void>>.from(_runningFutures.values);
    if (pending.isNotEmpty) {
      try {
        await Future.wait(pending).timeout(timeout);
      } catch (_) {}
    }
    for (final t in tasks) {
      if (t.status != DownloadStatus.done) {
        _cleanupPartFile(t);
      }
    }
    notifyListeners();
  }
}
