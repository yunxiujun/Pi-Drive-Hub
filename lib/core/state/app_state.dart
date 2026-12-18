/// 应用全局状态：冷启动会话恢复、多网盘隔离切换、传输管理、本地 MCP 服务与安全退出协调。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../mcp/mcp_auth_service.dart';
import '../mcp/mcp_server.dart';
import '../models/cloud_account.dart';
import '../providers/auth_error.dart';
import '../providers/cloud_provider.dart';
import '../providers/provider_registry.dart';
import '../storage/app_settings_store.dart';
import 'download_manager.dart';
import 'upload_manager.dart';

enum SessionBootstrapStatus {
  /// 尚未初始化
  idle,

  /// 冷启动正在恢复本地已保存会话
  restoring,

  /// 已登录并准备就绪
  ready,

  /// 需要登录（无已保存会话、上次主动注销、或会话明确失效）
  needsLogin,

  /// 恢复时遇到网络或服务端临时故障（已保留凭据，可一键重试）
  restoreError,
}

enum ProviderConnectStatus {
  connected,
  noCredentials,
  unauthorized,
  networkError,
}

class ProviderConnectResult {
  final ProviderConnectStatus status;
  final ClassifiedError? error;

  const ProviderConnectResult(this.status, {this.error});

  bool get ok => status == ProviderConnectStatus.connected;
}

class AppState extends ChangeNotifier implements McpDriveFacade {
  final AppSettingsStore _settingsStore;
  final McpAuthService mcpAuthService;
  late final McpServer mcpServer;

  @override
  final DownloadManager downloadManager = DownloadManager();

  @override
  final UploadManager uploadManager = UploadManager();

  AppSettings _settings = const AppSettings();
  AppSettings get settings => _settings;

  SessionBootstrapStatus _bootstrapStatus = SessionBootstrapStatus.idle;
  SessionBootstrapStatus get bootstrapStatus => _bootstrapStatus;

  /// 正在恢复或上次恢复失败的网盘 ID
  String? _pendingRestoreProviderId;
  String? get pendingRestoreProviderId => _pendingRestoreProviderId;

  /// 脱敏后的恢复/登录错误说明
  ClassifiedError? _lastAuthError;
  ClassifiedError? get lastAuthError => _lastAuthError;

  /// 当前激活的网盘
  CloudProvider? _currentProvider;
  @override
  CloudProvider? get currentProvider => _currentProvider;

  /// 各网盘已验证的账号信息（切网盘不串号）
  final Map<String, CloudAccount> _accountsByProvider = {};

  /// 检测到本地保存过凭据的网盘 ID 集合
  final Set<String> _savedProviderIds = {};
  @override
  Set<String> get savedProviderIds => Set.unmodifiable(_savedProviderIds);

  /// 当前激活账号信息
  @override
  CloudAccount? get currentAccount =>
      _currentProvider == null ? null : _accountsByProvider[_currentProvider!.id];

  CloudAccount? get account => currentAccount;

  CloudAccount? accountFor(String providerId) => _accountsByProvider[providerId];

  bool get isLoggedIn => _currentProvider != null && currentAccount != null;

  @override
  List<CloudProvider> get providers => ProviderRegistry.instance.all;

  @override
  String get defaultDownloadDir => _settings.defaultDownloadDir;

  @override
  List<String> get allowedLocalDirs => _settings.effectiveAllowedDirs;

  ThemeMode get themeMode {
    switch (_settings.themePreference) {
      case AppThemePreference.light:
        return ThemeMode.light;
      case AppThemePreference.dark:
        return ThemeMode.dark;
      case AppThemePreference.system:
        return ThemeMode.system;
    }
  }

  bool get reduceMotion => _settings.reduceMotion;

  bool _initialized = false;
  bool _preparingExit = false;

  AppState({
    AppSettingsStore? settingsStore,
    McpAuthService? authService,
    bool registerDefaults = true,
  })  : _settingsStore = settingsStore ?? FileAppSettingsStore(),
        mcpAuthService = authService ?? McpAuthService() {
    if (registerDefaults) {
      setupDefaultProviders();
    }
    mcpServer = McpServer(authService: mcpAuthService, facade: this);
  }

  /// 冷启动初始化（幂等，仅执行一次）：加载偏好、扫描已存凭据、按需启动 MCP、自动恢复上次登录会话。
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    _settings = await _settingsStore.load();
    await mcpAuthService.load();
    await refreshSavedCredentials();

    if (_settings.mcpEnabled) {
      await mcpServer.start(port: _settings.mcpPort);
    }

    // 主动退出账号后保持注销状态，不自动登录
    if (_settings.explicitlyLoggedOut) {
      _bootstrapStatus = SessionBootstrapStatus.needsLogin;
      notifyListeners();
      return;
    }

    final candidateId = _pickAutoRestoreProviderId();
    if (candidateId == null) {
      _bootstrapStatus = SessionBootstrapStatus.needsLogin;
      notifyListeners();
      return;
    }

    await _runBootstrapRestore(candidateId);
  }

  /// 确定冷启动待恢复的网盘：
  /// 1. 优先最近登录的网盘；
  /// 2. 兼容旧版 1.0.1 升级（无 lastProviderId）：按夸克 → 百度 → 123 探测已有凭据。
  String? _pickAutoRestoreProviderId() {
    final last = _settings.lastProviderId;
    if (last != null &&
        ProviderRegistry.instance.byId(last) != null &&
        _savedProviderIds.contains(last)) {
      return last;
    }
    const fallbackOrder = ['quark', 'baidu_client', 'pan123'];
    for (final id in fallbackOrder) {
      if (ProviderRegistry.instance.byId(id) != null &&
          _savedProviderIds.contains(id)) {
        return id;
      }
    }
    for (final p in providers) {
      if (_savedProviderIds.contains(p.id)) return p.id;
    }
    return null;
  }

  Future<void> _runBootstrapRestore(String providerId) async {
    _pendingRestoreProviderId = providerId;
    _lastAuthError = null;
    _bootstrapStatus = SessionBootstrapStatus.restoring;
    notifyListeners();

    final result = await connectProvider(
      providerId,
      preserveCurrentOnFailure: false,
    );
    if (result.ok) {
      _bootstrapStatus = SessionBootstrapStatus.ready;
      _pendingRestoreProviderId = null;
      notifyListeners();
      return;
    }

    _lastAuthError = result.error;
    if (result.status == ProviderConnectStatus.networkError) {
      // 网络/超时故障：保留本地凭据，提供重试入口
      _bootstrapStatus = SessionBootstrapStatus.restoreError;
    } else {
      _bootstrapStatus = SessionBootstrapStatus.needsLogin;
    }
    notifyListeners();
  }

  /// 在恢复失败页点击「重试」
  Future<void> retryBootstrapRestore() async {
    final target = _pendingRestoreProviderId ?? _pickAutoRestoreProviderId();
    if (target == null) {
      _bootstrapStatus = SessionBootstrapStatus.needsLogin;
      notifyListeners();
      return;
    }
    await _runBootstrapRestore(target);
  }

  /// 从恢复失败页切换到手动登录页（仍保留本地凭据，不清理）
  void enterManualLogin() {
    _bootstrapStatus = SessionBootstrapStatus.needsLogin;
    notifyListeners();
  }

  /// 扫描所有网盘是否存在本地保存的加密凭据（仅检存在性，不打印任何凭据）。
  Future<void> refreshSavedCredentials() async {
    _savedProviderIds.clear();
    for (final p in providers) {
      final auth = p.auth;
      if (auth != null) {
        try {
          if (await auth.hasSavedCredentials()) {
            _savedProviderIds.add(p.id);
          }
        } catch (_) {}
      }
    }
    notifyListeners();
  }

  /// 连接/切换指定网盘：先将本地加密凭据恢复进内存，再校验账号信息。
  ///
  /// - 若目标网盘已是当前激活网盘且已登录，直接成功返回（不取消正在进行的传输任务）。
  /// - 切换网盘时不清除其他网盘的已存凭据，避免串号或丢失登录态。
  /// - 仅在明确认证失效时返回 unauthorized；网络/超时故障返回 networkError 且保留凭据。
  Future<ProviderConnectResult> connectProvider(
    String providerId, {
    bool forceRefresh = false,
    bool preserveCurrentOnFailure = true,
  }) async {
    final provider = ProviderRegistry.instance.byId(providerId);
    if (provider == null) {
      return const ProviderConnectResult(ProviderConnectStatus.noCredentials);
    }

    if (!forceRefresh &&
        _currentProvider?.id == providerId &&
        _accountsByProvider.containsKey(providerId)) {
      return const ProviderConnectResult(ProviderConnectStatus.connected);
    }

    final auth = provider.auth;
    if (auth == null) {
      return const ProviderConnectResult(ProviderConnectStatus.noCredentials);
    }

    final restored = await auth.restoreSession();
    if (!restored) {
      _savedProviderIds.remove(providerId);
      _accountsByProvider.remove(providerId);
      notifyListeners();
      return const ProviderConnectResult(ProviderConnectStatus.noCredentials);
    }

    try {
      final account = await provider.getAccountInfo();
      _currentProvider = provider;
      _accountsByProvider[providerId] = account;
      _savedProviderIds.add(providerId);
      _lastAuthError = null;
      _pendingRestoreProviderId = null;
      _bootstrapStatus = SessionBootstrapStatus.ready;

      downloadManager.applyVipConcurrency(account.vipType ?? 0);

      // 记录最近使用的网盘标识，关闭后重开自动恢复
      await updateSettings(
        _settings.copyWith(
          lastProviderId: providerId,
          explicitlyLoggedOut: false,
        ),
      );
      notifyListeners();
      return const ProviderConnectResult(ProviderConnectStatus.connected);
    } catch (e) {
      final classified = classifyAuthError(e);
      if (classified.isUnauthorized) {
        _accountsByProvider.remove(providerId);
        if (!preserveCurrentOnFailure) {
          _currentProvider = null;
        }
        _lastAuthError = classified;
        notifyListeners();
        return ProviderConnectResult(
          ProviderConnectStatus.unauthorized,
          error: classified,
        );
      }
      // 网络或临时服务端异常：保留本地凭据，不清除
      if (!preserveCurrentOnFailure) {
        _currentProvider = null;
      }
      _lastAuthError = classified;
      notifyListeners();
      return ProviderConnectResult(
        ProviderConnectStatus.networkError,
        error: classified,
      );
    }
  }

  /// 兼容旧接口名：供登录页扫码/账密成功后调用。
  Future<bool> selectProvider(String providerId) async {
    final res = await connectProvider(
      providerId,
      forceRefresh: true,
      preserveCurrentOnFailure: false,
    );
    return res.ok;
  }

  /// 注销指定（或当前）网盘：仅清除对应网盘的凭据与内存会话，不影响其他网盘。
  Future<void> logout({String? providerId}) async {
    final targetId = providerId ?? _currentProvider?.id;
    if (targetId == null) return;

    final provider = ProviderRegistry.instance.byId(targetId);
    // 取消该网盘进行中的任务（保留其他网盘已完成记录）
    for (final t in List.of(downloadManager.tasks)) {
      if (t.providerId == targetId && t.status != DownloadStatus.done) {
        downloadManager.cancel(t.id);
      }
    }
    for (final t in List.of(uploadManager.tasks)) {
      if (t.providerId == targetId && t.status != UploadStatus.done) {
        uploadManager.cancel(t.id);
      }
    }

    await provider?.auth?.logout();
    _accountsByProvider.remove(targetId);
    _savedProviderIds.remove(targetId);

    if (_currentProvider?.id == targetId) {
      _currentProvider = null;
      _bootstrapStatus = SessionBootstrapStatus.needsLogin;
      _lastAuthError = null;
      await updateSettings(
        _settings.copyWith(
          lastProviderId: null,
          explicitlyLoggedOut: true,
        ),
      );
    } else if (_settings.lastProviderId == targetId) {
      await updateSettings(_settings.copyWith(lastProviderId: null));
    }
    notifyListeners();
  }

  // ==================== 偏好与 MCP 配置管理 ====================

  Future<void> updateSettings(AppSettings next) async {
    _settings = next;
    await _settingsStore.save(_settings);
    notifyListeners();
  }

  Future<void> setThemePreference(AppThemePreference pref) =>
      updateSettings(_settings.copyWith(themePreference: pref));

  Future<void> setReduceMotion(bool value) =>
      updateSettings(_settings.copyWith(reduceMotion: value));

  Future<void> setCloseToTray(bool value) =>
      updateSettings(_settings.copyWith(closeToTray: value));

  Future<void> setDefaultDownloadDir(String dir) async {
    final trimmed = dir.trim();
    if (trimmed.isEmpty) return;
    final dirs = List<String>.from(_settings.mcpAllowedLocalDirs);
    if (dirs.isNotEmpty && !dirs.contains(trimmed)) {
      dirs.add(trimmed);
    }
    await updateSettings(
      _settings.copyWith(
        defaultDownloadDir: trimmed,
        mcpAllowedLocalDirs: dirs,
      ),
    );
  }

  Future<bool> setMcpEnabled(bool enabled, {int? port}) async {
    final targetPort = port ?? _settings.mcpPort;
    if (enabled) {
      final ok = await mcpServer.start(port: targetPort);
      if (!ok) {
        notifyListeners();
        return false;
      }
      await updateSettings(
        _settings.copyWith(mcpEnabled: true, mcpPort: mcpServer.port),
      );
      return true;
    } else {
      await mcpServer.stop();
      await updateSettings(
        _settings.copyWith(mcpEnabled: false, mcpPort: targetPort),
      );
      return true;
    }
  }

  Future<bool> restartMcpOnPort(int port) async {
    if (port < 1024 || port > 65535) return false;
    await updateSettings(_settings.copyWith(mcpPort: port));
    if (mcpServer.isRunning) {
      return mcpServer.start(port: port);
    }
    return true;
  }

  Future<void> setMcpAllowedLocalDirs(List<String> dirs) =>
      updateSettings(_settings.copyWith(mcpAllowedLocalDirs: dirs));

  // ==================== McpDriveFacade 实现 ====================

  @override
  Future<CloudProvider> resolveReadyProvider(String? providerId) async {
    final targetId = (providerId == null || providerId.trim().isEmpty)
        ? _currentProvider?.id
        : providerId.trim();
    if (targetId == null) {
      throw StateError('当前尚未登录任何网盘，请先在 PI 网盘桌面端完成登录。');
    }
    final provider = ProviderRegistry.instance.byId(targetId);
    if (provider == null) {
      throw StateError('未知网盘通道: $targetId');
    }
    if (_accountsByProvider.containsKey(targetId)) {
      return provider;
    }
    // 尝试静默恢复目标网盘的已保存会话（不切换当前 UI 激活视图）
    final auth = provider.auth;
    if (auth == null || !await auth.restoreSession()) {
      throw StateError('${provider.displayName}尚未登录，请先在桌面端扫码或登录。');
    }
    final acc = await provider.getAccountInfo();
    _accountsByProvider[targetId] = acc;
    _savedProviderIds.add(targetId);
    notifyListeners();
    return provider;
  }

  // ==================== 安全退出协调 ====================

  /// 退出前优雅停止进行中的读写任务与 MCP HTTP 服务，确保无残留句柄与端口占用。
  Future<void> prepareForExit() async {
    if (_preparingExit) return;
    _preparingExit = true;
    try {
      await Future.wait([
        downloadManager.cancelAllAndWait(timeout: const Duration(seconds: 2)),
        uploadManager.cancelAllAndWait(timeout: const Duration(seconds: 2)),
        mcpServer.stop(),
      ]);
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(mcpServer.stop());
    mcpServer.dispose();
    mcpAuthService.dispose();
    downloadManager.dispose();
    uploadManager.dispose();
    super.dispose();
  }
}
