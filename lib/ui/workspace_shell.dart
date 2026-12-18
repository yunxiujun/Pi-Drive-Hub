/// 响应式桌面主工作台壳层：
/// - 左侧稳定导航栏（224px，窄窗自动收成 68px 紧凑轨）：
///   品牌头 + 多网盘通道切换（夸克/百度/123，点击不串号、不清空旧网盘凭据）
///   + 工作区入口（文件浏览 / 传输队列 / MCP 服务 / 设置）
///   + 底部当前账号容量进度卡与注销按钮；
/// - 右侧主工作区平滑切换当前视图。
library;

import 'package:flutter/material.dart';

import '../core/i18n/strings.dart';
import '../core/providers/cloud_provider.dart';
import '../core/state/app_state.dart';
import 'login_page.dart';
import 'pi_logo.dart';
import 'theme/app_theme.dart';
import 'views/file_browser_view.dart';
import 'views/mcp_settings_view.dart';
import 'views/settings_view.dart';
import 'views/transfer_queue_view.dart';
import 'widgets/refined_widgets.dart';

enum _WorkspaceSection { files, transfers, mcp, settings }

class WorkspaceShell extends StatefulWidget {
  final AppState appState;

  const WorkspaceShell({super.key, required this.appState});

  @override
  State<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends State<WorkspaceShell> {
  _WorkspaceSection _section = _WorkspaceSection.files;

  /// 当用户在左侧点击某个尚未登录的网盘时，在主区展示该网盘的嵌入式登录卡（不丢失其他已登录网盘）。
  String? _loginTargetProviderId;
  bool _switchingProvider = false;

  Future<void> _selectDrive(CloudProvider target) async {
    if (_switchingProvider) return;

    // 已是当前激活网盘：直接切回文件浏览，不取消任何传输任务
    if (widget.appState.currentProvider?.id == target.id &&
        widget.appState.account != null) {
      setState(() {
        _section = _WorkspaceSection.files;
        _loginTargetProviderId = null;
      });
      return;
    }

    setState(() {
      _switchingProvider = true;
      _section = _WorkspaceSection.files;
    });

    final res = await widget.appState.connectProvider(target.id);
    if (!mounted) return;
    setState(() {
      _switchingProvider = false;
      if (res.ok) {
        _loginTargetProviderId = null;
      } else {
        _loginTargetProviderId = target.id;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final dl = widget.appState.downloadManager;
    final ul = widget.appState.uploadManager;
    final mcp = widget.appState.mcpServer;

    return ListenableBuilder(
      listenable: Listenable.merge([widget.appState, dl, ul, mcp]),
      builder: (context, _) {
        // 如果刚才正在嵌入式登录目标网盘且现已登录成功，自动切回文件浏览
        if (_loginTargetProviderId != null &&
            widget.appState.currentProvider?.id == _loginTargetProviderId &&
            widget.appState.account != null) {
          _loginTargetProviderId = null;
        }

        return Scaffold(
          backgroundColor: p.paper,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final railMode = constraints.maxWidth < 860;
              final activeTransfers =
                  dl.runningOrQueuedCount + ul.runningOrQueuedCount;
              final pendingApprovals = mcp.pendingApprovals.length;

              return Row(
                children: [
                  _buildSidebar(
                    p: p,
                    compact: railMode,
                    activeTransfers: activeTransfers,
                    pendingApprovals: pendingApprovals,
                    mcpRunning: mcp.isRunning,
                  ),
                  Expanded(
                    child: _buildMainWorkspace(p),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildSidebar({
    required AppPalette p,
    required bool compact,
    required int activeTransfers,
    required int pendingApprovals,
    required bool mcpRunning,
  }) {
    final account = widget.appState.account;
    final currentId = _loginTargetProviderId ?? widget.appState.currentProvider?.id;

    return AnimatedContainer(
      duration: AppMotion.duration(
        context,
        AppMotion.panel,
        appReduceMotion: widget.appState.reduceMotion,
      ),
      curve: AppMotion.easeOut,
      width: compact ? 68 : 226,
      decoration: BoxDecoration(
        color: p.sidebarBg,
        border: Border(right: BorderSide(color: p.sidebarBorder)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 品牌头部
          Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? 14 : 16,
              16,
              compact ? 14 : 16,
              14,
            ),
            child: Row(
              children: [
                const PiLogo(size: 32),
                if (!compact) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      AppStrings.appName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: p.ink,
                        letterSpacing: 0.1,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!compact) _groupTitle('网盘通道', p),
                  for (final drive in widget.appState.providers)
                    _SidebarNavItem(
                      compact: compact,
                      icon: _driveIcon(drive.id),
                      label: drive.displayName,
                      selected: _section == _WorkspaceSection.files &&
                          currentId == drive.id,
                      statusDotColor: widget.appState.accountFor(drive.id) != null
                          ? p.success
                          : (widget.appState.savedProviderIds.contains(drive.id)
                              ? p.accent.withValues(alpha: 0.55)
                              : null),
                      reduceMotion: widget.appState.reduceMotion,
                      onTap: () => _selectDrive(drive),
                    ),
                  const SizedBox(height: 14),
                  if (!compact) _groupTitle('工作区', p),
                  _SidebarNavItem(
                    compact: compact,
                    icon: Icons.swap_vert_circle_outlined,
                    label: '传输队列',
                    selected: _section == _WorkspaceSection.transfers,
                    badge: activeTransfers > 0 ? '$activeTransfers' : null,
                    reduceMotion: widget.appState.reduceMotion,
                    onTap: () => setState(() {
                      _section = _WorkspaceSection.transfers;
                    }),
                  ),
                  _SidebarNavItem(
                    compact: compact,
                    icon: Icons.hub_outlined,
                    label: 'MCP 服务',
                    selected: _section == _WorkspaceSection.mcp,
                    badge: pendingApprovals > 0 ? '$pendingApprovals' : null,
                    badgeWarn: pendingApprovals > 0,
                    statusDotColor: mcpRunning ? p.success : null,
                    reduceMotion: widget.appState.reduceMotion,
                    onTap: () => setState(() {
                      _section = _WorkspaceSection.mcp;
                    }),
                  ),
                  _SidebarNavItem(
                    compact: compact,
                    icon: Icons.tune_rounded,
                    label: '设置',
                    selected: _section == _WorkspaceSection.settings,
                    reduceMotion: widget.appState.reduceMotion,
                    onTap: () => setState(() {
                      _section = _WorkspaceSection.settings;
                    }),
                  ),
                ],
              ),
            ),
          ),

          // 底部当前账号与空间用量卡
          if (account != null) ...[
            Divider(height: 1, color: p.sidebarBorder),
            _buildAccountFooter(account, compact, p),
          ],
        ],
      ),
    );
  }

  Widget _groupTitle(String title, AppPalette p) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: p.sidebarMuted,
          letterSpacing: 0.2,
        ),
      ),
    );
  }

  Widget _buildAccountFooter(dynamic account, bool compact, AppPalette p) {
    final total = account.totalQuota as int?;
    final used = account.usedQuota as int?;
    final ratio = (total != null && total > 0 && used != null)
        ? (used / total).clamp(0.0, 1.0)
        : null;

    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: IconButton(
            tooltip: '退出当前账号',
            icon: Icon(Icons.logout_rounded, size: 19, color: p.sidebarMuted),
            onPressed: () => widget.appState.logout(),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  account.displayName as String,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
              ),
              if (account.vipType != null && (account.vipType as int) > 0)
                StatusPill(
                  label: account.vipText as String,
                  foreground: p.warn,
                  background: p.warnBg,
                ),
            ],
          ),
          if (ratio != null) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 4,
                backgroundColor: p.edge,
                color: p.accent,
              ),
            ),
          ],
          if ((account.quotaText as String).isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              account.quotaText as String,
              style: TextStyle(
                fontSize: 11.5,
                color: p.sidebarMuted,
                fontFeatures: AppFonts.tabular,
              ),
            ),
          ],
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: PressScaleButton(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              borderRadius: 7,
              reduceMotion: widget.appState.reduceMotion,
              onTap: () => widget.appState.logout(),
              child: Row(
                children: [
                  Icon(Icons.logout_rounded, size: 15, color: p.sidebarMuted),
                  const SizedBox(width: 7),
                  Text(
                    AppStrings.logout,
                    style: TextStyle(fontSize: 12.5, color: p.sidebarMuted),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMainWorkspace(AppPalette p) {
    if (_switchingProvider) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.2, color: p.accent),
            ),
            const SizedBox(height: 12),
            Text('正在切换并验证网盘会话…', style: TextStyle(color: p.muted)),
          ],
        ),
      );
    }

    switch (_section) {
      case _WorkspaceSection.files:
        if (_loginTargetProviderId != null) {
          return LoginPage(
            appState: widget.appState,
            initialProviderId: _loginTargetProviderId,
            embedded: true,
          );
        }
        final provider = widget.appState.currentProvider;
        if (provider == null) {
          return LoginPage(appState: widget.appState, embedded: true);
        }
        return FileBrowserView(
          appState: widget.appState,
          provider: provider,
          onOpenTransfers: () => setState(() {
            _section = _WorkspaceSection.transfers;
          }),
        );
      case _WorkspaceSection.transfers:
        return TransferQueueView(appState: widget.appState);
      case _WorkspaceSection.mcp:
        return McpSettingsView(appState: widget.appState);
      case _WorkspaceSection.settings:
        return SettingsView(
          appState: widget.appState,
          onOpenMcp: () => setState(() {
            _section = _WorkspaceSection.mcp;
          }),
        );
    }
  }

  static IconData _driveIcon(String providerId) {
    switch (providerId) {
      case 'quark':
        return Icons.blur_circular_rounded;
      case 'baidu_client':
        return Icons.cloud_queue_rounded;
      case 'pan123':
        return Icons.dns_outlined;
      default:
        return Icons.storage_rounded;
    }
  }
}

class _SidebarNavItem extends StatefulWidget {
  final bool compact;
  final IconData icon;
  final String label;
  final bool selected;
  final String? badge;
  final bool badgeWarn;
  final Color? statusDotColor;
  final bool reduceMotion;
  final VoidCallback onTap;

  const _SidebarNavItem({
    required this.compact,
    required this.icon,
    required this.label,
    required this.selected,
    this.badge,
    this.badgeWarn = false,
    this.statusDotColor,
    required this.reduceMotion,
    required this.onTap,
  });

  @override
  State<_SidebarNavItem> createState() => _SidebarNavItemState();
}

class _SidebarNavItemState extends State<_SidebarNavItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final bg = widget.selected
        ? p.sidebarSelectedBg
        : (_hovered ? p.sidebarHover : Colors.transparent);
    final fg = widget.selected ? p.sidebarSelectedText : p.sidebarText;

    final item = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppMotion.duration(
            context,
            AppMotion.tabSwitch,
            appReduceMotion: widget.reduceMotion,
          ),
          curve: AppMotion.easeOut,
          height: 36,
          margin: const EdgeInsets.only(bottom: 2),
          padding: EdgeInsets.symmetric(horizontal: widget.compact ? 0 : 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: widget.compact
              ? Center(
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(widget.icon, size: 19, color: fg),
                      if (widget.badge != null)
                        Positioned(
                          right: -6,
                          top: -4,
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: widget.badgeWarn ? p.warn : p.accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                    ],
                  ),
                )
              : Row(
                  children: [
                    Icon(widget.icon, size: 18, color: fg),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: widget.selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: fg,
                        ),
                      ),
                    ),
                    if (widget.statusDotColor != null) ...[
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: widget.statusDotColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    if (widget.badge != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: widget.badgeWarn
                              ? p.warnBg
                              : (widget.selected
                                  ? p.surface.withValues(alpha: 0.75)
                                  : p.surfaceSubtle),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          widget.badge!,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: widget.badgeWarn
                                ? p.warn
                                : (widget.selected
                                    ? p.sidebarSelectedText
                                    : p.sidebarMuted),
                            fontFeatures: AppFonts.tabular,
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );

    if (widget.compact) {
      return Tooltip(message: widget.label, child: item);
    }
    return item;
  }
}
