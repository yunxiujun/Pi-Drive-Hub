/// MCP 服务设置与审批控制台：
/// 严格遵循《新项目的 MCP 接入规范（2026-12-17）》：
/// - 独立服务开关、端口配置（固定回环 127.0.0.1）、服务地址显示；
/// - 允许 AI 读写的本地目录白名单管理；
/// - 待确认写入申请队列（预览操作详情、剩余有效期、确认执行 / 拒绝、刷新）；
/// - 独立客户端 Key 管理：默认只读、按模块区分未授权/需确认/直接执行；
///   签发时仅显示一次明文并提供「一键复制给 AI」完整接入说明，关闭后永不再显示明文；
///   支持随时撤销并立即失效。
library;

import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/mcp/mcp_auth_service.dart';
import '../../core/mcp/mcp_models.dart';
import '../../core/mcp/mcp_server.dart';
import '../../core/state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/refined_widgets.dart';

class McpSettingsView extends StatefulWidget {
  final AppState appState;

  const McpSettingsView({super.key, required this.appState});

  @override
  State<McpSettingsView> createState() => _McpSettingsViewState();
}

class _McpSettingsViewState extends State<McpSettingsView> {
  late final TextEditingController _portCtrl;
  bool _toggling = false;

  @override
  void initState() {
    super.initState();
    _portCtrl = TextEditingController(
      text: widget.appState.settings.mcpPort.toString(),
    );
  }

  @override
  void dispose() {
    _portCtrl.dispose();
    super.dispose();
  }

  Future<void> _toggleServer(bool enable) async {
    if (_toggling) return;
    final parsed = int.tryParse(_portCtrl.text.trim());
    if (enable && (parsed == null || parsed < 1024 || parsed > 65535)) {
      _toast('端口号需在 1024–65535 之间');
      return;
    }
    setState(() => _toggling = true);
    final ok = await widget.appState.setMcpEnabled(
      enable,
      port: parsed ?? widget.appState.settings.mcpPort,
    );
    if (!mounted) return;
    setState(() => _toggling = false);
    if (!ok) {
      _toast('启动失败：${widget.appState.mcpServer.lastError ?? '端口可能已被占用'}');
    } else {
      _toast(enable ? 'MCP 服务已启动（仅监听本机 127.0.0.1）' : 'MCP 服务已停止');
    }
  }

  Future<void> _applyPort() async {
    final parsed = int.tryParse(_portCtrl.text.trim());
    if (parsed == null || parsed < 1024 || parsed > 65535) {
      _toast('请输入 1024–65535 之间的有效端口');
      return;
    }
    final ok = await widget.appState.restartMcpOnPort(parsed);
    if (!mounted) return;
    _toast(ok ? 'MCP 端口已更新为 $parsed' : '端口切换失败，可能已被占用');
  }

  Future<void> _addAllowedDir() async {
    final picked = await FilePicker.platform.getDirectoryPath();
    if (picked == null || picked.trim().isEmpty) return;
    final next = List<String>.from(widget.appState.allowedLocalDirs);
    if (!next.contains(picked)) {
      next.add(picked);
      await widget.appState.setMcpAllowedLocalDirs(next);
      _toast('已添加到本机白名单目录');
    }
  }

  Future<void> _removeAllowedDir(String dir) async {
    final next = List<String>.from(widget.appState.allowedLocalDirs)
      ..remove(dir);
    await widget.appState.setMcpAllowedLocalDirs(next);
  }

  Future<void> _openCreateKeyDialog() async {
    final issued = await showDialog<IssuedMcpToken>(
      context: context,
      builder: (ctx) => _CreateMcpKeyDialog(appState: widget.appState),
    );
    if (issued == null || !mounted) return;

    // 签发后立即展示一次性明文与「一键复制给 AI」完整接入说明
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _RevealMcpKeyDialog(
        issued: issued,
        endpointUrl: widget.appState.mcpServer.endpointUrl,
        allowedLocalDirs: widget.appState.allowedLocalDirs,
      ),
    );
  }

  Future<void> _confirmRevoke(McpClientToken token) async {
    final p = AppPalette.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('撤销 MCP 令牌'),
        content: Text(
          '确定撤销客户端「${token.clientName}」（${token.keyPrefix}）的访问权限吗？撤销将立即生效，关联的待确认申请也会同步作废。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: p.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('立即撤销'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.appState.mcpAuthService.revokeToken(token.id);
    _toast('已撤销「${token.clientName}」的令牌');
  }

  void _copy(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    _toast('已复制$label');
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
      );
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final server = widget.appState.mcpServer;
    final auth = widget.appState.mcpAuthService;

    return ListenableBuilder(
      listenable: Listenable.merge([widget.appState, server, auth]),
      builder: (context, _) {
        final running = server.isRunning;
        final pending = server.pendingApprovals;
        final allApprovals = server.approvals;
        final tokens = auth.tokens;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 顶部状态栏
            Container(
              color: p.surface,
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'MCP 服务',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                                color: p.ink,
                              ),
                            ),
                            const SizedBox(width: 10),
                            StatusPill(
                              label: running ? '运行中 · 仅本机回环' : '未启动',
                              foreground: running ? p.success : p.muted,
                              background:
                                  running ? p.successBg : p.surfaceSubtle,
                              showDot: true,
                            ),
                            if (pending.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              StatusPill(
                                label: '${pending.length} 项待确认',
                                foreground: p.warn,
                                background: p.warnBg,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '标准 Streamable HTTP（protocolVersion 2025-11-25），让本机 AI 安全浏览网盘、下载文件到白名单目录或上传本地文件。',
                          style: TextStyle(fontSize: 12.5, color: p.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Switch(
                    value: running,
                    onChanged: _toggling ? null : _toggleServer,
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: p.edge),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(22),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 920),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildEndpointCard(p, server, running),
                      const SizedBox(height: 16),
                      _buildApprovalsCard(p, server, pending, allApprovals),
                      const SizedBox(height: 16),
                      _buildTokensCard(p, tokens),
                      const SizedBox(height: 16),
                      _buildAllowedDirsCard(p),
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

  Widget _buildEndpointCard(AppPalette p, McpServer server, bool running) {
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '服务地址与端口',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: p.ink,
                ),
              ),
              const Spacer(),
              Text(
                '绑定 127.0.0.1（不对外网暴露）',
                style: TextStyle(fontSize: 12, color: p.muted),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: p.surfaceSubtle,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: p.edge),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SelectableText(
                      server.endpointUrl,
                      style: TextStyle(
                        fontFamily: AppFonts.monoFamily,
                        fontFamilyFallback: AppFonts.monoFallback,
                        fontSize: 13,
                        color: p.ink,
                        fontFeatures: AppFonts.tabular,
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () => _copy(server.endpointUrl, 'MCP 服务地址'),
                      borderRadius: BorderRadius.circular(5),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(Icons.copy_rounded,
                            size: 15, color: p.accent),
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('端口', style: TextStyle(fontSize: 13, color: p.sub)),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 88,
                    child: TextField(
                      controller: _portCtrl,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(
                        fontSize: 13,
                        fontFeatures: AppFonts.tabular,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _applyPort,
                    child: const Text('应用端口'),
                  ),
                ],
              ),
            ],
          ),
          if (server.lastError != null) ...[
            const SizedBox(height: 10),
            Text(
              '最近状态异常：${server.lastError}',
              style: TextStyle(fontSize: 12.5, color: p.danger),
            ),
          ],
          if (!running) ...[
            const SizedBox(height: 10),
            Text(
              '打开右上角开关即可启动本机 MCP 服务。无需配置任何大模型 API Key。',
              style: TextStyle(fontSize: 12.5, color: p.muted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildApprovalsCard(
    AppPalette p,
    McpServer server,
    List<McpApprovalRequest> pending,
    List<McpApprovalRequest> all,
  ) {
    final visible = all.take(10).toList();
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '待确认写操作申请',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: p.ink,
                ),
              ),
              const SizedBox(width: 8),
              if (pending.isNotEmpty)
                StatusPill(
                  label: '${pending.length} 待处理',
                  foreground: p.warn,
                  background: p.warnBg,
                ),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: server.refreshApprovals,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('刷新'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '采用「写入需确认」权限的客户端发起下载、上传、建目录、重命名或移动时，先生成预览，经你在此确认后才真正执行。每条申请有效期 15 分钟，重启服务后自动失效。',
            style: TextStyle(fontSize: 12.5, color: p.muted, height: 1.5),
          ),
          const SizedBox(height: 12),
          if (visible.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 14),
              decoration: BoxDecoration(
                color: p.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.edge),
              ),
              child: Text(
                '当前没有待确认或近期的写入申请。',
                style: TextStyle(fontSize: 13, color: p.muted),
              ),
            )
          else
            Column(
              children: [
                for (var i = 0; i < visible.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  _ApprovalRow(
                    req: visible[i],
                    onApprove: () => server.approveRequest(visible[i].id),
                    onReject: () => server.rejectRequest(visible[i].id),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildTokensCard(AppPalette p, List<McpClientToken> tokens) {
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '客户端令牌（Key）',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '不同 AI 客户端请分别生成独立 Key；服务端仅保存 SHA-256 摘要，遗失请撤销后重新签发。',
                    style: TextStyle(fontSize: 12.5, color: p.muted),
                  ),
                ],
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: _openCreateKeyDialog,
                icon: const Icon(Icons.key_rounded, size: 17),
                label: const Text('生成新 Key'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (tokens.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 14),
              decoration: BoxDecoration(
                color: p.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.edge),
              ),
              child: Text(
                '尚未签发任何 MCP 令牌。点击右上角「生成新 Key」，生成后可直接一键复制完整接入说明给 AI。',
                style: TextStyle(fontSize: 13, color: p.muted),
              ),
            )
          else
            Column(
              children: [
                for (var i = 0; i < tokens.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: p.edge),
                  _TokenListRow(
                    token: tokens[i],
                    onRevoke: tokens[i].isActive
                        ? () => _confirmRevoke(tokens[i])
                        : null,
                  ),
                ],
              ],
            ),
          if (tokens.any((t) => t.isRevoked)) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: widget.appState.mcpAuthService.purgeRevoked,
                child: const Text('清理已撤销的历史记录'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAllowedDirsCard(AppPalette p) {
    final dirs = widget.appState.allowedLocalDirs;
    return SectionCard(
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
                      '允许 AI 读写的本机目录白名单',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'MCP 下载落地与上传源文件均限制在以下目录范围内，防止越权读写系统敏感路径。',
                      style: TextStyle(fontSize: 12.5, color: p.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: _addAllowedDir,
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('添加目录'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (dirs.isEmpty)
            Text(
              '尚未配置目录，请在「设置」中选择默认下载目录。',
              style: TextStyle(fontSize: 13, color: p.warn),
            )
          else
            Column(
              children: [
                for (final dir in dirs)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: p.surfaceSubtle,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: p.edge),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.folder_outlined, size: 17, color: p.accent),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SelectableText(
                            dir,
                            style: TextStyle(
                              fontFamily: AppFonts.monoFamily,
                              fontFamilyFallback: AppFonts.monoFallback,
                              fontSize: 12.5,
                              color: p.ink,
                            ),
                          ),
                        ),
                        if (dirs.length > 1)
                          IconButton(
                            tooltip: '移除目录',
                            visualDensity: VisualDensity.compact,
                            icon: Icon(Icons.close_rounded,
                                size: 16, color: p.muted),
                            onPressed: () => _removeAllowedDir(dir),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _ApprovalRow extends StatelessWidget {
  final McpApprovalRequest req;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  const _ApprovalRow({
    required this.req,
    required this.onApprove,
    required this.onReject,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final isPending = req.status == McpApprovalStatus.pending && !req.isExpiredNow;
    final remMin = req.remainingTime.inMinutes;
    final remSec = req.remainingTime.inSeconds % 60;

    final (String label, Color fg, Color bg) = switch (req.status) {
      McpApprovalStatus.pending when !req.isExpiredNow => (
          '待确认 · 剩 $remMin:${remSec.toString().padLeft(2, '0')}',
          p.warn,
          p.warnBg
        ),
      McpApprovalStatus.executed => ('已确认执行', p.success, p.successBg),
      McpApprovalStatus.rejected => ('已拒绝', p.muted, p.surfaceSubtle),
      McpApprovalStatus.revoked => ('令牌已撤销', p.danger, p.dangerBg),
      McpApprovalStatus.failed => ('执行失败', p.danger, p.dangerBg),
      _ => ('已过期', p.muted, p.surfaceSubtle),
    };

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isPending ? p.warnBg.withValues(alpha: 0.45) : p.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isPending ? p.warn.withValues(alpha: 0.45) : p.edge,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StatusPill(label: label, foreground: fg, background: bg),
              const SizedBox(width: 8),
              Text(
                '${req.clientName} · ${req.toolName}',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: p.sub,
                ),
              ),
              const Spacer(),
              Text(
                req.id,
                style: TextStyle(
                  fontFamily: AppFonts.monoFamily,
                  fontSize: 11.5,
                  color: p.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            req.summary,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: p.ink,
            ),
          ),
          const SizedBox(height: 6),
          SelectableText(
            const JsonEncoder.withIndent('  ').convert(req.preview),
            style: TextStyle(
              fontFamily: AppFonts.monoFamily,
              fontFamilyFallback: AppFonts.monoFallback,
              fontSize: 11.5,
              color: p.muted,
              height: 1.45,
            ),
          ),
          if (req.resultMessage != null) ...[
            const SizedBox(height: 6),
            Text(
              req.resultMessage!,
              style: TextStyle(fontSize: 12, color: p.sub),
            ),
          ],
          if (isPending) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(
                  onPressed: onReject,
                  child: const Text('拒绝'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: onApprove,
                  icon: const Icon(Icons.check_rounded, size: 16),
                  label: const Text('确认并执行'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _TokenListRow extends StatelessWidget {
  final McpClientToken token;
  final VoidCallback? onRevoke;

  const _TokenListRow({required this.token, this.onRevoke});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      token.clientName,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: token.isRevoked ? p.muted : p.ink,
                        decoration: token.isRevoked
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusPill(
                      label: token.isRevoked ? '已撤销' : '有效',
                      foreground: token.isRevoked ? p.muted : p.success,
                      background:
                          token.isRevoked ? p.surfaceSubtle : p.successBg,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      token.keyPrefix,
                      style: TextStyle(
                        fontFamily: AppFonts.monoFamily,
                        fontSize: 12,
                        color: p.muted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '权限：${token.scopes.summaryTag()}  ·  创建：${_fmtTime(token.createdAt)}${token.lastUsedAt != null ? '  ·  最近使用：${_fmtTime(token.lastUsedAt!)}' : ''}',
                  style: TextStyle(
                    fontSize: 12,
                    color: p.muted,
                    fontFeatures: AppFonts.tabular,
                  ),
                ),
              ],
            ),
          ),
          if (onRevoke != null)
            TextButton.icon(
              onPressed: onRevoke,
              style: TextButton.styleFrom(foregroundColor: p.danger),
              icon: const Icon(Icons.block_rounded, size: 16),
              label: const Text('撤销'),
            ),
        ],
      ),
    );
  }

  static String _fmtTime(DateTime dt) {
    final l = dt.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
  }
}

/// 签发新 MCP 令牌对话框（默认只读，按模块细粒度选择权限）。
class _CreateMcpKeyDialog extends StatefulWidget {
  final AppState appState;

  const _CreateMcpKeyDialog({required this.appState});

  @override
  State<_CreateMcpKeyDialog> createState() => _CreateMcpKeyDialogState();
}

class _CreateMcpKeyDialogState extends State<_CreateMcpKeyDialog> {
  final _nameCtrl = TextEditingController(text: 'T3 Code 本机助手');
  bool _browse = true;
  McpWriteAccess _download = McpWriteAccess.none;
  McpWriteAccess _upload = McpWriteAccess.none;
  McpWriteAccess _manage = McpWriteAccess.none;
  bool _creating = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _creating = true);
    final issued = await widget.appState.mcpAuthService.issueToken(
      clientName: _nameCtrl.text,
      scopes: McpTokenScopes(
        browseReadOnly: _browse,
        download: _download,
        upload: _upload,
        manage: _manage,
      ),
    );
    if (mounted) {
      Navigator.of(context).pop(issued);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return AlertDialog(
      title: const Text('生成新的 MCP 令牌'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('客户端名称', style: TextStyle(fontSize: 12.5, color: p.sub)),
              const SizedBox(height: 6),
              TextField(
                controller: _nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: '例如：T3 Code / Claude Desktop / 自动化脚本',
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '模块权限（默认仅只读；不开放删除或任意命令）',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: p.sub,
                ),
              ),
              const SizedBox(height: 10),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('浏览、搜索与传输状态查询',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                subtitle: Text('列出网盘目录、搜索文件、查询下载进度与已完成本地路径',
                    style: TextStyle(fontSize: 12, color: p.muted)),
                value: _browse,
                onChanged: (v) => setState(() => _browse = v),
              ),
              Divider(height: 1, color: p.edge),
              _writeAccessRow(
                title: '下载文件到本机目录',
                subtitle: '仅允许落盘到白名单目录，不覆盖已有文件',
                value: _download,
                onChanged: (v) => setState(() => _download = v),
                p: p,
              ),
              Divider(height: 1, color: p.edge),
              _writeAccessRow(
                title: '上传本地文件与新建文件夹',
                subtitle: '仅允许读取白名单目录中的本地文件上传',
                value: _upload,
                onChanged: (v) => setState(() => _upload = v),
                p: p,
              ),
              Divider(height: 1, color: p.edge),
              _writeAccessRow(
                title: '网盘整理（重命名与移动）',
                subtitle: '永不提供云端删除工具',
                value: _manage,
                onChanged: (v) => setState(() => _manage = v),
                p: p,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _creating ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _creating ? null : _submit,
          child: const Text('生成 Key'),
        ),
      ],
    );
  }

  Widget _writeAccessRow({
    required String title,
    required String subtitle,
    required McpWriteAccess value,
    required ValueChanged<McpWriteAccess> onChanged,
    required AppPalette p,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: p.ink)),
                const SizedBox(height: 2),
                Text(subtitle, style: TextStyle(fontSize: 12, color: p.muted)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          DropdownButton<McpWriteAccess>(
            value: value,
            underline: const SizedBox.shrink(),
            borderRadius: BorderRadius.circular(9),
            items: const [
              DropdownMenuItem(
                value: McpWriteAccess.none,
                child: Text('未授权', style: TextStyle(fontSize: 13)),
              ),
              DropdownMenuItem(
                value: McpWriteAccess.confirmRequired,
                child: Text('写入需确认', style: TextStyle(fontSize: 13)),
              ),
              DropdownMenuItem(
                value: McpWriteAccess.allowDirect,
                child: Text('允许直接执行', style: TextStyle(fontSize: 13)),
              ),
            ],
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        ],
      ),
    );
  }
}

/// 一次性明文展示与「一键复制给 AI」对话框（关闭后不再保留明文）。
class _RevealMcpKeyDialog extends StatefulWidget {
  final IssuedMcpToken issued;
  final String endpointUrl;
  final List<String> allowedLocalDirs;

  const _RevealMcpKeyDialog({
    required this.issued,
    required this.endpointUrl,
    required this.allowedLocalDirs,
  });

  @override
  State<_RevealMcpKeyDialog> createState() => _RevealMcpKeyDialogState();
}

class _RevealMcpKeyDialogState extends State<_RevealMcpKeyDialog> {
  bool _copiedFull = false;
  bool _copiedKey = false;

  String get _fullPrompt => McpAuthService.buildAiConnectionPrompt(
        endpointUrl: widget.endpointUrl,
        plaintextKey: widget.issued.plaintextKey,
        scopes: widget.issued.record.scopes,
        allowedLocalDirs: widget.allowedLocalDirs,
      );

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return AlertDialog(
      title: const Text('MCP 令牌已生成（仅显示一次）'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: p.warnBg,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Row(
                  children: [
                    Icon(Icons.shield_outlined, size: 18, color: p.warn),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '服务端仅保留哈希摘要，关闭本窗口后将无法再次查看明文。请直接点击「一键复制给 AI」发给你信任的本机客户端。',
                        style: TextStyle(fontSize: 12.5, color: p.ink, height: 1.45),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text('本次生成的独立 Key',
                  style: TextStyle(fontSize: 12, color: p.muted)),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: p.surfaceSubtle,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: p.edge),
                ),
                child: SelectableText(
                  widget.issued.plaintextKey,
                  style: TextStyle(
                    fontFamily: AppFonts.monoFamily,
                    fontSize: 12.5,
                    color: p.ink,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text('完整 AI 接入说明预览',
                  style: TextStyle(fontSize: 12, color: p.muted)),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 220),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: p.surfaceSubtle,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: p.edge),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    _fullPrompt,
                    style: TextStyle(
                      fontFamily: AppFonts.monoFamily,
                      fontFamilyFallback: AppFonts.monoFallback,
                      fontSize: 11.5,
                      color: p.sub,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: widget.issued.plaintextKey));
            setState(() => _copiedKey = true);
          },
          icon: Icon(_copiedKey ? Icons.check_rounded : Icons.key_rounded,
              size: 16),
          label: Text(_copiedKey ? '已复制 Key' : '仅复制 Key'),
        ),
        FilledButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: _fullPrompt));
            setState(() => _copiedFull = true);
          },
          icon: Icon(_copiedFull ? Icons.check_rounded : Icons.copy_all_rounded,
              size: 17),
          label: Text(_copiedFull ? '已复制完整接入说明' : '一键复制给 AI'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭并隐藏明文'),
        ),
      ],
    );
  }
}
