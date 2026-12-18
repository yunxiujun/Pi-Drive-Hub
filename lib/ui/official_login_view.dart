/// 官方登录网页内嵌视图（WebView2）。
///
/// 加载网盘官方登录页，用户扫码/验证码登录由官方页面处理。
/// 轮询目标域名 cookie，检测到登录成功标志（如 BDUSS / __puus）后回调并加密保存。
/// 在隔离运行模式（--data-dir）下使用独立的 WebView2 用户数据目录，不污染原版。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../core/i18n/strings.dart';
import '../core/storage/app_settings_store.dart';
import '../core/storage/token_store.dart';

class OfficialLoginView extends StatefulWidget {
  final String loginUrl;
  final String successCookie;
  final String storeKey;
  final String providerDisplayName;
  final Future<void> Function(Map<String, String> cookies) onLoginSuccess;

  const OfficialLoginView({
    super.key,
    required this.loginUrl,
    required this.successCookie,
    required this.storeKey,
    required this.providerDisplayName,
    required this.onLoginSuccess,
  });

  @override
  State<OfficialLoginView> createState() => _OfficialLoginViewState();
}

class _OfficialLoginViewState extends State<OfficialLoginView> {
  InAppWebViewController? _controller;
  WebViewEnvironment? _webViewEnvironment;
  Timer? _cookieTimer;
  bool _loggedIn = false;
  bool _envReady = false;
  double _loadProgress = 0;

  @override
  void initState() {
    super.initState();
    _prepareEnvironment();
    _cookieTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _checkCookies();
    });
  }

  Future<void> _prepareEnvironment() async {
    try {
      final isolatedDir = await AppRuntimeContext.resolveWebViewUserDataDir();
      if (isolatedDir != null) {
        _webViewEnvironment = await WebViewEnvironment.create(
          settings: WebViewEnvironmentSettings(
            userDataFolder: isolatedDir.path,
          ),
        );
      }
    } catch (_) {
      _webViewEnvironment = null;
    }
    if (mounted) {
      setState(() => _envReady = true);
    }
  }

  @override
  void dispose() {
    _cookieTimer?.cancel();
    _cookieTimer = null;
    _controller = null;
    final env = _webViewEnvironment;
    _webViewEnvironment = null;
    if (env != null) {
      unawaited(env.dispose());
    }
    super.dispose();
  }

  Future<void> _checkCookies() async {
    if (_loggedIn || !mounted) return;
    final controller = _controller;
    if (controller == null) return;

    try {
      final url = Uri.parse(widget.loginUrl);
      final cookieMgr = CookieManager.instance(
        webViewEnvironment: _webViewEnvironment,
      );
      final cookies = await cookieMgr.getCookies(
        url: WebUri('${url.scheme}://${url.host}/'),
        webViewController: controller,
      );

      String? successValue;
      for (final c in cookies) {
        if (c.name == widget.successCookie && c.value.isNotEmpty) {
          successValue = c.value;
          break;
        }
      }
      if (successValue == null) return;

      _loggedIn = true;
      _cookieTimer?.cancel();
      final cookieMap = <String, String>{};
      for (final c in cookies) {
        cookieMap[c.name] = c.value;
      }
      final hostCookies = await cookieMgr.getCookies(
        url: WebUri('https://${url.host}/'),
        webViewController: controller,
      );
      for (final c in hostCookies) {
        cookieMap[c.name] = c.value;
      }
      if (!cookieMap.containsKey(widget.successCookie)) {
        cookieMap[widget.successCookie] = successValue;
      }

      await widget.onLoginSuccess(cookieMap);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (_) {
      // 忽略页面关闭瞬间产生的通道竞态异常
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.providerDisplayName} · ${AppStrings.webLoginTitle}'),
        bottom: _loadProgress > 0 && _loadProgress < 1
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(value: _loadProgress, minHeight: 2),
              )
            : null,
        actions: [
          IconButton(
            tooltip: '重新加载登录页',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () {
              _controller?.loadUrl(
                urlRequest: URLRequest(url: WebUri(widget.loginUrl)),
              );
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: !_envReady
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: cs.primary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text('正在准备登录视图…', style: TextStyle(color: cs.onSurfaceVariant)),
                ],
              ),
            )
          : InAppWebView(
              webViewEnvironment: _webViewEnvironment,
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                domStorageEnabled: true,
                supportMultipleWindows: true,
                useShouldOverrideUrlLoading: false,
                allowFileAccess: true,
              ),
              onProgressChanged: (_, progress) {
                if (mounted) {
                  setState(() => _loadProgress = progress / 100.0);
                }
              },
              onWebViewCreated: (controller) async {
                _controller = controller;
                try {
                  final url = Uri.parse(widget.loginUrl);
                  // 仅清除当前登录目标域名的 WebView Cookie，避免影响其他网盘与本地加密存储
                  final cookieMgr = CookieManager.instance(
                    webViewEnvironment: _webViewEnvironment,
                  );
                  await cookieMgr.deleteCookies(
                    url: WebUri('${url.scheme}://${url.host}/'),
                    webViewController: controller,
                  );
                } catch (_) {}
                await controller.loadUrl(
                  urlRequest: URLRequest(url: WebUri(widget.loginUrl)),
                );
              },
            ),
    );
  }
}

/// 打开官方登录网页并在登录成功后保存凭据。
///
/// 注意：flutter_inappwebview_windows 是原生 HWND platform view，
/// 必须用整页路由承载。
Future<bool> loginWithOfficialWebView(
  BuildContext context, {
  required String loginUrl,
  required String successCookie,
  required String storeKey,
  required String providerDisplayName,
}) async {
  final result = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (ctx) => OfficialLoginView(
        loginUrl: loginUrl,
        successCookie: successCookie,
        storeKey: storeKey,
        providerDisplayName: providerDisplayName,
        onLoginSuccess: (cookies) async {
          final store = TokenStore();
          await store.save(storeKey, jsonEncode(cookies));
        },
      ),
    ),
  );
  return result ?? false;
}
