/// MCP 服务设置与审批控制台：
/// - 独立服务开关、端口配置（固定本机回环 127.0.0.1）、服务地址复制；
/// - 待确认写入申请队列（预览操作详情、剩余有效期、确认执行 / 拒绝）；
/// - 客户端令牌卡片：支持随时「改权限 / 查看 / 复制令牌 / 复制对话（一键发给 AI）/ 撤销」
///   以及可折叠的「连接说明」；令牌密文使用 Windows DPAPI 加密保存在本机。
library;

import 'dart:convert';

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
  bool _showRevoked = false;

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

  Future<void> _openCreateTokenDialog() async {
    final issued = await showDialog<IssuedMcpToken>(
      context: context,
      builder: (ctx) => _McpTokenEditorDialog(appState: widget.appState),
    );
    if (issued == null || !mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => _IssuedMcpTokenDialog(
        issued: issued,
        endpointUrl: widget.appState.mcpServer.endpointUrl,
        defaultDownloadDir: widget.appState.defaultDownloadDir,
      ),
    );
  }

  Future<void> _openEditTokenDialog(McpClientToken token) async {
    final updated = await showDialog<bool>(
      context: context,
      builder: (ctx) => _McpTokenEditorDialog(
        appState: widget.appState,
        editingToken: token,
      ),
    );
    if (updated == true && mounted) {
      _toast('已更新「${token.clientName}」的权限');
    }
  }

  Future<void> _confirmRotateSecret(McpClientToken token) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重置令牌密钥'),
        content: Text(
          '将为「${token.clientName}」生成新密钥并加密保存（保留名称与权限）。旧密钥将立即失效，已配置的 AI 客户端需更新为新密钥。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认重置'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final issued =
        await widget.appState.mcpAuthService.rotateTokenSecret(token.id);
    if (issued == null || !mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => _IssuedMcpTokenDialog(
        issued: issued,
        endpointUrl: widget.appState.mcpServer.endpointUrl,
        defaultDownloadDir: widget.appState.defaultDownloadDir,
        isRotated: true,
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
          '确定撤销客户端「${token.clientName}」（${token.keyPrefix}）的访问权限吗？撤销将立即生效并删除本机保存的密钥密文，关联的待确认申请也会同步作废。',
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
        final activeTokens = auth.activeTokens;
        final revokedTokens = auth.revokedTokens;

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
                          '标准 Streamable HTTP（protocolVersion 2025-11-25），让本机 AI 直接浏览网盘、下载文件到本机或上传本地文件。',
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
                      _buildTokensSection(
                        p,
                        server,
                        activeTokens,
                        revokedTokens,
                      ),
                      const SizedBox(height: 16),
                      _buildApprovalsCard(p, server, pending, allApprovals),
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

  Widget _buildTokensSection(
    AppPalette p,
    McpServer server,
    List<McpClientToken> activeTokens,
    List<McpClientToken> revokedTokens,
  ) {
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 柔和安全提示横幅
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: p.pale.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.accent.withValues(alpha: 0.16)),
            ),
            child: Text(
              '持有令牌即可按已勾选权限访问你的网盘，请只交给你信任的本机 AI 客户端。令牌密文已通过本机 DPAPI 加密保存，后续进入本页随时可查看、复制或修改权限。',
              style: TextStyle(
                fontSize: 12.5,
                color: p.sidebarSelectedText,
                height: 1.5,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Text(
                '已生成的令牌（${activeTokens.length}）',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: p.ink,
                  fontFeatures: AppFonts.tabular,
                ),
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: _openCreateTokenDialog,
                icon: const Icon(Icons.key_rounded, size: 17),
                label: const Text('生成新令牌'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (activeTokens.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
              decoration: BoxDecoration(
                color: p.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.edge),
              ),
              child: Text(
                '尚未生成任何有效令牌。点击右上角「生成新令牌」，生成后可随时在此查看、复制令牌或一键复制给 AI。',
                style: TextStyle(fontSize: 13, color: p.muted),
              ),
            )
          else
            Column(
              children: [
                for (var i = 0; i < activeTokens.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  _McpTokenCard(
                    key: ValueKey(activeTokens[i].id),
                    token: activeTokens[i],
                    appState: widget.appState,
                    endpointUrl: server.endpointUrl,
                    onEdit: () => _openEditTokenDialog(activeTokens[i]),
                    onRotate: () => _confirmRotateSecret(activeTokens[i]),
                    onRevoke: () => _confirmRevoke(activeTokens[i]),
                    onToast: _toast,
                  ),
                ],
              ],
            ),
          if (revokedTokens.isNotEmpty) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                InkWell(
                  onTap: () => setState(() => _showRevoked = !_showRevoked),
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _showRevoked
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          size: 16,
                          color: p.muted,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '已撤销的历史令牌（${revokedTokens.length}）',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: p.muted,
                            fontFeatures: AppFonts.tabular,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: widget.appState.mcpAuthService.purgeRevoked,
                  child: const Text('清理历史记录'),
                ),
              ],
            ),
            if (_showRevoked) ...[
              const SizedBox(height: 6),
              for (final t in revokedTokens)
                Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: p.surfaceSubtle,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.edge),
                  ),
                  child: Row(
                    children: [
                      Text(
                        t.clientName,
                        style: TextStyle(
                          fontSize: 13,
                          color: p.muted,
                          decoration: TextDecoration.lineThrough,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        t.keyPrefix,
                        style: TextStyle(
                          fontFamily: AppFonts.monoFamily,
                          fontSize: 12,
                          color: p.muted,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '已撤销',
                        style: TextStyle(fontSize: 12, color: p.muted),
                      ),
                    ],
                  ),
                ),
            ],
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
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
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
}

/// 单个有效 MCP 令牌卡片：支持随时「改权限 / 查看 / 复制令牌 / 复制对话 / 撤销」与折叠连接说明。
class _McpTokenCard extends StatefulWidget {
  final McpClientToken token;
  final AppState appState;
  final String endpointUrl;
  final VoidCallback onEdit;
  final VoidCallback onRotate;
  final VoidCallback onRevoke;
  final ValueChanged<String> onToast;

  const _McpTokenCard({
    super.key,
    required this.token,
    required this.appState,
    required this.endpointUrl,
    required this.onEdit,
    required this.onRotate,
    required this.onRevoke,
    required this.onToast,
  });

  @override
  State<_McpTokenCard> createState() => _McpTokenCardState();
}

class _McpTokenCardState extends State<_McpTokenCard> {
  String? _revealedSecret;
  bool _loadingSecret = false;
  bool _guideExpanded = false;

  @override
  void didUpdateWidget(covariant _McpTokenCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 若密钥被重置或摘要发生变化，自动收起旧的明文显示
    if (oldWidget.token.keyHash != widget.token.keyHash) {
      _revealedSecret = null;
    }
  }

  Future<String?> _loadSecret() async {
    if (_revealedSecret != null) return _revealedSecret;
    setState(() => _loadingSecret = true);
    final secret = await widget.appState.mcpAuthService
        .readTokenSecret(widget.token.id);
    if (!mounted) return null;
    setState(() => _loadingSecret = false);
    if (secret == null) {
      widget.onToast('该令牌未保存密文，请先点击「重置密钥」');
    }
    return secret;
  }

  Future<void> _toggleReveal() async {
    if (_revealedSecret != null) {
      setState(() => _revealedSecret = null);
      return;
    }
    final secret = await _loadSecret();
    if (secret != null && mounted) {
      setState(() => _revealedSecret = secret);
    }
  }

  Future<void> _copyToken() async {
    final secret = await _loadSecret();
    if (secret == null) return;
    await Clipboard.setData(ClipboardData(text: secret));
    widget.onToast('已复制「${widget.token.clientName}」的完整令牌');
  }

  Future<void> _copyPrompt() async {
    final secret = await _loadSecret();
    if (secret == null) return;
    final prompt = McpAuthService.buildAiConnectionPrompt(
      endpointUrl: widget.endpointUrl,
      plaintextKey: secret,
      scopes: widget.token.scopes,
      defaultDownloadDir: widget.appState.defaultDownloadDir,
    );
    await Clipboard.setData(ClipboardData(text: prompt));
    widget.onToast('已复制完整 AI 接入对话说明');
  }

  Future<void> _copyJsonConfig() async {
    final secret = await _loadSecret();
    if (secret == null) return;
    final jsonText = McpAuthService.buildJsonConfigSnippet(
      endpointUrl: widget.endpointUrl,
      tokenDisplay: secret,
    );
    await Clipboard.setData(ClipboardData(text: jsonText));
    widget.onToast('已复制 MCP 客户端 JSON 配置');
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final token = widget.token;
    final badges = token.scopes.describeBadges();
    final canReadSecret = token.hasStoredSecret;
    final isRevealed = _revealedSecret != null;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.edge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 标题与时间
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      token.clientName,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '生成于 ${_fmtTime(token.createdAt)}${token.lastUsedAt != null ? ' · 最近使用 ${_fmtTime(token.lastUsedAt!)}' : ' · 尚未使用'}',
                      style: TextStyle(
                        fontSize: 12,
                        color: p.muted,
                        fontFeatures: AppFonts.tabular,
                      ),
                    ),
                  ],
                ),
              ),
              StatusPill(
                label: '有效',
                foreground: p.success,
                background: p.successBg,
              ),
            ],
          ),
          const SizedBox(height: 12),

          // 操作按钮栏（改权限 / 查看 / 复制令牌 / 复制对话 / 撤销）
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _CardActionButton(
                icon: Icons.edit_outlined,
                label: '改权限',
                onPressed: widget.onEdit,
              ),
              if (canReadSecret) ...[
                _CardActionButton(
                  icon: isRevealed
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  label: isRevealed ? '隐藏' : '查看',
                  active: isRevealed,
                  onPressed: _loadingSecret ? null : _toggleReveal,
                ),
                _CardActionButton(
                  icon: Icons.copy_rounded,
                  label: '复制令牌',
                  onPressed: _loadingSecret ? null : _copyToken,
                ),
                _CardActionButton(
                  icon: Icons.chat_bubble_outline_rounded,
                  label: '复制对话',
                  tooltip: '一键复制含地址、令牌与规则的完整说明，直接发给 AI',
                  onPressed: _loadingSecret ? null : _copyPrompt,
                ),
              ] else
                _CardActionButton(
                  icon: Icons.refresh_rounded,
                  label: '重置密钥',
                  active: true,
                  tooltip: '旧版本生成的令牌未存密文，重置后可随时查看和复制',
                  onPressed: widget.onRotate,
                ),
              _CardActionButton(
                icon: Icons.delete_outline_rounded,
                label: '撤销',
                danger: true,
                onPressed: widget.onRevoke,
              ),
            ],
          ),
          const SizedBox(height: 12),

          // 令牌展示条（默认隐藏，点击查看后展示完整明文）
          InkWell(
            onTap: canReadSecret ? _toggleReveal : widget.onRotate,
            borderRadius: BorderRadius.circular(9),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
              decoration: BoxDecoration(
                color: p.surfaceSubtle,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: isRevealed
                      ? p.accent.withValues(alpha: 0.45)
                      : p.edge.withValues(alpha: 0.8),
                ),
              ),
              child: isRevealed
                  ? SelectableText(
                      _revealedSecret!,
                      style: TextStyle(
                        fontFamily: AppFonts.monoFamily,
                        fontFamilyFallback: AppFonts.monoFallback,
                        fontSize: 12.5,
                        color: p.ink,
                        fontFeatures: AppFonts.tabular,
                      ),
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: Text(
                            canReadSecret
                                ? '点击“查看”显示完整令牌（${token.keyPrefix}）'
                                : '旧版本生成的令牌未保存密文，点击“重置密钥”即可永久支持随时查看与复制',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: canReadSecret ? p.muted : p.warn,
                            ),
                          ),
                        ),
                        if (_loadingSecret)
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 12),

          // 权限标签行
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(Icons.lock_outline_rounded, size: 14, color: p.muted),
              const SizedBox(width: 5),
              Text(
                '权限',
                style: TextStyle(fontSize: 12, color: p.muted),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (badges.isEmpty)
                      _ScopePill(
                        module: '未授予任何模块',
                        level: '',
                        isWritable: false,
                      )
                    else
                      for (final b in badges)
                        _ScopePill(
                          module: b.module,
                          level: b.level,
                          isWritable: b.isWritable,
                        ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 10),
          Divider(height: 1, color: p.edge.withValues(alpha: 0.7)),

          // 可折叠连接说明
          InkWell(
            onTap: () => setState(() => _guideExpanded = !_guideExpanded),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 2),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome_outlined, size: 15, color: p.muted),
                  const SizedBox(width: 6),
                  Text(
                    '连接说明（可折叠）',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: p.sub,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    _guideExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: p.muted,
                  ),
                ],
              ),
            ),
          ),
          if (_guideExpanded) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.surfaceSubtle,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.edge),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'MCP Streamable HTTP 配置示例（支持 T3 Code / Claude / Cursor 等客户端）',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: p.sub,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    McpAuthService.buildJsonConfigSnippet(
                      endpointUrl: widget.endpointUrl,
                      tokenDisplay: _revealedSecret ?? '<点击上方“查看”或直接点下方复制按钮>',
                    ),
                    style: TextStyle(
                      fontFamily: AppFonts.monoFamily,
                      fontFamilyFallback: AppFonts.monoFallback,
                      fontSize: 11.5,
                      color: p.ink,
                      height: 1.5,
                    ),
                  ),
                  if (canReadSecret) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _copyJsonConfig,
                          icon: const Icon(Icons.data_object_rounded, size: 15),
                          label: const Text('复制 JSON 配置'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: _copyPrompt,
                          icon: const Icon(Icons.copy_all_rounded, size: 15),
                          label: const Text('一键复制给 AI'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _fmtTime(DateTime dt) {
    final l = dt.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${l.year}/${two(l.month)}/${two(l.day)} ${two(l.hour)}:${two(l.minute)}:${two(l.second)}';
  }
}

class _CardActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? tooltip;
  final bool active;
  final bool danger;
  final VoidCallback? onPressed;

  const _CardActionButton({
    required this.icon,
    required this.label,
    this.tooltip,
    this.active = false,
    this.danger = false,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final fg = danger
        ? p.danger
        : (active ? p.accent : p.ink);
    final bg = danger
        ? p.dangerBg.withValues(alpha: 0.45)
        : (active ? p.pale : p.surface);
    final borderColor = danger
        ? p.danger.withValues(alpha: 0.3)
        : (active ? p.accent.withValues(alpha: 0.35) : p.edge);

    final btn = OutlinedButton.icon(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: fg,
        backgroundColor: bg,
        side: BorderSide(color: borderColor),
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(
          fontFamily: AppFonts.uiFamily,
          fontFamilyFallback: AppFonts.uiFallback,
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
        ),
      ),
      icon: Icon(icon, size: 14.5),
      label: Text(label),
    );

    if (tooltip != null) {
      return Tooltip(message: tooltip!, child: btn);
    }
    return btn;
  }
}

class _ScopePill extends StatelessWidget {
  final String module;
  final String level;
  final bool isWritable;

  const _ScopePill({
    required this.module,
    required this.level,
    required this.isWritable,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final bg = isWritable ? p.warnBg : p.surfaceSubtle;
    final border = isWritable
        ? p.warn.withValues(alpha: 0.35)
        : p.edge;
    final moduleColor = isWritable ? p.ink : p.sub;
    final levelColor = isWritable ? p.warn : p.muted;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            module,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: moduleColor,
            ),
          ),
          if (level.isNotEmpty) ...[
            const SizedBox(width: 4),
            Text(
              level,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: levelColor,
              ),
            ),
          ],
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

/// 签发新令牌 / 修改已有令牌权限的共用对话框。
class _McpTokenEditorDialog extends StatefulWidget {
  final AppState appState;
  final McpClientToken? editingToken;

  const _McpTokenEditorDialog({
    required this.appState,
    this.editingToken,
  });

  @override
  State<_McpTokenEditorDialog> createState() => _McpTokenEditorDialogState();
}

class _McpTokenEditorDialogState extends State<_McpTokenEditorDialog> {
  late final TextEditingController _nameCtrl;
  late bool _browse;
  late McpWriteAccess _download;
  late McpWriteAccess _upload;
  late McpWriteAccess _manage;
  bool _saving = false;

  bool get _isEditing => widget.editingToken != null;

  @override
  void initState() {
    super.initState();
    final editing = widget.editingToken;
    _nameCtrl = TextEditingController(
      text: editing?.clientName ?? 'T3 Code 本机助手',
    );
    final scopes = editing?.scopes ?? McpTokenScopes.defaultReadOnly;
    _browse = scopes.browseReadOnly;
    _download = scopes.download;
    _upload = scopes.upload;
    _manage = scopes.manage;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _saving = true);
    final scopes = McpTokenScopes(
      browseReadOnly: _browse,
      download: _download,
      upload: _upload,
      manage: _manage,
    );

    if (_isEditing) {
      await widget.appState.mcpAuthService.updateToken(
        widget.editingToken!.id,
        clientName: _nameCtrl.text,
        scopes: scopes,
      );
      if (mounted) Navigator.of(context).pop(true);
      return;
    }

    final issued = await widget.appState.mcpAuthService.issueToken(
      clientName: _nameCtrl.text,
      scopes: scopes,
    );
    if (mounted) {
      Navigator.of(context).pop(issued);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return AlertDialog(
      title: Text(_isEditing ? '修改令牌权限' : '生成新的 MCP 令牌'),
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
                autofocus: !_isEditing,
                decoration: const InputDecoration(
                  hintText: '例如：T3 Code / Claude Desktop / 自动化脚本',
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '模块权限（不开放云端删除或任意系统命令）',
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
                    style:
                        TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                subtitle: Text('列出网盘目录、搜索文件、查询下载进度与已完成本地路径',
                    style: TextStyle(fontSize: 12, color: p.muted)),
                value: _browse,
                onChanged: (v) => setState(() => _browse = v),
              ),
              Divider(height: 1, color: p.edge),
              _writeAccessRow(
                title: '下载文件到本机',
                subtitle: '支持指定任意本机目录（默认落盘到下载目录，不覆盖已有文件）',
                value: _download,
                onChanged: (v) => setState(() => _download = v),
                p: p,
              ),
              Divider(height: 1, color: p.edge),
              _writeAccessRow(
                title: '上传本地文件与新建文件夹',
                subtitle: '允许上传本机已有文件到网盘并在云端新建目录',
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
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_isEditing ? '保存权限' : '生成令牌'),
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

/// 令牌签发 / 重置成功后的快捷复制对话框（后续仍可随时在卡片中查看或复制）。
class _IssuedMcpTokenDialog extends StatefulWidget {
  final IssuedMcpToken issued;
  final String endpointUrl;
  final String defaultDownloadDir;
  final bool isRotated;

  const _IssuedMcpTokenDialog({
    required this.issued,
    required this.endpointUrl,
    required this.defaultDownloadDir,
    this.isRotated = false,
  });

  @override
  State<_IssuedMcpTokenDialog> createState() => _IssuedMcpTokenDialogState();
}

class _IssuedMcpTokenDialogState extends State<_IssuedMcpTokenDialog> {
  bool _copiedFull = false;
  bool _copiedKey = false;

  String get _fullPrompt => McpAuthService.buildAiConnectionPrompt(
        endpointUrl: widget.endpointUrl,
        plaintextKey: widget.issued.plaintextKey,
        scopes: widget.issued.record.scopes,
        defaultDownloadDir: widget.defaultDownloadDir,
      );

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return AlertDialog(
      title: Text(widget.isRotated ? '令牌密钥已重置' : 'MCP 令牌已生成'),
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
                  color: p.successBg,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Row(
                  children: [
                    Icon(Icons.verified_user_outlined,
                        size: 18, color: p.success),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '令牌已通过 Windows DPAPI 加密保存。后续进入「MCP 服务」页面可随时点击「查看」「复制令牌」或「复制对话」，无需重新生成。',
                        style:
                            TextStyle(fontSize: 12.5, color: p.ink, height: 1.45),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text('完整令牌', style: TextStyle(fontSize: 12, color: p.muted)),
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
          label: Text(_copiedKey ? '已复制令牌' : '仅复制令牌'),
        ),
        FilledButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: _fullPrompt));
            setState(() => _copiedFull = true);
          },
          icon: Icon(_copiedFull ? Icons.check_rounded : Icons.copy_all_rounded,
              size: 17),
          label: Text(_copiedFull ? '已复制接入对话' : '一键复制给 AI'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('完成'),
        ),
      ],
    );
  }
}
