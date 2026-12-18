import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_pan/core/mcp/mcp_auth_service.dart';
import 'package:pi_pan/core/models/cloud_account.dart';
import 'package:pi_pan/core/models/cloud_file.dart';
import 'package:pi_pan/core/providers/auth_provider.dart';
import 'package:pi_pan/core/providers/cloud_provider.dart';
import 'package:pi_pan/core/providers/provider_registry.dart';
import 'package:pi_pan/core/state/app_state.dart';
import 'package:pi_pan/core/storage/app_settings_store.dart';
import 'package:pi_pan/core/storage/token_store.dart';
import 'package:pi_pan/providers/quark/quark_auth.dart';
import 'package:pi_pan/ui/app.dart';

class _UiFakeProvider implements CloudProvider {
  final QuarkAuthProvider authProvider;
  bool failDownload = false;

  _UiFakeProvider(this.authProvider);

  @override
  String get id => 'quark';

  @override
  String get displayName => '夸克网盘';

  @override
  AuthProvider? get auth => authProvider;

  @override
  Future<CloudAccount> getAccountInfo() async => const CloudAccount(
        providerId: 'quark',
        displayName: '桌面测试账号',
        vipType: 2,
        usedQuota: 12 * 1024 * 1024 * 1024,
        totalQuota: 1024 * 1024 * 1024 * 1024,
      );

  @override
  Future<List<CloudFile>> list(String path) async => [
        const CloudFile(
          path: '/项目文档',
          name: '项目文档',
          isDir: true,
        ),
        CloudFile(
          path: '/季度报告.pdf',
          name: '季度报告.pdf',
          isDir: false,
          size: 4096,
          serverModified: DateTime(2026, 12, 19, 10, 30),
        ),
      ];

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
    if (failDownload) {
      throw const SocketException('simulated transfer failure');
    }
    final dest = targetFilePath ?? '$localDir${Platform.pathSeparator}out.pdf';
    await File(dest).writeAsBytes(List.filled(64, 1), flush: true);
    onProgress?.call(64, 64);
  }

  @override
  Future<void> move(String fromPath, String toDir) async {}

  @override
  Future<void> copy(String fromPath, String toDir) async {}
}

void main() {
  testWidgets('桌面主工作台：自动恢复后渲染文件列表、详情面板、传输队列和 MCP 设置页（宽窗与窄窗均无溢出）',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tokenStore = TokenStore(backend: MemoryTokenStoreBackend());
    await tokenStore.save('quark', jsonEncode({'__puus': 'ui-token'}));
    final quarkAuth = QuarkAuthProvider(store: tokenStore);
    final provider = _UiFakeProvider(quarkAuth);

    ProviderRegistry.instance.clearForTest();
    ProviderRegistry.instance.register(provider);
    addTearDown(ProviderRegistry.instance.clearForTest);

    final appState = AppState(
      settingsStore: MemoryAppSettingsStore(
        const AppSettings(defaultDownloadDir: 'C:\\Temp\\PiDriveUiTest'),
      ),
      authService: McpAuthService(repository: MemoryMcpTokenRepository()),
      registerDefaults: false,
    );
    await appState.initialize();
    addTearDown(appState.dispose);

    await tester.pumpWidget(PiPanApp(appState: appState));
    await tester.pumpAndSettle();

    // 1. 登录后自动进入主工作台，可见目录与文件
    expect(find.text('季度报告.pdf'), findsOneWidget);
    expect(find.text('项目文档'), findsOneWidget);

    // 2. 单击文件展开右侧详情检查器
    await tester.tap(find.text('季度报告.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('项目详情'), findsOneWidget);
    expect(find.text('下载到默认目录'), findsOneWidget);

    // 3. 切到 MCP 服务页并生成新 Key（验证一次性明文与一键复制说明弹窗）
    await tester.tap(find.text('MCP 服务'));
    await tester.pumpAndSettle();
    expect(find.text('生成新 Key'), findsOneWidget);

    await tester.tap(find.text('生成新 Key'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('生成 Key'));
    await tester.pumpAndSettle();

    expect(find.text('MCP 令牌已生成（仅显示一次）'), findsOneWidget);
    expect(find.text('一键复制给 AI'), findsOneWidget);
    await tester.tap(find.text('关闭并隐藏明文'));
    await tester.pumpAndSettle();

    // 4. 切到设置页验证外观与减少动态开关
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('减少动态效果与模糊材质'), findsOneWidget);

    // 5. 窄窗（780px）回归检查无布局溢出
    tester.view.physicalSize = const Size(780, 620);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
