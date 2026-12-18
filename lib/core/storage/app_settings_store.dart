/// 应用非敏感偏好配置持久化（最近使用的网盘、外观、下载目录、MCP 非明文配置）。
///
/// 严禁在此文件保存任何网盘 Cookie、访问令牌或明文 MCP Key。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 运行期数据目录与隔离上下文。
class AppRuntimeContext {
  /// 显式指定的隔离数据目录（来自 --data-dir 或环境变量 PI_DRIVE_DATA_DIR）。
  static Directory? isolatedDataDir;

  static bool get isIsolated => isolatedDataDir != null;

  /// 解析并准备配置根目录。
  static Future<Directory> resolveDataDirectory() async {
    if (isolatedDataDir != null) {
      await isolatedDataDir!.create(recursive: true);
      return isolatedDataDir!;
    }
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    return dir;
  }

  /// WebView2 隔离数据目录（隔离模式下独立子目录，避免污染原版）。
  static Future<Directory?> resolveWebViewUserDataDir() async {
    if (isolatedDataDir == null) return null;
    final dir = Directory(
      '${isolatedDataDir!.path}${Platform.pathSeparator}webview2_data',
    );
    await dir.create(recursive: true);
    return dir;
  }

  /// 默认下载目录（优先系统 Downloads 目录）。
  static Future<String> resolveDefaultDownloadDir() async {
    if (isolatedDataDir != null) {
      final dir = Directory(
        '${isolatedDataDir!.path}${Platform.pathSeparator}downloads',
      );
      await dir.create(recursive: true);
      return dir.path;
    }
    try {
      final dl = await getDownloadsDirectory();
      if (dl != null) return dl.path;
    } catch (_) {}
    final home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;
    return '$home${Platform.pathSeparator}Downloads';
  }
}

enum AppThemePreference { system, light, dark }

class AppSettings {
  /// 最近一次成功登录的网盘 ID（如 `quark` / `baidu_client` / `pan123`）。
  final String? lastProviderId;

  /// 用户是否主动点击了退出登录（为 true 时下次冷启动停留在登录页，不自动恢复）。
  final bool explicitlyLoggedOut;

  /// 主题偏好。
  final AppThemePreference themePreference;

  /// 是否减少动态效果（除跟随系统外，提供桌面独立开关）。
  final bool reduceMotion;

  /// 默认本地下载目录。
  final String defaultDownloadDir;

  /// 点击右上角关闭按钮时最小化到托盘（默认 false：直接安全退出）。
  final bool closeToTray;

  /// MCP 本地服务是否随启动自动启用。
  final bool mcpEnabled;

  /// MCP 本地回环监听端口（固定绑定 127.0.0.1）。
  final int mcpPort;

  /// 允许 AI 通过 MCP 读写的本地白名单目录（空则自动回退到默认下载目录）。
  final List<String> mcpAllowedLocalDirs;

  const AppSettings({
    this.lastProviderId,
    this.explicitlyLoggedOut = false,
    this.themePreference = AppThemePreference.system,
    this.reduceMotion = false,
    this.defaultDownloadDir = '',
    this.closeToTray = false,
    this.mcpEnabled = false,
    this.mcpPort = 18923,
    this.mcpAllowedLocalDirs = const [],
  });

  static const Object _unset = Object();

  AppSettings copyWith({
    Object? lastProviderId = _unset,
    bool? explicitlyLoggedOut,
    AppThemePreference? themePreference,
    bool? reduceMotion,
    String? defaultDownloadDir,
    bool? closeToTray,
    bool? mcpEnabled,
    int? mcpPort,
    List<String>? mcpAllowedLocalDirs,
  }) {
    return AppSettings(
      lastProviderId: identical(lastProviderId, _unset)
          ? this.lastProviderId
          : lastProviderId as String?,
      explicitlyLoggedOut: explicitlyLoggedOut ?? this.explicitlyLoggedOut,
      themePreference: themePreference ?? this.themePreference,
      reduceMotion: reduceMotion ?? this.reduceMotion,
      defaultDownloadDir: defaultDownloadDir ?? this.defaultDownloadDir,
      closeToTray: closeToTray ?? this.closeToTray,
      mcpEnabled: mcpEnabled ?? this.mcpEnabled,
      mcpPort: mcpPort ?? this.mcpPort,
      mcpAllowedLocalDirs: mcpAllowedLocalDirs ?? this.mcpAllowedLocalDirs,
    );
  }

  List<String> get effectiveAllowedDirs {
    if (mcpAllowedLocalDirs.isNotEmpty) return mcpAllowedLocalDirs;
    if (defaultDownloadDir.isNotEmpty) return [defaultDownloadDir];
    return const [];
  }

  Map<String, dynamic> toJson() => {
        'lastProviderId': lastProviderId,
        'explicitlyLoggedOut': explicitlyLoggedOut,
        'themePreference': themePreference.name,
        'reduceMotion': reduceMotion,
        'defaultDownloadDir': defaultDownloadDir,
        'closeToTray': closeToTray,
        'mcpEnabled': mcpEnabled,
        'mcpPort': mcpPort,
        'mcpAllowedLocalDirs': mcpAllowedLocalDirs,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final themeStr = json['themePreference']?.toString() ?? 'system';
    final theme = AppThemePreference.values.firstWhere(
      (e) => e.name == themeStr,
      orElse: () => AppThemePreference.system,
    );
    final port = (json['mcpPort'] as num?)?.toInt() ?? 18923;
    final dirs = (json['mcpAllowedLocalDirs'] as List?)
            ?.map((e) => e.toString())
            .where((e) => e.trim().isNotEmpty)
            .toList() ??
        const <String>[];
    return AppSettings(
      lastProviderId: json['lastProviderId'] as String?,
      explicitlyLoggedOut: json['explicitlyLoggedOut'] == true,
      themePreference: theme,
      reduceMotion: json['reduceMotion'] == true,
      defaultDownloadDir: (json['defaultDownloadDir'] as String?) ?? '',
      closeToTray: json['closeToTray'] == true,
      mcpEnabled: json['mcpEnabled'] == true,
      mcpPort: (port >= 1024 && port <= 65535) ? port : 18923,
      mcpAllowedLocalDirs: dirs,
    );
  }
}

abstract class AppSettingsStore {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings);
}

class FileAppSettingsStore implements AppSettingsStore {
  final Future<Directory> Function() _dirResolver;

  FileAppSettingsStore({Future<Directory> Function()? dirResolver})
      : _dirResolver = dirResolver ?? AppRuntimeContext.resolveDataDirectory;

  Future<File> _file() async {
    final dir = await _dirResolver();
    return File('${dir.path}${Platform.pathSeparator}settings.json');
  }

  @override
  Future<AppSettings> load() async {
    final file = await _file();
    AppSettings settings = const AppSettings();
    if (await file.exists()) {
      try {
        final raw = await file.readAsString();
        final json = jsonDecode(raw) as Map<String, dynamic>;
        settings = AppSettings.fromJson(json);
      } catch (_) {
        settings = const AppSettings();
      }
    }
    if (settings.defaultDownloadDir.isEmpty) {
      final fallback = await AppRuntimeContext.resolveDefaultDownloadDir();
      settings = settings.copyWith(defaultDownloadDir: fallback);
    }
    return settings;
  }

  @override
  Future<void> save(AppSettings settings) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(settings.toJson()),
      flush: true,
    );
    if (await file.exists()) {
      await file.delete();
    }
    await tmp.rename(file.path);
  }
}

class MemoryAppSettingsStore implements AppSettingsStore {
  AppSettings _settings;

  MemoryAppSettingsStore([this._settings = const AppSettings()]);

  @override
  Future<AppSettings> load() async => _settings;

  @override
  Future<void> save(AppSettings settings) async {
    _settings = settings;
  }
}
