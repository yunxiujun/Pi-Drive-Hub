/// 通用设置页：安静有序的分组行，覆盖下载目录、外观与动效、窗口关闭行为、
/// 多网盘已保存账号管理与字体许可说明。
library;

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/state/app_state.dart';
import '../../core/storage/app_settings_store.dart';
import '../theme/app_theme.dart';
import '../widgets/refined_widgets.dart';

class SettingsView extends StatelessWidget {
  final AppState appState;
  final VoidCallback onOpenMcp;

  const SettingsView({
    super.key,
    required this.appState,
    required this.onOpenMcp,
  });

  Future<void> _pickDownloadDir(BuildContext context) async {
    final picked = await FilePicker.platform.getDirectoryPath();
    if (picked == null || picked.trim().isEmpty) return;
    await appState.setDefaultDownloadDir(picked);
  }

  Future<void> _openDir(String path) async {
    if (!Platform.isWindows || path.isEmpty) return;
    try {
      await Directory(path).create(recursive: true);
      await Process.start('explorer.exe', [path]);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final s = appState.settings;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: p.surface,
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '设置',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '本地偏好与会话设置${AppRuntimeContext.isIsolated ? ' · 当前运行在隔离数据目录模式' : ''}',
                    style: TextStyle(fontSize: 12.5, color: p.muted),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: p.edge),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(22),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 780),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 1. 下载位置
                      SectionCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '下载与落盘',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: p.ink,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('默认下载目录',
                                          style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w500,
                                              color: p.ink)),
                                      const SizedBox(height: 3),
                                      SelectableText(
                                        s.defaultDownloadDir.isEmpty
                                            ? '尚未设置'
                                            : s.defaultDownloadDir,
                                        style: TextStyle(
                                          fontFamily: AppFonts.monoFamily,
                                          fontFamilyFallback:
                                              AppFonts.monoFallback,
                                          fontSize: 12.5,
                                          color: p.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                OutlinedButton(
                                  onPressed: () =>
                                      _openDir(s.defaultDownloadDir),
                                  child: const Text('打开目录'),
                                ),
                                const SizedBox(width: 8),
                                FilledButton.tonal(
                                  onPressed: () => _pickDownloadDir(context),
                                  child: const Text('更改…'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                              '下载期间写入 .pidrive.part 临时文件，校验完整后原子重命名为最终文件，避免半成品被外部程序或 AI 误读。',
                              style: TextStyle(fontSize: 12, color: p.muted),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // 2. 外观与动效
                      SectionCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '外观与动效',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: p.ink,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('界面主题',
                                          style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w500,
                                              color: p.ink)),
                                      const SizedBox(height: 2),
                                      Text('独立调校浅色中性灰与深色表面对比度',
                                          style: TextStyle(
                                              fontSize: 12, color: p.muted)),
                                    ],
                                  ),
                                ),
                                SegmentedButton<AppThemePreference>(
                                  showSelectedIcon: false,
                                  segments: const [
                                    ButtonSegment(
                                      value: AppThemePreference.system,
                                      label: Text('跟随系统'),
                                    ),
                                    ButtonSegment(
                                      value: AppThemePreference.light,
                                      label: Text('浅色'),
                                    ),
                                    ButtonSegment(
                                      value: AppThemePreference.dark,
                                      label: Text('深色'),
                                    ),
                                  ],
                                  selected: {s.themePreference},
                                  onSelectionChanged: (set) =>
                                      appState.setThemePreference(set.first),
                                ),
                              ],
                            ),
                            Divider(height: 24, color: p.edge),
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('减少动态效果与模糊材质',
                                  style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w500)),
                              subtitle: Text(
                                '开启后关闭过渡动画与玻璃模糊，保持即时响应与低 GPU 占用',
                                style: TextStyle(fontSize: 12, color: p.muted),
                              ),
                              value: s.reduceMotion,
                              onChanged: appState.setReduceMotion,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // 3. 窗口关闭与 MCP 快捷入口
                      SectionCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '窗口与协作',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: p.ink,
                              ),
                            ),
                            const SizedBox(height: 8),
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('点击关闭按钮时最小化到系统托盘',
                                  style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w500)),
                              subtitle: Text(
                                '关闭此选项时，点右上角 × 会优雅停止任务、释放端口并安全退出程序',
                                style: TextStyle(fontSize: 12, color: p.muted),
                              ),
                              value: s.closeToTray,
                              onChanged: appState.setCloseToTray,
                            ),
                            Divider(height: 20, color: p.edge),
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('本地 MCP 服务',
                                          style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w500,
                                              color: p.ink)),
                                      const SizedBox(height: 2),
                                      Text(
                                        appState.mcpServer.isRunning
                                            ? '运行中：${appState.mcpServer.endpointUrl}'
                                            : '未启用 · 前往管理令牌、权限与写入审批',
                                        style: TextStyle(
                                            fontSize: 12, color: p.muted),
                                      ),
                                    ],
                                  ),
                                ),
                                OutlinedButton(
                                  onPressed: onOpenMcp,
                                  child: const Text('打开 MCP 设置'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // 4. 多网盘账号会话管理
                      SectionCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '已保存的网盘会话',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: p.ink,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '各网盘凭据独立加密存储；注销单个网盘不会影响其他网盘已保存的会话。',
                              style: TextStyle(fontSize: 12, color: p.muted),
                            ),
                            const SizedBox(height: 10),
                            for (var i = 0; i < appState.providers.length; i++) ...[
                              if (i > 0) Divider(height: 1, color: p.edge),
                              _providerAccountRow(
                                context,
                                appState.providers[i].id,
                                appState.providers[i].displayName,
                                p,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // 5. 界面字体与版本信息
                      _FontLicenseCard(palette: p),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _providerAccountRow(
    BuildContext context,
    String id,
    String displayName,
    AppPalette p,
  ) {
    final saved = appState.savedProviderIds.contains(id);
    final acc = appState.accountFor(id);
    final isCurrent = appState.currentProvider?.id == id && acc != null;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      displayName,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusPill(
                      label: isCurrent
                          ? '当前使用'
                          : (saved ? '已保存会话' : '未登录'),
                      foreground: isCurrent
                          ? p.accent
                          : (saved ? p.success : p.muted),
                      background: isCurrent
                          ? p.pale
                          : (saved ? p.successBg : p.surfaceSubtle),
                    ),
                  ],
                ),
                if (acc != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    '${acc.displayName}${acc.quotaText.isNotEmpty ? ' · ${acc.quotaText}' : ''}',
                    style: TextStyle(fontSize: 12, color: p.muted),
                  ),
                ],
              ],
            ),
          ),
          if (saved || acc != null)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: p.danger),
              onPressed: () => appState.logout(providerId: id),
              child: const Text('退出此账号'),
            ),
        ],
      ),
    );
  }
}

class _FontLicenseCard extends StatefulWidget {
  final AppPalette palette;

  const _FontLicenseCard({required this.palette});

  @override
  State<_FontLicenseCard> createState() => _FontLicenseCardState();
}

class _FontLicenseCardState extends State<_FontLicenseCard> {
  bool _expanded = false;
  String? _oflText;

  Future<void> _toggle() async {
    final next = !_expanded;
    setState(() => _expanded = next);
    if (next && _oflText == null) {
      try {
        final raw = await rootBundle.loadString('assets/fonts/Inter-OFL.txt');
        if (mounted) {
          setState(() => _oflText = raw);
        }
      } catch (_) {
        if (mounted) {
          setState(() => _oflText = 'SIL Open Font License 1.1 (Inter Variable)');
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return SectionCard(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '界面字体 · MiSans 与 Inter',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'PI 网盘 v1.1.1-fork · 西文与数字使用离线内置 Inter（400–700，支持等宽数字 tabular-nums），中文使用小米 MiSans Regular 4.003。',
                      style: TextStyle(
                        fontSize: 12,
                        color: p.muted,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: _toggle,
                icon: Icon(
                  _expanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 16,
                ),
                label: Text(_expanded ? '收起许可' : '字体许可'),
              ),
            ],
          ),
          if (_expanded) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 200),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: p.surfaceSubtle,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.edge),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  _oflText ?? '正在加载许可文本…',
                  style: TextStyle(
                    fontFamily: AppFonts.monoFamily,
                    fontFamilyFallback: AppFonts.monoFallback,
                    fontSize: 11.5,
                    color: p.muted,
                    height: 1.5,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
