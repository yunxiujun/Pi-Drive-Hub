/// 百度网盘客户端协议认证实现。
///
/// 登录方式：官方登录网页（WebView）→ 提取 BDUSS cookie 保存。
/// 本类负责 cookie 的保存/恢复，供文件 API 使用。
library;

import 'dart:async';
import 'dart:convert';

import '../../core/providers/auth_provider.dart';
import '../../core/storage/token_store.dart';
import 'cookie_jar.dart';

class BaiduClientAuthProvider implements AuthProvider {
  final TokenStore _store;
  final CookieJar cookieJar;

  BaiduClientAuthProvider({TokenStore? store})
      : _store = store ?? TokenStore(),
        cookieJar = CookieJar();

  @override
  String get providerId => 'baidu_client';

  /// 客户端协议通过 WebView 登录，不走本接口
  @override
  Future<AuthSession> startLogin() async {
    return const AuthSession.failed('请使用官方登录网页登录');
  }

  @override
  Stream<AuthSession> get updates => const Stream<AuthSession>.empty();

  @override
  Future<void> cancelLogin() async {}

  @override
  Future<bool> hasSavedCredentials() async {
    final map = await _readCookieMap();
    final bduss = map?['BDUSS'];
    return bduss != null && bduss.isNotEmpty;
  }

  @override
  Future<bool> restoreSession() => restoreCookies();

  /// 客户端协议以 BDUSS 为会话标识；若内存 CookieJar 为空则自动恢复。
  @override
  Future<String?> getAccessToken() async {
    final cached = cookieJar.get('BDUSS');
    if (cached != null && cached.isNotEmpty) return cached;
    final ok = await restoreCookies();
    if (!ok) return null;
    return cookieJar.get('BDUSS');
  }

  /// 加载本地保存的 cookie 到 jar（冷启动或 WebView 登录成功后调用）
  Future<bool> restoreCookies() async {
    final map = await _readCookieMap();
    if (map == null) return false;
    final bduss = map['BDUSS'];
    if (bduss == null || bduss.isEmpty) return false;
    cookieJar.clear();
    cookieJar.loadMap(map);
    return true;
  }

  Future<Map<String, String>?> _readCookieMap() async {
    final raw = await _store.read('baidu_client');
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final out = <String, String>{};
      decoded.forEach((key, value) {
        if (key != null && value != null) {
          out[key.toString()] = value.toString();
        }
      });
      return out;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> logout() async {
    cookieJar.clear();
    await _store.clear('baidu_client');
  }
}
