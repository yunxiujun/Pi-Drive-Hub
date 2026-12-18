/// 应用根组件：双主题（浅/深/跟随系统）+ 托盘/窗口关闭协作 + 启动状态路由。
library;

import 'package:flutter/material.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../core/i18n/strings.dart';
import '../core/state/app_state.dart';
import 'app_tray.dart';
import 'login_page.dart';
import 'pi_logo.dart';
import 'theme/app_theme.dart';
import 'widgets/refined_widgets.dart';
import 'workspace_shell.dart';

class PiPanApp extends StatefulWidget {
  final AppState appState;

  const PiPanApp({super.key, required this.appState});

  @override
  State<PiPanApp> createState() => _PiPanAppState();
}

class _PiPanAppState extends State<PiPanApp>
    with AppTrayMixin, WidgetsBindingObserver {
  @override
  bool get shouldHideToTrayOnClose => widget.appState.settings.closeToTray;

  @override
  void initState() {
    super.initState();
    if (AppTray.initialized) {
      trayManager.addListener(this);
      windowManager.addListener(this);
      AppTray.enableCloseInterception();
    }
  }

  @override
  void dispose() {
    if (AppTray.initialized) {
      trayManager.removeListener(this);
      windowManager.removeListener(this);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.appState,
      builder: (context, _) {
        return MaterialApp(
          title: AppStrings.appName,
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(Brightness.light),
          darkTheme: AppTheme.build(Brightness.dark),
          themeMode: widget.appState.themeMode,
          home: _buildRootView(context),
        );
      },
    );
  }

  Widget _buildRootView(BuildContext context) {
    final state = widget.appState;

    if (state.isLoggedIn) {
      return WorkspaceShell(appState: state);
    }

    switch (state.bootstrapStatus) {
      case SessionBootstrapStatus.idle:
      case SessionBootstrapStatus.restoring:
        return _BootstrapRestoringScreen(appState: state);
      case SessionBootstrapStatus.restoreError:
        return _BootstrapRestoreErrorScreen(appState: state);
      case SessionBootstrapStatus.needsLogin:
      case SessionBootstrapStatus.ready:
        return LoginPage(appState: state);
    }
  }
}

/// 冷启动自动恢复过渡页（简洁安静，不闪烁回登录页）。
class _BootstrapRestoringScreen extends StatelessWidget {
  final AppState appState;

  const _BootstrapRestoringScreen({required this.appState});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final pendingId = appState.pendingRestoreProviderId;
    final pendingName = appState.providers
        .where((e) => e.id == pendingId)
        .map((e) => e.displayName)
        .firstOrNull;

    return Scaffold(
      backgroundColor: p.paper,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const PiLogo(size: 52),
            const SizedBox(height: 16),
            Text(
              pendingName != null ? '正在恢复 $pendingName 会话…' : '正在检查本地登录状态…',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: p.ink,
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: 140,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  minHeight: 3,
                  backgroundColor: p.edge,
                  color: p.accent,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 冷启动遇网络/超时故障时的恢复提示页（保留加密凭据，不清除会话）。
class _BootstrapRestoreErrorScreen extends StatelessWidget {
  final AppState appState;

  const _BootstrapRestoreErrorScreen({required this.appState});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final pendingId = appState.pendingRestoreProviderId;
    final pendingName = appState.providers
            .where((e) => e.id == pendingId)
            .map((e) => e.displayName)
            .firstOrNull ??
        '网盘';
    final err = appState.lastAuthError;

    return Scaffold(
      backgroundColor: p.paper,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SectionCard(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const PiLogo(size: 38),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$pendingName 暂时无法连接',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: p.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '已保留本地加密登录凭证，联网后可直接重试',
                            style: TextStyle(fontSize: 12.5, color: p.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: p.warnBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.wifi_off_rounded, size: 18, color: p.warn),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          err?.userMessage ?? '网络连接异常，请检查网络或代理设置后重试。',
                          style: TextStyle(
                            fontSize: 13,
                            color: p.ink,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      onPressed: appState.enterManualLogin,
                      child: const Text('切换网盘 / 登录'),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      onPressed: appState.retryBootstrapRestore,
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: const Text('重试连接'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
