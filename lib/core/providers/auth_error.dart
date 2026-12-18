/// 认证与网络错误脱敏分类器。
///
/// 明确区分「凭据失效（需要重登）」与「网络/超时故障（保留凭据并允许重试）」，
/// 并且确保输出给界面或日志的提示中绝不包含 Cookie、令牌或临时直链。
library;

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../providers/baidu_client/baidu_client_api.dart';
import '../../providers/pan123/pan123_api.dart';
import '../../providers/quark/quark_api.dart';

enum AuthErrorKind {
  /// 凭据缺失、过期或服务端拒绝认证（明确需要重新登录）
  unauthorized,

  /// 网络断开、DNS 失败、连接超时或握手失败（保留凭据，允许重试）
  network,

  /// 服务端暂时不可用或其他非认证错误（保留凭据，允许重试）
  server,
}

class ClassifiedError {
  final AuthErrorKind kind;
  final String code;
  final String userMessage;

  const ClassifiedError({
    required this.kind,
    required this.code,
    required this.userMessage,
  });

  bool get isUnauthorized => kind == AuthErrorKind.unauthorized;
  bool get isRetryable => !isUnauthorized;
}

/// 脱敏文本：清除潜在的 URL 查询串、Cookie 键值和长令牌。
String sanitizeErrorText(Object error) {
  var text = error.toString();
  // 移除 URL 中的 query 参数（可能含签名/直链凭证）
  text = text.replaceAll(RegExp(r'https?://[^\s)\]]+'), '[redacted-url]');
  // 移除常见敏感键值
  text = text.replaceAll(
    RegExp(
      r'(BDUSS|STOKEN|__puus|__uid|Cookie|Authorization|Bearer|token|secret)\s*[:=]\s*[^\s,;]+',
      caseSensitive: false,
    ),
    r'$1=[redacted]',
  );
  if (text.length > 220) {
    text = '${text.substring(0, 220)}…';
  }
  return text;
}

/// 判定任意异常的错误类别（区分认证失效与网络故障）。
ClassifiedError classifyAuthError(Object error) {
  if (error is TimeoutException) {
    return const ClassifiedError(
      kind: AuthErrorKind.network,
      code: 'timeout',
      userMessage: '连接超时，已保留本地登录状态，请检查网络后重试。',
    );
  }
  if (error is SocketException) {
    return const ClassifiedError(
      kind: AuthErrorKind.network,
      code: 'socket_error',
      userMessage: '网络不可达，已保留本地登录状态，联网后可点击重试。',
    );
  }
  if (error is HandshakeException || error is TlsException) {
    return const ClassifiedError(
      kind: AuthErrorKind.network,
      code: 'tls_error',
      userMessage: '安全连接握手失败，已保留本地登录状态，请检查代理或网络后重试。',
    );
  }
  if (error is http.ClientException) {
    return const ClassifiedError(
      kind: AuthErrorKind.network,
      code: 'http_client_error',
      userMessage: '网络请求中断，已保留本地登录状态，请稍后重试。',
    );
  }
  if (error is BaiduClientApiException) {
    final errno = error.errno;
    // 百度常见未登录/会话失效码：-6(未登录), 111(token失效), 401/403
    if (errno == -6 || errno == 111 || errno == 401 || errno == 403) {
      return ClassifiedError(
        kind: AuthErrorKind.unauthorized,
        code: 'baidu_auth_$errno',
        userMessage: '百度网盘会话已失效（错误码 $errno），请重新登录。',
      );
    }
    if (errno >= 500 && errno < 600) {
      return ClassifiedError(
        kind: AuthErrorKind.server,
        code: 'baidu_http_$errno',
        userMessage: '百度网盘服务暂时异常（HTTP $errno），已保留登录状态，请稍后重试。',
      );
    }
    final msg = error.message.toLowerCase();
    if (msg.contains('login') || msg.contains('登录') || msg.contains('过期')) {
      return ClassifiedError(
        kind: AuthErrorKind.unauthorized,
        code: 'baidu_auth_$errno',
        userMessage: '百度网盘登录态已过期，请重新登录。',
      );
    }
    return ClassifiedError(
      kind: AuthErrorKind.server,
      code: 'baidu_err_$errno',
      userMessage: '百度网盘请求失败（错误码 $errno），已保留登录状态，请重试。',
    );
  }
  if (error is QuarkApiException) {
    final code = error.code;
    final msg = error.message.toLowerCase();
    // 夸克登录失效：HTTP 401/403、常见会话码或获取用户信息为空
    if (code == 401 ||
        code == 403 ||
        code == 31001 ||
        code == 31002 ||
        msg.contains('登录') ||
        msg.contains('login') ||
        msg.contains('auth') ||
        msg.contains('获取用户信息失败')) {
      return ClassifiedError(
        kind: AuthErrorKind.unauthorized,
        code: 'quark_auth_$code',
        userMessage: '夸克网盘会话已失效（状态码 $code），请重新扫码登录。',
      );
    }
    if (code >= 500 && code < 600) {
      return ClassifiedError(
        kind: AuthErrorKind.server,
        code: 'quark_http_$code',
        userMessage: '夸克网盘服务暂时繁忙（HTTP $code），已保留登录状态，请重试。',
      );
    }
    return ClassifiedError(
      kind: AuthErrorKind.server,
      code: 'quark_err_$code',
      userMessage: '夸克网盘验证失败（状态码 $code），已保留登录状态，请重试。',
    );
  }
  if (error is Pan123ApiException) {
    final code = error.code;
    if (code == 401 || code == 403) {
      return ClassifiedError(
        kind: AuthErrorKind.unauthorized,
        code: 'pan123_auth_$code',
        userMessage: '123云盘登录已过期（状态码 $code），请重新输入账号密码登录。',
      );
    }
    return ClassifiedError(
      kind: AuthErrorKind.server,
      code: 'pan123_err_$code',
      userMessage: '123云盘请求异常（状态码 $code），已保留登录状态，请重试。',
    );
  }

  final raw = error.toString().toLowerCase();
  if (raw.contains('socket') ||
      raw.contains('timeout') ||
      raw.contains('timed out') ||
      raw.contains('connection') ||
      raw.contains('network')) {
    return const ClassifiedError(
      kind: AuthErrorKind.network,
      code: 'network_unknown',
      userMessage: '网络连接异常，已保留本地登录状态，请检查网络后重试。',
    );
  }
  return const ClassifiedError(
    kind: AuthErrorKind.server,
    code: 'unknown_error',
    userMessage: '验证账号状态时遇到临时异常，已保留本地登录状态，请重试。',
  );
}
