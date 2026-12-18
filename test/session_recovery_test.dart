import 'dart:convert';
import 'dart:io';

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
import 'package:pi_pan/providers/baidu_client/baidu_client_api.dart';
import 'package:pi_pan/providers/baidu_client/baidu_client_auth.dart';
import 'package:pi_pan/providers/quark/quark_api.dart';
import 'package:pi_pan/providers/quark/quark_auth.dart';

class _FakeQuarkProvider implements CloudProvider {
  final QuarkAuthProvider authProvider;
  Object? nextAccountError;
  CloudAccount account;

  _FakeQuarkProvider({
    required this.authProvider,
    required this.account,
  });

  @override
  String get id => 'quark';

  @override
  String get displayName => '夸克网盘';

  @override
  AuthProvider? get auth => authProvider;

  @override
  Future<CloudAccount> getAccountInfo() async {
    // 验证恢复流程确实把 Cookie 加载进了内存 CookieJar
    if (authProvider.cookieJar.get('__puus') == null) {
      throw QuarkApiException(401, '内存 CookieJar 未恢复');
    }
    if (nextAccountError != null) {
      throw nextAccountError!;
    }
    return account;
  }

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
  }) async {}

  @override
  Future<void> move(String fromPath, String toDir) async {}

  @override
  Future<void> copy(String fromPath, String toDir) async {}
}

class _FakeBaiduProvider implements CloudProvider {
  final BaiduClientAuthProvider authProvider;
  Object? nextAccountError;
  CloudAccount account;

  _FakeBaiduProvider({
    required this.authProvider,
    required this.account,
  });

  @override
  String get id => 'baidu_client';

  @override
  String get displayName => '百度网盘';

  @override
  AuthProvider? get auth => authProvider;

  @override
  Future<CloudAccount> getAccountInfo() async {
    if (authProvider.cookieJar.get('BDUSS') == null) {
      throw BaiduClientApiException(-6, '未登录');
    }
    if (nextAccountError != null) {
      throw nextAccountError!;
    }
    return account;
  }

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
  }) async {}

  @override
  Future<void> move(String fromPath, String toDir) async {}

  @override
  Future<void> copy(String fromPath, String toDir) async {}
}

void main() {
  late MemoryTokenStoreBackend tokenBackend;
  late TokenStore tokenStore;
  late MemoryAppSettingsStore settingsStore;
  late QuarkAuthProvider quarkAuth;
  late BaiduClientAuthProvider baiduAuth;
  late _FakeQuarkProvider quarkProvider;
  late _FakeBaiduProvider baiduProvider;

  void setupRegistry() {
    ProviderRegistry.instance.clearForTest();
    quarkAuth = QuarkAuthProvider(store: tokenStore);
    baiduAuth = BaiduClientAuthProvider(store: tokenStore);
    quarkProvider = _FakeQuarkProvider(
      authProvider: quarkAuth,
      account: const CloudAccount(
        providerId: 'quark',
        displayName: '测试夸克账号',
        vipType: 2,
      ),
    );
    baiduProvider = _FakeBaiduProvider(
      authProvider: baiduAuth,
      account: const CloudAccount(
        providerId: 'baidu_client',
        displayName: '测试百度账号',
        vipType: 2,
      ),
    );
    ProviderRegistry.instance.register(baiduProvider);
    ProviderRegistry.instance.register(quarkProvider);
  }

  setUp(() {
    tokenBackend = MemoryTokenStoreBackend();
    tokenStore = TokenStore(backend: tokenBackend);
    settingsStore = MemoryAppSettingsStore(const AppSettings());
    setupRegistry();
  });

  tearDown(() {
    ProviderRegistry.instance.clearForTest();
  });

  test('夸克登录后冷启动两次均自动恢复 CookieJar 并直达就绪态', () async {
    await tokenStore.save('quark', jsonEncode({'__puus': 'fake-puus-token'}));

    // 模拟首次登录成功
    final firstRun = AppState(
      settingsStore: settingsStore,
      authService: McpAuthService(repository: MemoryMcpTokenRepository()),
      registerDefaults: false,
    );
    await firstRun.initialize();
    expect(firstRun.isLoggedIn, isTrue);
    expect(firstRun.currentProvider?.id, 'quark');
    expect(firstRun.settings.lastProviderId, 'quark');
    firstRun.dispose();

    // 模拟进程重启 1（重建空的 CookieJar）
    setupRegistry();
    final secondRun = AppState(
      settingsStore: settingsStore,
      authService: McpAuthService(repository: MemoryMcpTokenRepository()),
      registerDefaults: false,
    );
    await secondRun.initialize();
    expect(secondRun.bootstrapStatus, SessionBootstrapStatus.ready);
    expect(secondRun.isLoggedIn, isTrue);
    expect(secondRun.currentProvider?.id, 'quark');
    expect(quarkAuth.cookieJar.get('__puus'), 'fake-puus-token');
    secondRun.dispose();

    // 模拟进程重启 2
    setupRegistry();
    final thirdRun = AppState(
      settingsStore: settingsStore,
      authService: McpAuthService(repository: MemoryMcpTokenRepository()),
      registerDefaults: false,
    );
    await thirdRun.initialize();
    expect(thirdRun.isLoggedIn, isTrue);
    expect(thirdRun.currentProvider?.id, 'quark');
    thirdRun.dispose();
  });

  test('断网或超时恢复失败时保留本地凭据，联网后点击重试可恢复', () async {
    await tokenStore.save('quark', jsonEncode({'__puus': 'fake-puus-token'}));
    quarkProvider.nextAccountError =
        const SocketException('Failed host lookup');

    final appState = AppState(
      settingsStore: settingsStore,
      authService: McpAuthService(repository: MemoryMcpTokenRepository()),
      registerDefaults: false,
    );
    await appState.initialize();

    expect(appState.isLoggedIn, isFalse);
    expect(appState.bootstrapStatus, SessionBootstrapStatus.restoreError);
    expect(await tokenStore.has('quark'), isTrue);

    // 模拟网络恢复并重试
    quarkProvider.nextAccountError = null;
    await appState.retryBootstrapRestore();
    expect(appState.bootstrapStatus, SessionBootstrapStatus.ready);
    expect(appState.isLoggedIn, isTrue);
    expect(appState.currentProvider?.id, 'quark');
    appState.dispose();
  });

  test('凭证明确过期（401）时退回登录页并给出脱敏提示', () async {
    await tokenStore.save('quark', jsonEncode({'__puus': 'expired-token'}));
    quarkProvider.nextAccountError = QuarkApiException(401, '登录失效');

    final appState = AppState(
      settingsStore: settingsStore,
      authService: McpAuthService(repository: MemoryMcpTokenRepository()),
      registerDefaults: false,
    );
    await appState.initialize();

    expect(appState.isLoggedIn, isFalse);
    expect(appState.bootstrapStatus, SessionBootstrapStatus.needsLogin);
    expect(appState.lastAuthError?.isUnauthorized, isTrue);
    expect(appState.lastAuthError?.userMessage.contains('expired-token'), isFalse);
    appState.dispose();
  });

  test('主动注销后重启保持未登录，且注销夸克不影响百度已保存会话', () async {
    await tokenStore.save('quark', jsonEncode({'__puus': 'q-val'}));
    await tokenStore.save('baidu_client', jsonEncode({'BDUSS': 'b-val'}));

    final appState = AppState(
      settingsStore: settingsStore,
      authService: McpAuthService(repository: MemoryMcpTokenRepository()),
      registerDefaults: false,
    );
    await appState.initialize();
    expect(appState.currentProvider?.id, 'quark');

    // 切换到百度不串号、不清空夸克凭据
    final switchRes = await appState.connectProvider('baidu_client');
    expect(switchRes.ok, isTrue);
    expect(appState.currentProvider?.id, 'baidu_client');
    expect(await tokenStore.has('quark'), isTrue);

    // 注销当前（百度），应不影响夸克凭据
    await appState.logout();
    expect(appState.isLoggedIn, isFalse);
    expect(await tokenStore.has('baidu_client'), isFalse);
    expect(await tokenStore.has('quark'), isTrue);
    expect(appState.settings.explicitlyLoggedOut, isTrue);
    appState.dispose();

    // 重启后因主动注销，保持登录页不自动登录
    setupRegistry();
    final restarted = AppState(
      settingsStore: settingsStore,
      authService: McpAuthService(repository: MemoryMcpTokenRepository()),
      registerDefaults: false,
    );
    await restarted.initialize();
    expect(restarted.isLoggedIn, isFalse);
    expect(restarted.bootstrapStatus, SessionBootstrapStatus.needsLogin);
    expect(restarted.savedProviderIds.contains('quark'), isTrue);
    restarted.dispose();
  });
}
