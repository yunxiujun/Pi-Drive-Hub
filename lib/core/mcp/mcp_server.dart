/// PI 网盘本地 MCP Streamable HTTP 服务端（protocolVersion: 2025-11-25）。
///
/// 安全与合规边界：
/// 1. 仅绑定本机回环地址 127.0.0.1（不向局域网或公网暴露）。
/// 2. 每次请求重新校验 Bearer Token 有效性与权限作用域；撤销立即生效。
/// 3. tools/list 严格只暴露当前令牌获准使用的工具。
/// 4. 写操作支持「先预览、用户界面确认后再落盘执行」，有效期 15 分钟，
///    拒绝/过期/撤销/服务重启后均不可执行。
/// 5. 严禁输出 Cookie、BDUSS、__puus、AccessToken、直链 URL 或明文 Key。
/// 6. 严禁提供云端删除、任意命令执行或跳出白名单目录的文件读写。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/cloud_account.dart';
import '../models/cloud_file.dart';
import '../providers/auth_error.dart';
import '../providers/cloud_provider.dart';
import '../state/download_manager.dart';
import '../state/upload_manager.dart';
import 'mcp_auth_service.dart';
import 'mcp_models.dart';

/// MCP 服务端操作网盘的抽象门面（便于生产接 AppState，单测接 Mock）。
abstract class McpDriveFacade {
  List<CloudProvider> get providers;
  CloudProvider? get currentProvider;
  CloudAccount? get currentAccount;
  Set<String> get savedProviderIds;
  DownloadManager get downloadManager;
  UploadManager get uploadManager;
  String get defaultDownloadDir;
  List<String> get allowedLocalDirs;

  /// 解析并确保目标网盘已恢复会话（不主动弹出 WebView）。
  Future<CloudProvider> resolveReadyProvider(String? providerId);
}

class McpServer extends ChangeNotifier {
  static const String protocolVersion = '2025-11-25';
  static const Set<String> supportedVersions = {
    '2025-11-25',
    '2025-03-26',
    '2024-11-05',
  };
  static const Duration approvalTtl = Duration(minutes: 15);

  final McpAuthService authService;
  final McpDriveFacade facade;
  final Random _random = Random.secure();

  HttpServer? _httpServer;
  int _port = 18923;
  String? _lastError;
  bool _disposed = false;

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// 待确认与近期已处理的写操作申请（仅驻留内存，重启后全部失效）。
  final List<McpApprovalRequest> _approvals = [];

  McpServer({
    required this.authService,
    required this.facade,
  }) {
    authService.addListener(_onTokensChanged);
  }

  bool get isRunning => _httpServer != null;
  int get port => _httpServer?.port ?? _port;
  String get endpointUrl => 'http://127.0.0.1:$port/mcp';
  String get healthUrl => 'http://127.0.0.1:$port/healthz';
  String? get lastError => _lastError;

  List<McpApprovalRequest> get approvals {
    _sweepExpiredApprovals();
    return List.unmodifiable(_approvals);
  }

  List<McpApprovalRequest> get pendingApprovals {
    _sweepExpiredApprovals();
    return _approvals
        .where((a) => a.status == McpApprovalStatus.pending)
        .toList(growable: false);
  }

  void _onTokensChanged() {
    var changed = false;
    for (final req in _approvals) {
      if (req.status == McpApprovalStatus.pending) {
        final token = authService.findById(req.tokenId);
        if (token == null || token.isRevoked) {
          req.status = McpApprovalStatus.revoked;
          req.resultMessage = '关联令牌已撤销，申请自动作废';
          changed = true;
        }
      }
    }
    if (changed) _safeNotify();
  }

  void _sweepExpiredApprovals() {
    var changed = false;
    final now = DateTime.now();
    for (final req in _approvals) {
      if (req.status == McpApprovalStatus.pending &&
          now.isAfter(req.expiresAt)) {
        req.status = McpApprovalStatus.expired;
        req.resultMessage = '申请已超过 15 分钟有效期';
        changed = true;
      }
    }
    if (changed) {
      // 避免在 build 期间同步通知，仅标记状态
    }
  }

  /// 启动本地回环 MCP 服务（固定绑定 127.0.0.1，支持传入 0 让系统分配测试端口）。
  Future<bool> start({int port = 18923}) async {
    await stop();
    _lastError = null;
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      _httpServer = server;
      _port = server.port;
      server.listen(
        _handleHttpRequest,
        onError: (Object e) {
          _lastError = sanitizeErrorText(e);
          _safeNotify();
        },
      );
      _safeNotify();
      return true;
    } catch (e) {
      _lastError = sanitizeErrorText(e);
      _safeNotify();
      return false;
    }
  }

  /// 停止服务并清空未确认申请（重启后所有 pending 申请需重新提交）。
  Future<void> stop() async {
    final server = _httpServer;
    _httpServer = null;
    if (server != null) {
      try {
        await server.close(force: true);
      } catch (_) {}
    }
    await authService.flush();
    for (final req in _approvals) {
      if (req.status == McpApprovalStatus.pending) {
        req.status = McpApprovalStatus.expired;
        req.resultMessage = '服务已停止，需重新发起申请';
      }
    }
    _safeNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    authService.removeListener(_onTokensChanged);
    final server = _httpServer;
    _httpServer = null;
    if (server != null) {
      unawaited(server.close(force: true));
    }
    super.dispose();
  }

  /// 用户在 UI 中确认执行某条待审批写操作。
  Future<void> approveRequest(String approvalId) async {
    _sweepExpiredApprovals();
    final req = _findApproval(approvalId);
    if (req == null) return;
    if (req.status != McpApprovalStatus.pending) {
      notifyListeners();
      return;
    }
    // 确认瞬间再次核对：令牌仍有效且未撤销、权限仍有效、未过期
    final token = authService.findById(req.tokenId);
    if (token == null || token.isRevoked) {
      req.status = McpApprovalStatus.revoked;
      req.resultMessage = '关联令牌已撤销，拒绝执行';
      notifyListeners();
      return;
    }
    if (DateTime.now().isAfter(req.expiresAt)) {
      req.status = McpApprovalStatus.expired;
      req.resultMessage = '申请已过期，拒绝执行';
      notifyListeners();
      return;
    }
    if (!_hasToolPermission(token.scopes, req.toolName)) {
      req.status = McpApprovalStatus.rejected;
      req.resultMessage = '当前令牌未授权此操作';
      notifyListeners();
      return;
    }

    try {
      final result = await _executeWriteTool(req.toolName, req.arguments);
      req.status = McpApprovalStatus.executed;
      req.resultData = result;
      req.resultMessage = '已确认并提交执行';
    } catch (e) {
      req.status = McpApprovalStatus.failed;
      req.resultMessage = sanitizeErrorText(e);
    }
    notifyListeners();
  }

  /// 用户在 UI 中拒绝某条待审批申请。
  void rejectRequest(String approvalId) {
    _sweepExpiredApprovals();
    final req = _findApproval(approvalId);
    if (req == null || req.status != McpApprovalStatus.pending) return;
    req.status = McpApprovalStatus.rejected;
    req.resultMessage = '用户已拒绝该操作';
    notifyListeners();
  }

  void refreshApprovals() {
    _sweepExpiredApprovals();
    notifyListeners();
  }

  McpApprovalRequest? _findApproval(String id) {
    for (final a in _approvals) {
      if (a.id == id) return a;
    }
    return null;
  }

  // ==================== HTTP / JSON-RPC 路由 ====================

  Future<void> _handleHttpRequest(HttpRequest request) async {
    final path = request.uri.path;

    // 仅允许本地健康检查无需认证（且只吐最简状态，不含敏感信息）
    if (request.method == 'GET' && path == '/healthz') {
      await _writeJson(request.response, HttpStatus.ok, {
        'status': 'ok',
        'service': 'pi-drive-hub-mcp',
        'protocolVersion': protocolVersion,
      });
      return;
    }

    if (path != '/mcp') {
      await _writeJson(request.response, HttpStatus.notFound, {
        'error': 'Not Found',
      });
      return;
    }

    if (request.method == 'OPTIONS') {
      request.response.statusCode = HttpStatus.noContent;
      await request.response.close();
      return;
    }

    if (request.method == 'DELETE') {
      // Streamable HTTP 会话终止（无状态直接返回 204）
      request.response.statusCode = HttpStatus.noContent;
      await request.response.close();
      return;
    }

    if (request.method != 'POST') {
      await _writeJson(request.response, HttpStatus.methodNotAllowed, {
        'error': 'Method Not Allowed',
      });
      return;
    }

    // 1. 认证校验：每次请求实时检查 Bearer Key
    final authHeader = request.headers.value(HttpHeaders.authorizationHeader);
    final bearer = _extractBearer(authHeader);
    final token = authService.authenticate(bearer);
    if (token == null) {
      await _writeJson(request.response, HttpStatus.unauthorized, {
        'jsonrpc': '2.0',
        'error': {
          'code': -32001,
          'message': '认证失败：无效或已撤销的 MCP 令牌',
        },
      });
      return;
    }

    // 2. 解析 JSON-RPC 请求体
    Map<String, dynamic> rpc;
    try {
      final rawBody = await utf8.decoder.bind(request).join();
      final decoded = jsonDecode(rawBody);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('JSON-RPC body must be an object');
      }
      rpc = decoded;
    } catch (_) {
      await _writeJson(request.response, HttpStatus.badRequest, {
        'jsonrpc': '2.0',
        'error': {'code': -32700, 'message': 'Parse error'},
      });
      return;
    }

    final id = rpc['id'];
    final method = rpc['method']?.toString() ?? '';
    final params = (rpc['params'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};

    // 3. 处理无 id 的 Notification（如 notifications/initialized）
    if (method == 'notifications/initialized' ||
        (method.startsWith('notifications/') && id == null)) {
      request.response.statusCode = HttpStatus.accepted;
      request.response.headers.set('MCP-Protocol-Version', protocolVersion);
      await request.response.close();
      return;
    }

    // 4. 分发标准 MCP 方法
    try {
      switch (method) {
        case 'initialize':
          final requested = params['protocolVersion']?.toString();
          final negotiated = (requested != null &&
                  supportedVersions.contains(requested))
              ? requested
              : protocolVersion;
          request.response.headers.set('MCP-Protocol-Version', negotiated);
          await _writeRpcResult(request.response, id, {
            'protocolVersion': negotiated,
            'capabilities': {
              'tools': {'listChanged': false},
            },
            'serverInfo': {
              'name': 'pi-drive-hub-mcp',
              'version': '1.1.0',
            },
          });
          return;

        case 'ping':
          request.response.headers.set('MCP-Protocol-Version', protocolVersion);
          await _writeRpcResult(request.response, id, const <String, dynamic>{});
          return;

        case 'tools/list':
          request.response.headers.set('MCP-Protocol-Version', protocolVersion);
          await _writeRpcResult(request.response, id, {
            'tools': _authorizedToolsSchema(token.scopes),
          });
          return;

        case 'tools/call':
          request.response.headers.set('MCP-Protocol-Version', protocolVersion);
          final toolName = params['name']?.toString() ?? '';
          final args = (params['arguments'] as Map?)?.cast<String, dynamic>() ??
              const <String, dynamic>{};
          final callResult = await _handleToolCall(token, toolName, args);
          await _writeRpcResult(request.response, id, callResult);
          return;

        default:
          await _writeRpcError(
            request.response,
            id,
            -32601,
            'Method not found: $method',
          );
          return;
      }
    } catch (e) {
      await _writeRpcError(
        request.response,
        id,
        -32603,
        sanitizeErrorText(e),
      );
    }
  }

  String? _extractBearer(String? header) {
    if (header == null) return null;
    final trimmed = header.trim();
    if (!trimmed.toLowerCase().startsWith('bearer ')) return null;
    final token = trimmed.substring(7).trim();
    return token.isEmpty ? null : token;
  }

  Future<void> _writeRpcResult(
    HttpResponse response,
    Object? id,
    Map<String, dynamic> result,
  ) {
    return _writeJson(response, HttpStatus.ok, {
      'jsonrpc': '2.0',
      'id': id,
      'result': result,
    });
  }

  Future<void> _writeRpcError(
    HttpResponse response,
    Object? id,
    int code,
    String message,
  ) {
    return _writeJson(response, HttpStatus.ok, {
      'jsonrpc': '2.0',
      'id': id,
      'error': {'code': code, 'message': message},
    });
  }

  Future<void> _writeJson(
    HttpResponse response,
    int statusCode,
    Map<String, dynamic> body,
  ) async {
    response.statusCode = statusCode;
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(body));
    await response.close();
  }

  // ==================== 工具清单（按权限动态裁剪） ====================

  List<Map<String, dynamic>> _authorizedToolsSchema(McpTokenScopes scopes) {
    final list = <Map<String, dynamic>>[];

    if (scopes.browseReadOnly) {
      list.addAll([
        {
          'name': 'get_status',
          'description':
              '查询 PI 网盘当前登录状态、各网盘通道、默认下载目录与允许读写的本机目录白名单（不返回任何登录凭证）。',
          'inputSchema': {
            'type': 'object',
            'properties': const <String, dynamic>{},
            'additionalProperties': false,
          },
        },
        {
          'name': 'list_files',
          'description': '列出指定网盘目录下的文件和子文件夹。',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'path': {
                'type': 'string',
                'description': '网盘目录路径，例如 / 或 /工作资料',
                'default': '/',
              },
              'provider': {
                'type': 'string',
                'description': '可选网盘 ID（quark / baidu_client / pan123），省略则使用当前已登录网盘',
              },
            },
            'additionalProperties': false,
          },
        },
        {
          'name': 'search_files',
          'description': '按文件名关键词搜索网盘文件。',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'keyword': {
                'type': 'string',
                'description': '文件名搜索关键词',
              },
              'provider': {
                'type': 'string',
                'description': '可选网盘 ID（quark / baidu_client / pan123）',
              },
            },
            'required': ['keyword'],
            'additionalProperties': false,
          },
        },
        {
          'name': 'list_transfers',
          'description': '列出所有下载和上传任务状态。仅已完整落盘的任务会返回 local_path。',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'type': {
                'type': 'string',
                'enum': ['all', 'download', 'upload'],
                'default': 'all',
              },
            },
            'additionalProperties': false,
          },
        },
        {
          'name': 'get_transfer',
          'description': '按任务 ID 查询单个下载/上传任务的进度、速度与已完成本地路径。',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'task_id': {
                'type': 'string',
                'description': '任务 ID（dl_... 或 ul_...）',
              },
            },
            'required': ['task_id'],
            'additionalProperties': false,
          },
        },
        {
          'name': 'get_approval_status',
          'description': '查询某条待确认写操作申请（approval_id）的审批与执行结果。',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'approval_id': {
                'type': 'string',
                'description': '申请 ID（apr_...）',
              },
            },
            'required': ['approval_id'],
            'additionalProperties': false,
          },
        },
      ]);
    }

    if (scopes.download != McpWriteAccess.none) {
      final confirmNote = scopes.download == McpWriteAccess.confirmRequired
          ? '（需用户在 PI 网盘界面确认后才会开始下载）'
          : '';
      list.addAll([
        {
          'name': 'start_download',
          'description': '将网盘文件下载到本机白名单目录中$confirmNote。',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'remote_path': {
                'type': 'string',
                'description': '网盘内文件完整路径，如 /资料/report.pdf',
              },
              'local_dir': {
                'type': 'string',
                'description': '可选本机保存目录（必须位于白名单目录内；省略则用默认下载目录）',
              },
              'provider': {
                'type': 'string',
                'description': '可选网盘 ID',
              },
            },
            'required': ['remote_path'],
            'additionalProperties': false,
          },
        },
        {
          'name': 'control_transfer',
          'description': '暂停、继续、重试或取消已有下载/上传任务$confirmNote。',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'task_id': {'type': 'string', 'description': '任务 ID'},
              'action': {
                'type': 'string',
                'enum': ['pause', 'resume', 'retry', 'cancel'],
              },
            },
            'required': ['task_id', 'action'],
            'additionalProperties': false,
          },
        },
      ]);
    }

    if (scopes.upload != McpWriteAccess.none) {
      final confirmNote = scopes.upload == McpWriteAccess.confirmRequired
          ? '（需用户在 PI 网盘界面确认后才会执行）'
          : '';
      list.addAll([
        {
          'name': 'start_upload',
          'description': '将本机白名单目录内的文件上传到网盘指定目录$confirmNote。',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'local_path': {
                'type': 'string',
                'description': '本机文件完整路径（必须位于允许的本地目录白名单内）',
              },
              'remote_dir': {
                'type': 'string',
                'description': '网盘目标目录，例如 / 或 /AI归档',
                'default': '/',
              },
              'provider': {
                'type': 'string',
                'description': '可选网盘 ID',
              },
            },
            'required': ['local_path'],
            'additionalProperties': false,
          },
        },
        {
          'name': 'create_folder',
          'description': '在网盘中新建文件夹$confirmNote。',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'parent_path': {
                'type': 'string',
                'description': '父目录路径，如 /',
                'default': '/',
              },
              'name': {
                'type': 'string',
                'description': '新文件夹名称',
              },
              'provider': {
                'type': 'string',
                'description': '可选网盘 ID',
              },
            },
            'required': ['name'],
            'additionalProperties': false,
          },
        },
      ]);
    }

    if (scopes.manage != McpWriteAccess.none) {
      final confirmNote = scopes.manage == McpWriteAccess.confirmRequired
          ? '（需用户在 PI 网盘界面确认后才会执行）'
          : '';
      list.addAll([
        {
          'name': 'rename_item',
          'description': '重命名网盘文件或文件夹$confirmNote。',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'path': {'type': 'string', 'description': '原网盘完整路径'},
              'new_name': {'type': 'string', 'description': '新名称'},
              'provider': {'type': 'string', 'description': '可选网盘 ID'},
            },
            'required': ['path', 'new_name'],
            'additionalProperties': false,
          },
        },
        {
          'name': 'move_item',
          'description': '移动网盘文件或文件夹到其他目录$confirmNote。',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'from_path': {'type': 'string', 'description': '源网盘完整路径'},
              'to_dir': {'type': 'string', 'description': '目标网盘目录'},
              'provider': {'type': 'string', 'description': '可选网盘 ID'},
            },
            'required': ['from_path', 'to_dir'],
            'additionalProperties': false,
          },
        },
      ]);
    }

    return list;
  }

  // ==================== 工具调用与权限守卫 ====================

  bool _hasToolPermission(McpTokenScopes scopes, String toolName) {
    switch (toolName) {
      case 'get_status':
      case 'list_files':
      case 'search_files':
      case 'list_transfers':
      case 'get_transfer':
      case 'get_approval_status':
        return scopes.browseReadOnly;
      case 'start_download':
      case 'control_transfer':
        return scopes.download != McpWriteAccess.none;
      case 'start_upload':
      case 'create_folder':
        return scopes.upload != McpWriteAccess.none;
      case 'rename_item':
      case 'move_item':
        return scopes.manage != McpWriteAccess.none;
      default:
        return false;
    }
  }

  McpWriteAccess? _writeModeForTool(McpTokenScopes scopes, String toolName) {
    switch (toolName) {
      case 'start_download':
      case 'control_transfer':
        return scopes.download;
      case 'start_upload':
      case 'create_folder':
        return scopes.upload;
      case 'rename_item':
      case 'move_item':
        return scopes.manage;
      default:
        return null;
    }
  }

  Future<Map<String, dynamic>> _handleToolCall(
    McpClientToken token,
    String toolName,
    Map<String, dynamic> args,
  ) async {
    if (!_hasToolPermission(token.scopes, toolName)) {
      return _toolError('当前令牌未授权调用工具: $toolName');
    }

    final writeMode = _writeModeForTool(token.scopes, toolName);
    if (writeMode != null) {
      // 参数与路径预检（在预览阶段就拒绝越权路径或非法参数）
      final validationError = _validateWriteArgs(toolName, args);
      if (validationError != null) {
        return _toolError(validationError);
      }

      if (writeMode == McpWriteAccess.confirmRequired) {
        final approval = _createApprovalRequest(token, toolName, args);
        return _toolSuccess({
          'status': 'pending',
          'approval_id': approval.id,
          'expires_at': approval.expiresAt.toIso8601String(),
          'summary': approval.summary,
          'preview': approval.preview,
          'message': '操作已提交待确认。请提示用户在「PI 网盘 → MCP 服务 → 待确认申请」中核对并确认；确认前不会执行写入。',
        });
      }

      // allowDirect：直接执行
      try {
        final result = await _executeWriteTool(toolName, args);
        return _toolSuccess(result);
      } catch (e) {
        return _toolError(sanitizeErrorText(e));
      }
    }

    // 只读工具
    try {
      final data = await _executeReadTool(token, toolName, args);
      return _toolSuccess(data);
    } catch (e) {
      return _toolError(sanitizeErrorText(e));
    }
  }

  Future<Map<String, dynamic>> _executeReadTool(
    McpClientToken token,
    String toolName,
    Map<String, dynamic> args,
  ) async {
    switch (toolName) {
      case 'get_status':
        final account = facade.currentAccount;
        return {
          'current_provider': facade.currentProvider?.id,
          'current_provider_name': facade.currentProvider?.displayName,
          'logged_in': facade.currentProvider != null && account != null,
          'account': account == null
              ? null
              : {
                  'display_name': account.displayName,
                  'vip_text': account.vipText,
                  'quota_text': account.quotaText,
                },
          'providers': facade.providers
              .map((p) => {
                    'id': p.id,
                    'name': p.displayName,
                    'has_saved_session': facade.savedProviderIds.contains(p.id),
                    'active': facade.currentProvider?.id == p.id &&
                        account != null,
                  })
              .toList(),
          'default_download_dir': facade.defaultDownloadDir,
          'allowed_local_dirs': facade.allowedLocalDirs,
          'active_downloads': facade.downloadManager.runningOrQueuedCount,
          'active_uploads': facade.uploadManager.runningOrQueuedCount,
        };

      case 'list_files':
        final path = _normalizeCloudPath(args['path']?.toString() ?? '/');
        final provider =
            await facade.resolveReadyProvider(args['provider']?.toString());
        final files = await provider.list(path);
        return {
          'provider': provider.id,
          'path': path,
          'count': files.length,
          'items': files.map(_cloudFileToPublicJson).toList(),
        };

      case 'search_files':
        final keyword = (args['keyword']?.toString() ?? '').trim();
        if (keyword.isEmpty) {
          throw ArgumentError('keyword 不能为空');
        }
        final provider =
            await facade.resolveReadyProvider(args['provider']?.toString());
        final files = await provider.search(keyword);
        return {
          'provider': provider.id,
          'keyword': keyword,
          'count': files.length,
          'items': files.map(_cloudFileToPublicJson).toList(),
        };

      case 'list_transfers':
        final filter = args['type']?.toString() ?? 'all';
        final downloads = (filter == 'all' || filter == 'download')
            ? facade.downloadManager.tasks.map((t) => t.toPublicJson()).toList()
            : const <Map<String, dynamic>>[];
        final uploads = (filter == 'all' || filter == 'upload')
            ? facade.uploadManager.tasks.map((t) => t.toPublicJson()).toList()
            : const <Map<String, dynamic>>[];
        return {
          'downloads': downloads,
          'uploads': uploads,
        };

      case 'get_transfer':
        final taskId = (args['task_id']?.toString() ?? '').trim();
        if (taskId.isEmpty) throw ArgumentError('task_id 不能为空');
        final dl = facade.downloadManager.findById(taskId);
        if (dl != null) return dl.toPublicJson();
        final ul = facade.uploadManager.findById(taskId);
        if (ul != null) return ul.toPublicJson();
        throw StateError('未找到任务: $taskId');

      case 'get_approval_status':
        _sweepExpiredApprovals();
        final approvalId = (args['approval_id']?.toString() ?? '').trim();
        if (approvalId.isEmpty) throw ArgumentError('approval_id 不能为空');
        final req = _findApproval(approvalId);
        if (req == null || req.tokenId != token.id) {
          throw StateError('未找到该申请或无权查看: $approvalId');
        }
        return req.toPublicJson();

      default:
        throw StateError('未知只读工具: $toolName');
    }
  }

  String? _validateWriteArgs(String toolName, Map<String, dynamic> args) {
    switch (toolName) {
      case 'start_download':
        final remotePath = (args['remote_path']?.toString() ?? '').trim();
        if (remotePath.isEmpty || remotePath == '/') {
          return 'remote_path 必须为有效网盘文件路径';
        }
        final localDir = (args['local_dir']?.toString() ?? '').trim();
        final targetDir =
            localDir.isEmpty ? facade.defaultDownloadDir : localDir;
        if (targetDir.isEmpty) {
          return '未配置默认下载目录且未指定 local_dir';
        }
        if (!_isPathWithinAllowedDirs(targetDir)) {
          return '目标本地目录不在允许的白名单范围内';
        }
        return null;

      case 'control_transfer':
        final taskId = (args['task_id']?.toString() ?? '').trim();
        final action = (args['action']?.toString() ?? '').trim();
        if (taskId.isEmpty) return 'task_id 不能为空';
        if (!const {'pause', 'resume', 'retry', 'cancel'}.contains(action)) {
          return 'action 仅支持 pause / resume / retry / cancel';
        }
        if (facade.downloadManager.findById(taskId) == null &&
            facade.uploadManager.findById(taskId) == null) {
          return '未找到任务: $taskId';
        }
        return null;

      case 'start_upload':
        final localPath = (args['local_path']?.toString() ?? '').trim();
        if (localPath.isEmpty) return 'local_path 不能为空';
        if (!_isPathWithinAllowedDirs(localPath)) {
          return '上传源文件路径不在允许的本机目录白名单范围内';
        }
        final f = File(localPath);
        if (!f.existsSync()) {
          return '本机文件不存在';
        }
        return null;

      case 'create_folder':
        final name = (args['name']?.toString() ?? '').trim();
        if (name.isEmpty || name.contains('/') || name.contains('\\')) {
          return '文件夹名称无效';
        }
        return null;

      case 'rename_item':
        final path = (args['path']?.toString() ?? '').trim();
        final newName = (args['new_name']?.toString() ?? '').trim();
        if (path.isEmpty || path == '/') return 'path 无效';
        if (newName.isEmpty || newName.contains('/') || newName.contains('\\')) {
          return 'new_name 无效';
        }
        return null;

      case 'move_item':
        final fromPath = (args['from_path']?.toString() ?? '').trim();
        final toDir = (args['to_dir']?.toString() ?? '').trim();
        if (fromPath.isEmpty || fromPath == '/') return 'from_path 无效';
        if (toDir.isEmpty) return 'to_dir 不能为空';
        return null;

      default:
        return '不支持的写工具: $toolName';
    }
  }

  McpApprovalRequest _createApprovalRequest(
    McpClientToken token,
    String toolName,
    Map<String, dynamic> args,
  ) {
    final now = DateTime.now();
    final idBytes = List<int>.generate(6, (_) => _random.nextInt(256));
    final id = 'apr_${idBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';

    String summary;
    Map<String, dynamic> preview;
    switch (toolName) {
      case 'start_download':
        final remotePath = _normalizeCloudPath(args['remote_path'].toString());
        final localDir = (args['local_dir']?.toString() ?? '').trim().isEmpty
            ? facade.defaultDownloadDir
            : args['local_dir'].toString().trim();
        summary = '下载网盘文件 $remotePath → $localDir';
        preview = {
          'action': '下载文件',
          'provider': args['provider'] ?? facade.currentProvider?.id,
          'remote_path': remotePath,
          'local_dir': localDir,
        };
      case 'control_transfer':
        final taskId = args['task_id'].toString();
        final action = args['action'].toString();
        summary = '控制传输任务 $taskId（$action）';
        preview = {'task_id': taskId, 'action': action};
      case 'start_upload':
        final localPath = args['local_path'].toString();
        final remoteDir =
            _normalizeCloudPath(args['remote_dir']?.toString() ?? '/');
        final size = File(localPath).existsSync() ? File(localPath).lengthSync() : 0;
        summary = '上传本机文件 $localPath → $remoteDir';
        preview = {
          'action': '上传文件',
          'provider': args['provider'] ?? facade.currentProvider?.id,
          'local_path': localPath,
          'size_bytes': size,
          'remote_dir': remoteDir,
        };
      case 'create_folder':
        final parent =
            _normalizeCloudPath(args['parent_path']?.toString() ?? '/');
        final name = args['name'].toString().trim();
        summary = '在 $parent 新建文件夹「$name」';
        preview = {
          'action': '新建文件夹',
          'provider': args['provider'] ?? facade.currentProvider?.id,
          'parent_path': parent,
          'name': name,
        };
      case 'rename_item':
        final path = _normalizeCloudPath(args['path'].toString());
        final newName = args['new_name'].toString().trim();
        summary = '重命名 $path → $newName';
        preview = {
          'action': '重命名',
          'provider': args['provider'] ?? facade.currentProvider?.id,
          'path': path,
          'new_name': newName,
        };
      case 'move_item':
        final fromPath = _normalizeCloudPath(args['from_path'].toString());
        final toDir = _normalizeCloudPath(args['to_dir'].toString());
        summary = '移动 $fromPath → $toDir';
        preview = {
          'action': '移动',
          'provider': args['provider'] ?? facade.currentProvider?.id,
          'from_path': fromPath,
          'to_dir': toDir,
        };
      default:
        summary = toolName;
        preview = Map<String, dynamic>.from(args);
    }

    final req = McpApprovalRequest(
      id: id,
      tokenId: token.id,
      clientName: token.clientName,
      toolName: toolName,
      arguments: Map<String, dynamic>.from(args),
      summary: summary,
      preview: preview,
      createdAt: now,
      expiresAt: now.add(approvalTtl),
    );
    _approvals.insert(0, req);
    if (_approvals.length > 100) {
      _approvals.removeRange(100, _approvals.length);
    }
    notifyListeners();
    return req;
  }

  Future<Map<String, dynamic>> _executeWriteTool(
    String toolName,
    Map<String, dynamic> args,
  ) async {
    switch (toolName) {
      case 'start_download':
        final remotePath = _normalizeCloudPath(args['remote_path'].toString());
        final requestedDir = (args['local_dir']?.toString() ?? '').trim();
        final targetDir =
            requestedDir.isEmpty ? facade.defaultDownloadDir : requestedDir;
        if (!_isPathWithinAllowedDirs(targetDir)) {
          throw StateError('目标目录超出白名单范围');
        }
        final provider =
            await facade.resolveReadyProvider(args['provider']?.toString());
        final name = remotePath.split('/').where((s) => s.isNotEmpty).last;
        final task = facade.downloadManager.add(
          provider,
          remotePath,
          targetDir,
          name,
        );
        return {
          'status': 'queued',
          'task_id': task.id,
          'provider': provider.id,
          'remote_path': remotePath,
          'local_dir': targetDir,
          'planned_local_path': task.localPath,
          'note': '请使用 get_transfer 查询进度，待 status=done 后再读取 local_path',
        };

      case 'control_transfer':
        final taskId = args['task_id'].toString().trim();
        final action = args['action'].toString().trim();
        final dl = facade.downloadManager.findById(taskId);
        if (dl != null) {
          switch (action) {
            case 'pause':
              facade.downloadManager.pause(taskId);
            case 'resume':
              facade.downloadManager.resume(taskId);
            case 'retry':
              facade.downloadManager.retry(taskId);
            case 'cancel':
              facade.downloadManager.cancel(taskId);
          }
          return {'status': 'ok', 'task': dl.toPublicJson()};
        }
        final ul = facade.uploadManager.findById(taskId);
        if (ul != null) {
          switch (action) {
            case 'pause':
              facade.uploadManager.pause(taskId);
            case 'resume':
              facade.uploadManager.resume(taskId);
            case 'retry':
              facade.uploadManager.retry(taskId);
            case 'cancel':
              facade.uploadManager.cancel(taskId);
          }
          return {'status': 'ok', 'task': ul.toPublicJson()};
        }
        throw StateError('未找到任务: $taskId');

      case 'start_upload':
        final localPath = args['local_path'].toString().trim();
        if (!_isPathWithinAllowedDirs(localPath)) {
          throw StateError('上传源文件超出白名单范围');
        }
        if (!File(localPath).existsSync()) {
          throw StateError('本机文件不存在');
        }
        final remoteDir =
            _normalizeCloudPath(args['remote_dir']?.toString() ?? '/');
        final provider =
            await facade.resolveReadyProvider(args['provider']?.toString());
        final task = facade.uploadManager.add(provider, localPath, remoteDir);
        return {
          'status': 'queued',
          'task_id': task.id,
          'provider': provider.id,
          'local_path': localPath,
          'remote_dir': remoteDir,
        };

      case 'create_folder':
        final parentPath =
            _normalizeCloudPath(args['parent_path']?.toString() ?? '/');
        final name = args['name'].toString().trim();
        final provider =
            await facade.resolveReadyProvider(args['provider']?.toString());
        final folder = await provider.createFolder(parentPath, name);
        return {
          'status': 'created',
          'provider': provider.id,
          'folder': _cloudFileToPublicJson(folder),
        };

      case 'rename_item':
        final path = _normalizeCloudPath(args['path'].toString());
        final newName = args['new_name'].toString().trim();
        final provider =
            await facade.resolveReadyProvider(args['provider']?.toString());
        await provider.rename(path, newName);
        return {
          'status': 'renamed',
          'provider': provider.id,
          'path': path,
          'new_name': newName,
        };

      case 'move_item':
        final fromPath = _normalizeCloudPath(args['from_path'].toString());
        final toDir = _normalizeCloudPath(args['to_dir'].toString());
        final provider =
            await facade.resolveReadyProvider(args['provider']?.toString());
        await provider.move(fromPath, toDir);
        return {
          'status': 'moved',
          'provider': provider.id,
          'from_path': fromPath,
          'to_dir': toDir,
        };

      default:
        throw StateError('不支持的写工具: $toolName');
    }
  }

  // ==================== 路径安全校验与格式化 ====================

  /// 严格校验目标本地路径是否在白名单目录内（防止 `..` 路径穿越与前缀伪造）。
  bool _isPathWithinAllowedDirs(String candidatePath) {
    final allowed = facade.allowedLocalDirs;
    if (allowed.isEmpty) return false;

    final normalizedCandidate = _normalizeLocalPath(candidatePath);
    if (normalizedCandidate == null) return false;

    for (final rawDir in allowed) {
      final normalizedDir = _normalizeLocalPath(rawDir);
      if (normalizedDir == null) continue;
      if (normalizedCandidate == normalizedDir) return true;
      final prefix = normalizedDir.endsWith(Platform.pathSeparator)
          ? normalizedDir
          : '$normalizedDir${Platform.pathSeparator}';
      if (normalizedCandidate.startsWith(prefix)) return true;
    }
    return false;
  }

  String? _normalizeLocalPath(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      // 解析 .. 和 . 片段
      var abs = File(trimmed).absolute.path;
      // 处理符号链接的父目录（若存在）
      final entity = FileSystemEntity.typeSync(abs);
      if (entity != FileSystemEntityType.notFound) {
        abs = File(abs).resolveSymbolicLinksSync();
      }
      // 规范化分隔符与 .. 段
      final canonical = _canonicalizePathSegments(abs);
      return Platform.isWindows ? canonical.toLowerCase() : canonical;
    } catch (_) {
      return null;
    }
  }

  static String _canonicalizePathSegments(String path) {
    final isUnc = Platform.isWindows && path.startsWith(r'\\');
    final normalized = path.replaceAll('/', Platform.pathSeparator);
    final parts = normalized.split(Platform.pathSeparator);
    final stack = <String>[];
    String rootPrefix = '';

    var startIdx = 0;
    if (isUnc) {
      rootPrefix = r'\\';
      while (startIdx < parts.length && parts[startIdx].isEmpty) {
        startIdx++;
      }
    } else if (Platform.isWindows &&
        parts.isNotEmpty &&
        RegExp(r'^[a-zA-Z]:$').hasMatch(parts[0])) {
      rootPrefix = '${parts[0]}${Platform.pathSeparator}';
      startIdx = 1;
    } else if (normalized.startsWith('/')) {
      rootPrefix = '/';
      startIdx = 1;
    }

    for (var i = startIdx; i < parts.length; i++) {
      final seg = parts[i];
      if (seg.isEmpty || seg == '.') continue;
      if (seg == '..') {
        if (stack.isNotEmpty) stack.removeLast();
        continue;
      }
      stack.add(seg);
    }

    if (stack.isEmpty) {
      return rootPrefix.isEmpty ? Platform.pathSeparator : rootPrefix;
    }
    return '$rootPrefix${stack.join(Platform.pathSeparator)}';
  }

  static String _normalizeCloudPath(String raw) {
    final trimmed = raw.trim().replaceAll('\\', '/');
    if (trimmed.isEmpty || trimmed == '/') return '/';
    final withLeading = trimmed.startsWith('/') ? trimmed : '/$trimmed';
    final collapsed = withLeading.replaceAll(RegExp(r'/+'), '/');
    return collapsed.length > 1 && collapsed.endsWith('/')
        ? collapsed.substring(0, collapsed.length - 1)
        : collapsed;
  }

  static Map<String, dynamic> _cloudFileToPublicJson(CloudFile f) => {
        'name': f.name,
        'path': f.path,
        'is_dir': f.isDir,
        'size': f.size,
        'size_text': f.sizeText,
        'modified_at': (f.serverModified ?? f.modified)?.toIso8601String(),
      };

  static Map<String, dynamic> _toolSuccess(Map<String, dynamic> data) => {
        'content': [
          {
            'type': 'text',
            'text': const JsonEncoder.withIndent('  ').convert(data),
          },
        ],
        'structuredContent': data,
        'isError': false,
      };

  static Map<String, dynamic> _toolError(String message) => {
        'content': [
          {'type': 'text', 'text': message},
        ],
        'isError': true,
      };
}
