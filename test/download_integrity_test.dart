import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pi_pan/core/models/cloud_account.dart';
import 'package:pi_pan/core/models/cloud_file.dart';
import 'package:pi_pan/core/providers/cloud_provider.dart';
import 'package:pi_pan/core/state/download_manager.dart';

class _MockDownloadProvider implements CloudProvider {
  bool failOnce = false;
  bool hangUntilCanceled = false;
  final List<int> payload = const [1, 2, 3, 4, 5, 6, 7, 8];

  @override
  String get id => 'mock_drive';

  @override
  String get displayName => 'MockDrive';

  @override
  get auth => null;

  @override
  Future<CloudAccount> getAccountInfo() async =>
      const CloudAccount(providerId: 'mock_drive', displayName: 'tester');

  @override
  Future<List<CloudFile>> list(String path) async => const [];

  @override
  Future<List<CloudFile>> search(String keyword) async => const [];

  @override
  Future<CloudFile> createFolder(String parentPath, String name) async =>
      CloudFile(path: '/$name', name: name, isDir: true);

  @override
  Future<void> rename(String path, String newName) async {}

  @override
  Future<void> delete(String path) async {}

  @override
  Future<void> upload(
    String localPath,
    String remoteDir, {
    TransferProgress? onProgress,
  }) async {}

  @override
  Future<void> download(
    String remotePath,
    String localDir, {
    String? targetFilePath,
    TransferProgress? onProgress,
    bool Function()? isCanceled,
    Set<int>? completedBlocks,
    void Function(int, Set<int>)? onBlocks,
  }) async {
    final dest = targetFilePath ?? '$localDir${Platform.pathSeparator}out.bin';
    final file = File(dest);
    await file.create(recursive: true);

    if (failOnce) {
      failOnce = false;
      throw const SocketException('simulated network drop');
    }

    if (hangUntilCanceled) {
      await file.writeAsBytes(payload.sublist(0, 3), flush: true);
      onProgress?.call(3, payload.length);
      while (!(isCanceled?.call() ?? false)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      throw StateError('canceled');
    }

    await file.writeAsBytes(payload, flush: true);
    onProgress?.call(payload.length, payload.length);
  }

  @override
  Future<void> move(String fromPath, String toDir) async {}

  @override
  Future<void> copy(String fromPath, String toDir) async {}
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('pidrive_dl_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('正常下载写入 .part 并在校验后原子落盘，不覆盖同名已有文件', () async {
    final existing = File('${tempDir.path}${Platform.pathSeparator}demo.bin');
    await existing.writeAsBytes([99, 99]);

    final provider = _MockDownloadProvider();
    final manager = DownloadManager();

    final task = manager.add(provider, '/demo.bin', tempDir.path, 'demo.bin');
    expect(task.localPath.endsWith('demo (1).bin'), isTrue);

    // 等待完成
    for (var i = 0; i < 50 && task.status != DownloadStatus.done; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    expect(task.status, DownloadStatus.done);
    expect(task.completedLocalPath, task.localPath);
    expect(await File(task.partPath).exists(), isFalse);
    expect(await File(task.localPath).readAsBytes(), provider.payload);
    // 确认原有文件未被覆盖
    expect(await existing.readAsBytes(), [99, 99]);
    manager.dispose();
  });

  test('退出中止进行中的下载时绝不把半成品标为完成，且清理 .part 文件', () async {
    final provider = _MockDownloadProvider()..hangUntilCanceled = true;
    final manager = DownloadManager();

    final task = manager.add(provider, '/big.bin', tempDir.path, 'big.bin');
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(task.status, DownloadStatus.downloading);
    expect(task.completedLocalPath, isNull);

    await manager.cancelAllAndWait();
    expect(task.status, DownloadStatus.canceled);
    expect(task.completedLocalPath, isNull);
    expect(await File(task.localPath).exists(), isFalse);
    expect(await File(task.partPath).exists(), isFalse);
    manager.dispose();
  });

  test('下载失败可展示脱敏错误并一键重试成功', () async {
    final provider = _MockDownloadProvider()..failOnce = true;
    final manager = DownloadManager();

    final task = manager.add(provider, '/retry.bin', tempDir.path, 'retry.bin');
    for (var i = 0; i < 50 && task.status != DownloadStatus.failed; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(task.status, DownloadStatus.failed);
    expect(task.errorCategory, 'socket_error');
    expect(task.completedLocalPath, isNull);

    manager.retry(task.id);
    for (var i = 0; i < 50 && task.status != DownloadStatus.done; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(task.status, DownloadStatus.done);
    expect(await File(task.localPath).readAsBytes(), provider.payload);
    manager.dispose();
  });
}
