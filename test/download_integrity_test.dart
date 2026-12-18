import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:pi_pan/core/models/cloud_account.dart';
import 'package:pi_pan/core/models/cloud_file.dart';
import 'package:pi_pan/core/providers/cloud_provider.dart';
import 'package:pi_pan/core/state/download_manager.dart';
import 'package:pi_pan/core/storage/token_store.dart';
import 'package:pi_pan/providers/quark/quark_api.dart';
import 'package:pi_pan/providers/quark/quark_auth.dart';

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

  test('夸克 CDN 对小文件/JSON 忽略 Range 返回 HTTP 200 时正常完整落盘且携带 Accept-Encoding: identity',
      () async {
    final payload = utf8.encode('{"workflow":"抠图流最佳方案","ok":true}');
    final seenAcceptEncodings = <String?>[];

    final mockClient = _FakeQuarkHttpClient((req) async {
      if (req.url.path.endsWith('/file/download')) {
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({
            'code': 0,
            'data': [
              {'download_url': 'https://dl-cdn.example.com/file/workflow.json'}
            ],
          }))),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      seenAcceptEncodings.add(req.headers['Accept-Encoding']);
      // 模拟夸克 CDN 对 .json 请求忽略 Range 直接返回 200 完整文件
      return http.StreamedResponse(
        Stream.value(payload),
        200,
        contentLength: payload.length,
        headers: {'content-type': 'application/json'},
      );
    });

    final auth = QuarkAuthProvider(
      store: TokenStore(backend: MemoryTokenStoreBackend()),
    );
    final api = QuarkApi(auth: auth, client: mockClient);
    final outPath = '${tempDir.path}${Platform.pathSeparator}workflow.json';

    await api.download('fid_json_1', outPath);

    expect(await File(outPath).readAsBytes(), payload);
    expect(seenAcceptEncodings, isNotEmpty);
    expect(seenAcceptEncodings.every((v) => v == 'identity'), isTrue);
  });

  test('夸克 0 字节空文件（探测返回 416 bytes */0）可正常创建空文件', () async {
    final mockClient = _FakeQuarkHttpClient((req) async {
      if (req.url.path.endsWith('/file/download')) {
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({
            'code': 0,
            'data': [
              {'download_url': 'https://dl-cdn.example.com/file/empty.txt'}
            ],
          }))),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.StreamedResponse(
        const Stream.empty(),
        416,
        headers: {'content-range': 'bytes */0'},
      );
    });

    final auth = QuarkAuthProvider(
      store: TokenStore(backend: MemoryTokenStoreBackend()),
    );
    final api = QuarkApi(auth: auth, client: mockClient);
    final outPath = '${tempDir.path}${Platform.pathSeparator}empty.txt';

    await api.download('fid_empty_1', outPath);

    expect(await File(outPath).exists(), isTrue);
    expect(await File(outPath).length(), 0);
  });
}

class _FakeQuarkHttpClient extends http.BaseClient {
  final Future<http.StreamedResponse> Function(http.BaseRequest req) _handler;

  _FakeQuarkHttpClient(this._handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _handler(request);
}
