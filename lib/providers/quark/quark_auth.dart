/// 夸克网盘认证实现。
///
/// 登录方式：官方登录网页（WebView）→ 提取 cookie（核心为 __puus/__uid）。
/// 本类负责 cookie 的保存/恢复，供文件 API 使用。
library;

import 'dart:async';
import 'dart:convert';

import '../../core/providers/auth_provider.dart';
import '../../core/storage/token_store.dart';
import '../baidu_client/cookie_jar.dart';
import 'quark_config.dart';

class QuarkAuthProvider implements AuthProvider {
  final TokenStore _store;
  final CookieJar cookieJar;

  QuarkAuthProvider({TokenStore? store})
      : _store = store ?? TokenStore(),
        cookieJar = CookieJar();

  @override
  String get providerId => 'quark';

  /// 夸克通过 WebView 登录，不走本接口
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
    if (map == null) return false;
    return _hasSessionKey(map);
  }

  @override
  Future<bool> restoreSession() => restoreCookies();

  /// 登录态以 cookie 串为凭据；若内存 CookieJar 尚未载入则自动恢复。
  @override
  Future<String?> getAccessToken() async {
    if (cookieJar.get('__puus') != null || cookieJar.get('__uid') != null) {
      return 'quark-logged-in';
    }
    final ok = await restoreCookies();
    return ok ? 'quark-logged-in' : null;
  }

  /// 加载本地保存的 cookie 到 jar
  Future<bool> restoreCookies() async {
    final map = await _readCookieMap();
    if (map == null || !_hasSessionKey(map)) return false;
    cookieJar.clear();
    cookieJar.loadMap(map);
    return true;
  }

  Future<Map<String, String>?> _readCookieMap() async {
    final raw = await _store.read(QuarkConfig.storeKey);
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

  bool _hasSessionKey(Map<String, String> map) {
    final puus = map['__puus'];
    final uid = map['__uid'];
    return (puus != null && puus.isNotEmpty) || (uid != null && uid.isNotEmpty);
  }

  /// 保存 WebView 提取的 cookie（供登录页调用）
  Future<void> saveCookies(Map<String, String> cookies) async {
    await _store.save(QuarkConfig.storeKey, jsonEncode(cookies));
    cookieJar.clear();
    cookieJar.loadMap(cookies);
  }

  @override
  Future<void> logout() async {
    cookieJar.clear();
    await _store.clear(QuarkConfig.storeKey);
  }
}
