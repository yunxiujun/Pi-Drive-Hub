/// MCP（Model Context Protocol）数据模型：权限作用域、令牌记录、写操作审批队列。
///
/// 遵循《新项目的 MCP 接入规范（2026-12-17）》：
/// - 不同客户端使用不同独立 Key，服务端仅持久化 SHA-256 摘要，不存明文；
/// - 默认仅授权只读模块，写操作默认「需确认」且有 15 分钟有效期；
/// - 默认不提供云端删除、任意命令或越权访问能力。
library;

/// 写操作模块的授权级别。
enum McpWriteAccess {
  /// 未授权：tools/list 不展示，tools/call 拒绝
  none,

  /// 写入需确认：调用时先生成预览并进入待审批队列，用户界面确认后才执行
  confirmRequired,

  /// 允许直接执行：仅当用户在界面显式授权后，跳过人工确认直接执行
  allowDirect,
}

/// 权限展示徽章条目（用于令牌卡片直观显示各模块权限）。
class McpScopeBadge {
  final String module;
  final String level;
  final bool isWritable;

  const McpScopeBadge({
    required this.module,
    required this.level,
    required this.isWritable,
  });
}

/// 单个客户端令牌的细粒度权限集。
class McpTokenScopes {
  /// 只读浏览：查已连接网盘状态、列目录、搜索、查传输队列与落盘路径
  final bool browseReadOnly;

  /// 下载到本地（到允许的本地目录）
  final McpWriteAccess download;

  /// 上传本地文件到网盘 & 新建云端文件夹
  final McpWriteAccess upload;

  /// 云端整理（重命名、移动；始终不包含删除）
  final McpWriteAccess manage;

  const McpTokenScopes({
    this.browseReadOnly = true,
    this.download = McpWriteAccess.none,
    this.upload = McpWriteAccess.none,
    this.manage = McpWriteAccess.none,
  });

  /// 默认最小权限：仅只读。
  static const McpTokenScopes defaultReadOnly = McpTokenScopes(
    browseReadOnly: true,
    download: McpWriteAccess.none,
    upload: McpWriteAccess.none,
    manage: McpWriteAccess.none,
  );

  McpTokenScopes copyWith({
    bool? browseReadOnly,
    McpWriteAccess? download,
    McpWriteAccess? upload,
    McpWriteAccess? manage,
  }) {
    return McpTokenScopes(
      browseReadOnly: browseReadOnly ?? this.browseReadOnly,
      download: download ?? this.download,
      upload: upload ?? this.upload,
      manage: manage ?? this.manage,
    );
  }

  /// 生成用于界面与 AI 接入说明的可读权限清单。
  List<String> describeLines() {
    final lines = <String>[];
    if (browseReadOnly) {
      lines.add('网盘状态 / 目录浏览 / 搜索 / 传输查询：只读');
    } else {
      lines.add('网盘状态 / 目录浏览 / 搜索 / 传输查询：未授权');
    }
    lines.add('下载到本地：${_accessLabel(download)}');
    lines.add('上传与新建文件夹：${_accessLabel(upload)}');
    lines.add('重命名与移动（不含删除）：${_accessLabel(manage)}');
    return lines;
  }

  /// 生成用于卡片展示的模块权限徽章列表。
  List<McpScopeBadge> describeBadges() {
    final badges = <McpScopeBadge>[];
    if (browseReadOnly) {
      badges.add(const McpScopeBadge(
        module: '网盘浏览',
        level: '只读',
        isWritable: false,
      ));
    }
    if (download == McpWriteAccess.confirmRequired) {
      badges.add(const McpScopeBadge(
        module: '下载文件',
        level: '需确认',
        isWritable: true,
      ));
    } else if (download == McpWriteAccess.allowDirect) {
      badges.add(const McpScopeBadge(
        module: '下载文件',
        level: '可写',
        isWritable: true,
      ));
    }
    if (upload == McpWriteAccess.confirmRequired) {
      badges.add(const McpScopeBadge(
        module: '上传新建',
        level: '需确认',
        isWritable: true,
      ));
    } else if (upload == McpWriteAccess.allowDirect) {
      badges.add(const McpScopeBadge(
        module: '上传新建',
        level: '可写',
        isWritable: true,
      ));
    }
    if (manage == McpWriteAccess.confirmRequired) {
      badges.add(const McpScopeBadge(
        module: '整理移动',
        level: '需确认',
        isWritable: true,
      ));
    } else if (manage == McpWriteAccess.allowDirect) {
      badges.add(const McpScopeBadge(
        module: '整理移动',
        level: '可写',
        isWritable: true,
      ));
    }
    return badges;
  }

  String summaryTag() {
    final parts = <String>[];
    if (browseReadOnly) parts.add('只读');
    if (download == McpWriteAccess.confirmRequired) {
      parts.add('下载需确认');
    } else if (download == McpWriteAccess.allowDirect) {
      parts.add('自动下载');
    }
    if (upload == McpWriteAccess.confirmRequired) {
      parts.add('上传需确认');
    } else if (upload == McpWriteAccess.allowDirect) {
      parts.add('自动上传');
    }
    if (manage == McpWriteAccess.confirmRequired) {
      parts.add('整理需确认');
    } else if (manage == McpWriteAccess.allowDirect) {
      parts.add('自动整理');
    }
    return parts.isEmpty ? '无权限' : parts.join(' · ');
  }

  static String _accessLabel(McpWriteAccess access) {
    switch (access) {
      case McpWriteAccess.none:
        return '未授权';
      case McpWriteAccess.confirmRequired:
        return '写入需界面确认';
      case McpWriteAccess.allowDirect:
        return '允许直接执行（已显式授权）';
    }
  }

  Map<String, dynamic> toJson() => {
        'browseReadOnly': browseReadOnly,
        'download': download.name,
        'upload': upload.name,
        'manage': manage.name,
      };

  factory McpTokenScopes.fromJson(Map<String, dynamic> json) {
    McpWriteAccess parseAccess(Object? v) {
      final s = v?.toString();
      return McpWriteAccess.values.firstWhere(
        (e) => e.name == s,
        orElse: () => McpWriteAccess.none,
      );
    }

    return McpTokenScopes(
      browseReadOnly: json['browseReadOnly'] != false,
      download: parseAccess(json['download']),
      upload: parseAccess(json['upload']),
      manage: parseAccess(json['manage']),
    );
  }
}

/// 已签发的客户端令牌元数据（JSON 中不包含明文 Key，明文密文单独由本机 DPAPI 加密保存）。
class McpClientToken {
  final String id;
  final String clientName;
  final String keyPrefix;
  final String keyHash;
  final McpTokenScopes scopes;
  final bool hasStoredSecret;
  final DateTime createdAt;
  final DateTime? lastUsedAt;
  final DateTime? revokedAt;

  const McpClientToken({
    required this.id,
    required this.clientName,
    required this.keyPrefix,
    required this.keyHash,
    required this.scopes,
    this.hasStoredSecret = false,
    required this.createdAt,
    this.lastUsedAt,
    this.revokedAt,
  });

  bool get isRevoked => revokedAt != null;
  bool get isActive => !isRevoked;

  McpClientToken copyWith({
    String? clientName,
    String? keyPrefix,
    String? keyHash,
    McpTokenScopes? scopes,
    bool? hasStoredSecret,
    DateTime? lastUsedAt,
    DateTime? revokedAt,
  }) {
    return McpClientToken(
      id: id,
      clientName: clientName ?? this.clientName,
      keyPrefix: keyPrefix ?? this.keyPrefix,
      keyHash: keyHash ?? this.keyHash,
      scopes: scopes ?? this.scopes,
      hasStoredSecret: hasStoredSecret ?? this.hasStoredSecret,
      createdAt: createdAt,
      lastUsedAt: lastUsedAt ?? this.lastUsedAt,
      revokedAt: revokedAt ?? this.revokedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'clientName': clientName,
        'keyPrefix': keyPrefix,
        'keyHash': keyHash,
        'scopes': scopes.toJson(),
        'hasStoredSecret': hasStoredSecret,
        'createdAt': createdAt.toIso8601String(),
        'lastUsedAt': lastUsedAt?.toIso8601String(),
        'revokedAt': revokedAt?.toIso8601String(),
      };

  factory McpClientToken.fromJson(Map<String, dynamic> json) {
    return McpClientToken(
      id: json['id']?.toString() ?? '',
      clientName: json['clientName']?.toString() ?? '未命名客户端',
      keyPrefix: json['keyPrefix']?.toString() ?? '',
      keyHash: json['keyHash']?.toString() ?? '',
      scopes: McpTokenScopes.fromJson(
        (json['scopes'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      hasStoredSecret: json['hasStoredSecret'] == true,
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.now(),
      lastUsedAt: json['lastUsedAt'] != null
          ? DateTime.tryParse(json['lastUsedAt'].toString())
          : null,
      revokedAt: json['revokedAt'] != null
          ? DateTime.tryParse(json['revokedAt'].toString())
          : null,
    );
  }
}

enum McpApprovalStatus {
  pending,
  executed,
  rejected,
  expired,
  revoked,
  failed,
}

/// 待用户确认的 MCP 写操作申请（仅存内存，有效期 15 分钟，服务重启后失效）。
class McpApprovalRequest {
  final String id;
  final String tokenId;
  final String clientName;
  final String toolName;
  final Map<String, dynamic> arguments;
  final String summary;
  final Map<String, dynamic> preview;
  final DateTime createdAt;
  final DateTime expiresAt;

  McpApprovalStatus status;
  String? resultMessage;
  Map<String, dynamic>? resultData;

  McpApprovalRequest({
    required this.id,
    required this.tokenId,
    required this.clientName,
    required this.toolName,
    required this.arguments,
    required this.summary,
    required this.preview,
    required this.createdAt,
    required this.expiresAt,
    this.status = McpApprovalStatus.pending,
    this.resultMessage,
    this.resultData,
  });

  bool get isExpiredNow =>
      status == McpApprovalStatus.pending && DateTime.now().isAfter(expiresAt);

  Duration get remainingTime {
    final diff = expiresAt.difference(DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  Map<String, dynamic> toPublicJson() => {
        'approval_id': id,
        'client_name': clientName,
        'tool': toolName,
        'summary': summary,
        'preview': preview,
        'status': isExpiredNow ? McpApprovalStatus.expired.name : status.name,
        'created_at': createdAt.toIso8601String(),
        'expires_at': expiresAt.toIso8601String(),
        if (resultMessage != null) 'result_message': resultMessage,
        if (resultData != null) 'result': resultData,
      };
}
