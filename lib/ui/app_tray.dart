/// 系统托盘与优雅退出管理：
/// - 彻底移除 dart:io 的 exit(0) 强制终止，改为先停止后台任务与服务、销毁托盘、
///   解除 preventClose 再走标准 Win32 windowManager.destroy()，根治 Windows
///   关闭时触发 `Unknown Hard Error` 的进程卸载异常。
/// - 增加重入锁，防止连续点击关闭按钮或托盘退出并发执行。
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

/// 托盘图标 asset 路径（Windows 需 .ico）
const String _trayIconAsset = 'assets/app_icon.ico';

class AppTray {
  static bool _initialized = false;
  static bool _exiting = false;
  static Future<void> Function()? _onBeforeExit;

  /// 是否已初始化
  static bool get initialized => _initialized;

  /// 是否正在执行安全退出流程
  static bool get isExiting => _exiting;

  /// 注册退出前清理钩子（停止下载/上传文件句柄与本地 MCP 服务）。
  static void registerBeforeExit(Future<void> Function()? callback) {
    _onBeforeExit = callback;
  }

  /// 初始化托盘与窗口行为（在 runApp 前调用）。
  /// 注意：不在此处提前 setPreventClose(true)，改为在根 Widget 注册
  /// WindowListener 后再启用拦截，消除冷启动瞬间点关闭被吞掉的竞态窗口。
  static Future<void> init() async {
    if (_initialized) return;

    await windowManager.ensureInitialized();

    // 设定合理的桌面窗口最小尺寸，避免窄窗布局挤坏
    try {
      await windowManager.setMinimumSize(const Size(760, 520));
    } catch (_) {}

    try {
      await trayManager.setIcon(_trayIconAsset);
    } catch (e) {
      debugPrint('[tray] setIcon 失败: $e');
    }
    await trayManager.setToolTip('PI 网盘 · Pi Drive Hub');
    await trayManager.setContextMenu(Menu(items: [
      MenuItem(key: 'show', label: '打开主窗口'),
      MenuItem.separator(),
      MenuItem(key: 'exit', label: '安全退出'),
    ]));

    _initialized = true;
  }

  /// 监听器挂载完成后开启关闭拦截。
  static Future<void> enableCloseInterception() async {
    if (!_initialized || _exiting) return;
    try {
      await windowManager.setPreventClose(true);
    } catch (_) {}
  }

  /// 隐藏/最小化到托盘（使用 minimize 避免 setSkipTaskbar 已知插件崩溃）
  static Future<void> hideToTray() async {
    if (!_initialized || _exiting) return;
    await windowManager.minimize();
  }

  /// 从托盘恢复主窗口
  static Future<void> showFromTray() async {
    if (!_initialized || _exiting) return;
    if (await windowManager.isMinimized()) {
      await windowManager.restore();
    }
    await windowManager.show();
    await windowManager.focus();
  }

  /// 优雅安全退出：
  /// 1. 防止重入；
  /// 2. 等待下载/上传文件句柄与 MCP HTTP 服务优雅停止；
  /// 3. 安全销毁托盘图标；
  /// 4. 解除关闭拦截并调用标准 Win32 windowManager.destroy()，
  ///    让 FlutterWindow::OnDestroy -> PostQuitMessage(0) -> CoUninitialize 完整执行。
  static Future<void> exitApp() async {
    if (_exiting) return;
    _exiting = true;

    try {
      await _onBeforeExit?.call().timeout(const Duration(seconds: 4));
    } catch (_) {}

    if (_initialized) {
      try {
        await trayManager.destroy();
      } catch (_) {}
      try {
        await windowManager.setPreventClose(false);
      } catch (_) {}
      try {
        // 必须调用 close()（投递 WM_SYSCOMMAND/SC_CLOSE -> WM_CLOSE -> DestroyWindow），
        // 绝不能调用 destroy()（其内部仅 PostQuitMessage(0)，会导致 HWND 直到
        // CoUninitialize 与 ~FlutterWindow 后才销毁，触发 0xC000041D 回调崩溃）。
        await windowManager.close();
      } catch (_) {}
    }
  }
}

/// 应用托盘与窗口关闭监听器：接入 TrayListener + WindowListener。
mixin AppTrayMixin<T extends StatefulWidget> on State<T>
    implements TrayListener, WindowListener {
  /// 是否在点关闭按钮时隐藏到托盘（由设置决定；默认 false 直接安全退出）
  bool get shouldHideToTrayOnClose => false;

  @override
  void onWindowMinimize() async {}

  @override
  void onWindowClose() async {
    if (AppTray.isExiting) return;
    if (shouldHideToTrayOnClose) {
      await AppTray.hideToTray();
      return;
    }
    await AppTray.exitApp();
  }

  @override
  void onWindowRestore() async {}

  @override
  void onWindowFocus() {}

  @override
  void onWindowBlur() {}

  @override
  void onWindowMaximize() async {}

  @override
  void onWindowUnmaximize() async {}

  @override
  void onWindowEnterFullScreen() async {}

  @override
  void onWindowLeaveFullScreen() async {}

  @override
  void onWindowMove() async {}

  @override
  void onWindowResize() async {}

  @override
  void onWindowResized() async {}

  @override
  void onWindowMoved() async {}

  @override
  void onWindowDocked() async {}

  @override
  void onWindowUndocked() async {}

  @override
  void onWindowEvent(String eventName) {}

  DateTime? _lastLeftClick;

  @override
  void onTrayIconMouseDown() {
    final now = DateTime.now();
    if (_lastLeftClick != null &&
        now.difference(_lastLeftClick!) < const Duration(milliseconds: 300)) {
      _lastLeftClick = null;
      AppTray.showFromTray();
    } else {
      _lastLeftClick = now;
    }
  }

  @override
  void onTrayIconRightMouseDown() {
    if (AppTray.isExiting) return;
    trayManager.popUpContextMenu();
  }

  @override
  void onTrayIconMouseUp() {}

  @override
  void onTrayIconRightMouseUp() {}

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'show':
        AppTray.showFromTray();
        break;
      case 'exit':
        AppTray.exitApp();
        break;
    }
  }
}
