import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'core/state/app_state.dart';
import 'core/storage/app_settings_store.dart';
import 'core/storage/token_store.dart';
import 'ui/app.dart';
import 'ui/app_tray.dart';

/// 解析隔离运行参数：`--data-dir=<path>` 或环境变量 `PI_DRIVE_DATA_DIR`。
/// 启用后偏好配置、隔离凭据和 WebView2 用户目录均物理隔离，不触碰原版数据。
String? _resolveIsolatedDataDir(List<String> args) {
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg.startsWith('--data-dir=')) {
      final v = arg.substring('--data-dir='.length).trim();
      if (v.isNotEmpty) return v;
    } else if (arg == '--data-dir' && i + 1 < args.length) {
      final v = args[i + 1].trim();
      if (v.isNotEmpty) return v;
    }
  }
  final envDir = Platform.environment['PI_DRIVE_DATA_DIR']?.trim();
  if (envDir != null && envDir.isNotEmpty) return envDir;
  return null;
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final isolatedPath = _resolveIsolatedDataDir(args);
  if (isolatedPath != null) {
    final dir = Directory(isolatedPath);
    await dir.create(recursive: true);
    AppRuntimeContext.isolatedDataDir = dir;
    TokenStore.configureDefaultBackend(IsolatedFileTokenStoreBackend(dir));
  }

  try {
    await AppTray.init();
  } catch (e) {
    debugPrint('[tray] init 失败: $e');
  }

  final appState = AppState();
  AppTray.registerBeforeExit(appState.prepareForExit);

  // 先渲染界面（展示平滑恢复态），同时异步执行冷启动会话恢复
  runApp(PiPanApp(appState: appState));
  unawaited(appState.initialize());
}
