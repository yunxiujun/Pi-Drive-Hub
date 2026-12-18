import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:pi_pan/core/mcp/mcp_auth_service.dart';
import 'package:pi_pan/core/mcp/mcp_models.dart';
import 'package:pi_pan/core/mcp/mcp_server.dart';
import 'package:pi_pan/core/models/cloud_account.dart';
import 'package:pi_pan/core/models/cloud_file.dart';
import 'package:pi_pan/core/providers/cloud_provider.dart';
import 'package:pi_pan/core/state/download_manager.dart';
import 'package:pi_pan/core/state/upload_manager.dart';
import 'package:pi_pan/core/storage/token_store.dart';

class _TestCloudProvider implements CloudProvider {
  final List<String> createdFolders = [];
  final List<String> uploadedLocalPaths = [];

  @override
  String get id => 'quark';

  @override
  String get displayName => '夸克网盘';

  @override
  get auth => null;

  @override
  Future<CloudAccount> getAccountInfo() async => const CloudAccount(
        providerId: 'quark',
        displayName: '测试用户',
        vipType: 2,
      );

  @override
  Future<List<CloudFile>> list(String path) async => const [
        CloudFile(
          path: '/docs/spec.txt',
          name: 'spec.txt',
          isDir: false,
          size: 12,
        ),
      ];

  @override
  Future<List<CloudFile>> search(String keyword) async => const [
        CloudFile(
          path: '/docs/spec.txt',
          name: 'spec.txt',
          isDir: false,
          size: 12,
        ),
      ];

  @override
  Future<CloudFile> createFolder(String parentPath, String name) async {
    final full = parentPath == '/' ? '/$name' : '$parentPath/$name';
    createdFolders.add(full);
    return CloudFile(path: full, name: name, isDir: true);
  }

  @override
  Future<void> rename(String path, String newName) async {}

  @override
  Future<void> delete(String path) async {}

  @override
  Future<void> upload(
    String localPath,
    String remoteDir, {
    TransferProgress? onProgress,
  }) async {
    uploadedLocalPaths.add(localPath);
    final len = await File(localPath).length();
    onProgress?.call(len, len);
  }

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
    final content = utf8.encode('hello-mcp-dl');
    final dest = targetFilePath ?? '$localDir${Platform.pathSeparator}spec.txt';
    await File(dest).writeAsBytes(content, flush: true);
    onProgress?.call(content.length, content.length);
  }

  @override
  Future<void> move(String fromPath, String toDir) async {}

  @override
  Future<void> copy(String fromPath, String toDir) async {}
}

class _TestFacade implements McpDriveFacade {
  final _TestCloudProvider provider;
  @override
  final DownloadManager downloadManager = DownloadManager();
  @override
  final UploadManager uploadManager = UploadManager();
  @override
  final String defaultDownloadDir;

  _TestFacade({
    required this.provider,
    required this.defaultDownloadDir,
  });

  @override
  List<CloudProvider> get providers => [provider];

  @override
  CloudProvider? get currentProvider => provider;

  @override
  CloudAccount? get currentAccount => const CloudAccount(
        providerId: 'quark',
        displayName: '测试用户',
        vipType: 2,
      );

  @override
  Set<String> get savedProviderIds => {'quark'};

  @override
  Future<CloudProvider> resolveReadyProvider(String? providerId) async =>
      provider;
}

void main() {
  late Directory tempDir;
  late Directory downloadDir;
  late Directory customDir;
  late FileMcpTokenRepository tokenRepo;
  late MemoryTokenStoreBackend secretBackend;
  late McpAuthService authService;
  late _TestCloudProvider cloudProvider;
  late _TestFacade facade;
  late McpServer server;

  Future<http.Response> rpcPost(
    Map<String, dynamic> body, {
    String? bearer,
  }) {
    return http.post(
      Uri.parse(server.endpointUrl),
      headers: {
        'Content-Type': 'application/json',
        'Accept': 'application/json, text/event-stream',
        if (bearer != null) 'Authorization': 'Bearer $bearer',
      },
      body: jsonEncode(body),
    );
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('pidrive_mcp_test_');
    downloadDir =
        await Directory('${tempDir.path}${Platform.pathSeparator}downloads')
            .create(recursive: true);
    customDir =
        await Directory('${tempDir.path}${Platform.pathSeparator}custom_folder')
            .create(recursive: true);
    tokenRepo = FileMcpTokenRepository(dirResolver: () async => tempDir);
    secretBackend = MemoryTokenStoreBackend();
    authService = McpAuthService(
      repository: tokenRepo,
      secretBackend: secretBackend,
    );
    await authService.load();
    cloudProvider = _TestCloudProvider();
    facade = _TestFacade(
      provider: cloudProvider,
      defaultDownloadDir: downloadDir.path,
    );
    server = McpServer(authService: authService, facade: facade);
    final started = await server.start(port: 0);
    expect(started, isTrue);
  });

  tearDown(() async {
    await server.stop();
    await authService.flush();
    server.dispose();
    authService.dispose();
    facade.downloadManager.dispose();
    facade.uploadManager.dispose();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('握手、只读越权被拒、Key 仅存摘要且密文可随时读回、改权限与撤销立即生效', () async {
    // /healthz 可访问
    final health = await http.get(Uri.parse(server.healthUrl));
    expect(health.statusCode, 200);
    expect(jsonDecode(health.body)['protocolVersion'], '2025-11-25');

    // 无令牌被拒
    final unauth = await rpcPost({'jsonrpc': '2.0', 'id': 1, 'method': 'ping'});
    expect(unauth.statusCode, 401);

    // 签发默认只读 Key
    final issued = await authService.issueToken(
      clientName: '只读测试客户端',
      scopes: McpTokenScopes.defaultReadOnly,
    );

    // 确认落盘 JSON 文件中不包含明文 Key，但可通过加密存储读回用于界面查看/复制
    final storedRaw = await File(
      '${tempDir.path}${Platform.pathSeparator}mcp_tokens.json',
    ).readAsString();
    expect(storedRaw.contains(issued.plaintextKey), isFalse);
    expect(storedRaw.contains(issued.record.keyHash), isTrue);
    expect(issued.record.hasStoredSecret, isTrue);
    expect(
      await authService.readTokenSecret(issued.record.id),
      issued.plaintextKey,
    );

    // 验证一键复制给 AI 的完整模板（不含白名单字样）
    final prompt = McpAuthService.buildAiConnectionPrompt(
      endpointUrl: server.endpointUrl,
      plaintextKey: issued.plaintextKey,
      scopes: issued.record.scopes,
      defaultDownloadDir: downloadDir.path,
    );
    expect(prompt.contains(server.endpointUrl), isTrue);
    expect(prompt.contains(issued.plaintextKey), isTrue);
    expect(prompt.contains('2025-11-25'), isTrue);
    expect(prompt.contains('notifications/initialized'), isTrue);
    expect(prompt.contains('白名单'), isFalse);

    // initialize 握手
    final initResp = await rpcPost(
      {
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': {
          'protocolVersion': '2025-11-25',
          'capabilities': {},
          'clientInfo': {'name': 'test', 'version': '1.0'},
        },
      },
      bearer: issued.plaintextKey,
    );
    expect(initResp.statusCode, 200);
    final initJson = jsonDecode(initResp.body) as Map<String, dynamic>;
    expect(initJson['result']['protocolVersion'], '2025-11-25');

    // notifications/initialized 返回 202
    final notifResp = await rpcPost(
      {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
      bearer: issued.plaintextKey,
    );
    expect(notifResp.statusCode, 202);

    // tools/list 只含只读工具，且绝不含删除工具
    final listResp = await rpcPost(
      {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
      bearer: issued.plaintextKey,
    );
    final tools = (jsonDecode(listResp.body)['result']['tools'] as List)
        .map((e) => e['name'].toString())
        .toSet();
    expect(tools.contains('get_status'), isTrue);
    expect(tools.contains('list_files'), isTrue);
    expect(tools.contains('start_download'), isFalse);
    expect(tools.contains('delete'), isFalse);

    // 只读令牌越权调用写工具被拒
    final denied = await rpcPost(
      {
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'tools/call',
        'params': {
          'name': 'start_download',
          'arguments': {'remote_path': '/docs/spec.txt'},
        },
      },
      bearer: issued.plaintextKey,
    );
    final deniedResult = jsonDecode(denied.body)['result'];
    expect(deniedResult['isError'], isTrue);
    expect(deniedResult['content'][0]['text'].toString(), contains('未授权'));

    // 在线改权限（无需重新生成 Key）：新增下载权限立即出现在 tools/list
    await authService.updateToken(
      issued.record.id,
      scopes: const McpTokenScopes(
        browseReadOnly: true,
        download: McpWriteAccess.allowDirect,
      ),
    );
    final listAfterEdit = await rpcPost(
      {'jsonrpc': '2.0', 'id': 31, 'method': 'tools/list'},
      bearer: issued.plaintextKey,
    );
    final toolsAfterEdit =
        (jsonDecode(listAfterEdit.body)['result']['tools'] as List)
            .map((e) => e['name'].toString())
            .toSet();
    expect(toolsAfterEdit.contains('start_download'), isTrue);

    // 重置密钥：旧密钥立即失效，新密钥立即生效且可读回
    final rotated = await authService.rotateTokenSecret(issued.record.id);
    expect(rotated, isNotNull);
    expect(rotated!.plaintextKey, isNot(issued.plaintextKey));
    final oldAfterRotate = await rpcPost(
      {'jsonrpc': '2.0', 'id': 32, 'method': 'ping'},
      bearer: issued.plaintextKey,
    );
    expect(oldAfterRotate.statusCode, 401);
    final newAfterRotate = await rpcPost(
      {'jsonrpc': '2.0', 'id': 33, 'method': 'ping'},
      bearer: rotated.plaintextKey,
    );
    expect(newAfterRotate.statusCode, 200);
    expect(
      await authService.readTokenSecret(issued.record.id),
      rotated.plaintextKey,
    );

    // 撤销后立即失效（401）且本机加密密文同步删除
    await authService.revokeToken(issued.record.id);
    expect(await authService.readTokenSecret(issued.record.id), isNull);
    final afterRevoke = await rpcPost(
      {'jsonrpc': '2.0', 'id': 4, 'method': 'tools/list'},
      bearer: rotated.plaintextKey,
    );
    expect(afterRevoke.statusCode, 401);
  });

  test('写入需确认：支持任意本机下载目录，确认前不落盘，确认后执行并拿到完整路径', () async {
    final issued = await authService.issueToken(
      clientName: '审批流客户端',
      scopes: const McpTokenScopes(
        browseReadOnly: true,
        download: McpWriteAccess.confirmRequired,
        upload: McpWriteAccess.confirmRequired,
      ),
    );

    // 指定任意本机目录（无白名单限制）调用 start_download → 进入 pending 预览
    final callResp = await rpcPost(
      {
        'jsonrpc': '2.0',
        'id': 10,
        'method': 'tools/call',
        'params': {
          'name': 'start_download',
          'arguments': {
            'remote_path': '/docs/spec.txt',
            'local_dir': customDir.path,
          },
        },
      },
      bearer: issued.plaintextKey,
    );
    final structured = jsonDecode(callResp.body)['result']['structuredContent'];
    expect(structured['status'], 'pending');
    final approvalId = structured['approval_id'] as String;
    expect(facade.downloadManager.tasks, isEmpty);

    // 模拟用户在设置页确认
    await server.approveRequest(approvalId);

    // 查询审批状态拿到 task_id
    final aprStatusResp = await rpcPost(
      {
        'jsonrpc': '2.0',
        'id': 12,
        'method': 'tools/call',
        'params': {
          'name': 'get_approval_status',
          'arguments': {'approval_id': approvalId},
        },
      },
      bearer: issued.plaintextKey,
    );
    final aprData =
        jsonDecode(aprStatusResp.body)['result']['structuredContent'];
    expect(aprData['status'], 'executed');
    final taskId = aprData['result']['task_id'] as String;

    // 轮询 get_transfer 直到落盘完成
    Map<String, dynamic>? transfer;
    for (var i = 0; i < 40; i++) {
      final tResp = await rpcPost(
        {
          'jsonrpc': '2.0',
          'id': 13,
          'method': 'tools/call',
          'params': {
            'name': 'get_transfer',
            'arguments': {'task_id': taskId},
          },
        },
        bearer: issued.plaintextKey,
      );
      transfer = jsonDecode(tResp.body)['result']['structuredContent']
          as Map<String, dynamic>;
      if (transfer['status'] == 'done') break;
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }

    expect(transfer?['status'], 'done');
    final localPath = transfer?['local_path'] as String?;
    expect(localPath, isNotNull);
    expect(localPath!.startsWith(customDir.path), isTrue);
    expect(await File(localPath).readAsString(), 'hello-mcp-dl');
  });

  test('显式授权直接执行时支持任意已存在本机文件上传，拒绝不存在或目录路径', () async {
    final anyLocalFile = File('${customDir.path}${Platform.pathSeparator}up.txt');
    await anyLocalFile.writeAsString('upload-payload');

    final issued = await authService.issueToken(
      clientName: '直执助手',
      scopes: const McpTokenScopes(
        browseReadOnly: true,
        upload: McpWriteAccess.allowDirect,
      ),
    );

    // 传入目录而非文件时拒绝
    final dirDenied = await rpcPost(
      {
        'jsonrpc': '2.0',
        'id': 20,
        'method': 'tools/call',
        'params': {
          'name': 'start_upload',
          'arguments': {'local_path': customDir.path, 'remote_dir': '/'},
        },
      },
      bearer: issued.plaintextKey,
    );
    expect(jsonDecode(dirDenied.body)['result']['isError'], isTrue);

    // 任意已存在的本机文件上传成功（无白名单阻拦）
    final okUpload = await rpcPost(
      {
        'jsonrpc': '2.0',
        'id': 21,
        'method': 'tools/call',
        'params': {
          'name': 'start_upload',
          'arguments': {'local_path': anyLocalFile.path, 'remote_dir': '/AI'},
        },
      },
      bearer: issued.plaintextKey,
    );
    final upData = jsonDecode(okUpload.body)['result']['structuredContent'];
    expect(upData['status'], 'queued');
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(cloudProvider.uploadedLocalPaths, contains(anyLocalFile.path));
  });
}
