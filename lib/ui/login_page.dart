/// 精致桌面登录页：
/// - 直观三网盘横向通道切换，清晰标示哪些网盘已保存本地会话；
/// - 兼容旧版：选中有本地凭据的网盘可直接一键恢复，也支持打开官方登录页重登；
/// - 遇到会话过期或网络故障时展示脱敏提示，无营销废话。
library;

import 'package:flutter/material.dart';

import '../core/i18n/strings.dart';
import '../core/providers/cloud_provider.dart';
import '../core/state/app_state.dart';
import '../providers/baidu_client/baidu_client_auth.dart';
import '../providers/pan123/pan123_auth.dart';
import '../providers/quark/quark_auth.dart';
import '../providers/quark/quark_config.dart';
import 'official_login_view.dart';
import 'pi_logo.dart';
import 'theme/app_theme.dart';
import 'widgets/refined_widgets.dart';

class LoginPage extends StatefulWidget {
  final AppState appState;

  /// 若嵌在主工作台右侧作为「未登录网盘引导卡」，可传入指定预选网盘与紧凑标志。
  final String? initialProviderId;
  final bool embedded;

  const LoginPage({
    super.key,
    required this.appState,
    this.initialProviderId,
    this.embedded = false,
  });

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  CloudProvider? _selected;
  bool _busy = false;
  String? _inlineError;

  final _pan123UserCtrl = TextEditingController();
  final _pan123PwdCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _pickInitialProvider();
  }

  @override
  void didUpdateWidget(covariant LoginPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialProviderId != null &&
        widget.initialProviderId != oldWidget.initialProviderId) {
      _pickInitialProvider();
    }
  }

  void _pickInitialProvider() {
    final providers = widget.appState.providers;
    if (providers.isEmpty) return;

    final preferredId = widget.initialProviderId ??
        widget.appState.pendingRestoreProviderId ??
        widget.appState.settings.lastProviderId;
    if (preferredId != null) {
      for (final p in providers) {
        if (p.id == preferredId) {
          _selected = p;
          return;
        }
      }
    }
    // 若本地有夸克已存凭据，优先预选夸克
    for (final p in providers) {
      if (widget.appState.savedProviderIds.contains(p.id)) {
        _selected = p;
        return;
      }
    }
    _selected = providers.first;
  }

  @override
  void dispose() {
    _pan123UserCtrl.dispose();
    _pan123PwdCtrl.dispose();
    super.dispose();
  }

  /// 一键恢复当前选中网盘的本地已保存会话（无需重新扫码）
  Future<void> _tryRestoreSaved() async {
    final provider = _selected;
    if (provider == null || _busy) return;
    setState(() {
      _busy = true;
      _inlineError = null;
    });

    final res = await widget.appState.connectProvider(
      provider.id,
      forceRefresh: true,
    );
    if (!mounted) return;
    setState(() => _busy = false);

    if (res.ok) {
      _showSnack('${provider.displayName} 已恢复登录');
    } else {
      setState(() {
        _inlineError = res.error?.userMessage ?? '未能恢复本地会话，请重新登录。';
      });
    }
  }

  /// 打开官方登录网页（百度 / 夸克）
  Future<void> _startOfficialWebLogin() async {
    final provider = _selected;
    if (provider == null || _busy) return;
    setState(() {
      _busy = true;
      _inlineError = null;
    });

    final String loginUrl;
    final String successCookie;
    final String storeKey;
    if (provider.id == 'quark') {
      loginUrl = QuarkConfig.loginUrl;
      successCookie = '__puus';
      storeKey = QuarkConfig.storeKey;
    } else {
      loginUrl = 'https://passport.baidu.com/v2/?login&tpl=netdisk';
      successCookie = 'BDUSS';
      storeKey = 'baidu_client';
    }

    final ok = await loginWithOfficialWebView(
      context,
      loginUrl: loginUrl,
      successCookie: successCookie,
      storeKey: storeKey,
      providerDisplayName: provider.displayName,
    );
    if (!mounted) return;

    if (!ok) {
      setState(() => _busy = false);
      return;
    }

    final auth = provider.auth;
    var restored = false;
    if (auth is BaiduClientAuthProvider) {
      restored = await auth.restoreCookies();
    } else if (auth is QuarkAuthProvider) {
      restored = await auth.restoreCookies();
    }

    if (!restored) {
      if (mounted) {
        setState(() {
          _busy = false;
          _inlineError = AppStrings.loginIncomplete;
        });
      }
      return;
    }

    final res = await widget.appState.connectProvider(
      provider.id,
      forceRefresh: true,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (res.ok) {
      _showSnack('${provider.displayName} ${AppStrings.loginSuccess}');
    } else {
      setState(() {
        _inlineError = res.error?.userMessage ?? AppStrings.loginIncomplete;
      });
    }
  }

  /// 123 云盘账号密码登录
  Future<void> _startPan123Login() async {
    final provider = _selected;
    final auth = provider?.auth as Pan123AuthProvider?;
    if (provider == null || auth == null || _busy) return;

    final username = _pan123UserCtrl.text.trim();
    final password = _pan123PwdCtrl.text;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _inlineError = AppStrings.enterAccount);
      return;
    }

    setState(() {
      _busy = true;
      _inlineError = null;
    });
    final err = await auth.loginWithPassword(username, password);
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _busy = false;
        _inlineError = err;
      });
      return;
    }

    final res = await widget.appState.connectProvider(
      provider.id,
      forceRefresh: true,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (res.ok) {
      _showSnack('${provider.displayName} ${AppStrings.loginSuccess}');
    } else {
      setState(() {
        _inlineError = res.error?.userMessage ?? AppStrings.loginIncomplete;
      });
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final providers = widget.appState.providers;
    final selected = _selected ?? (providers.isNotEmpty ? providers.first : null);
    final hasSaved = selected != null &&
        widget.appState.savedProviderIds.contains(selected.id);
    final bannerError = _inlineError ?? widget.appState.lastAuthError?.userMessage;

    final card = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: SectionCard(
        padding: const EdgeInsets.all(26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const PiLogo(size: 42),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.embedded && selected != null
                            ? '连接 ${selected.displayName}'
                            : AppStrings.appName,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          color: p.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.embedded
                            ? '登录凭证通过 Windows DPAPI 加密存放在本机'
                            : '多网盘桌面下载与本地 MCP 协作工作台',
                        style: TextStyle(fontSize: 12.5, color: p.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),

            // 网盘分段通道选择器
            if (!widget.embedded) ...[
              Text(
                '选择网盘通道',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: p.muted,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: p.surfaceSubtle,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: p.edge),
                ),
                child: Row(
                  children: [
                    for (final item in providers)
                      Expanded(
                        child: _ProviderSegment(
                          label: item.displayName.replaceAll('网盘', ''),
                          selected: selected?.id == item.id,
                          hasSaved:
                              widget.appState.savedProviderIds.contains(item.id),
                          reduceMotion: widget.appState.reduceMotion,
                          onTap: () => setState(() {
                            _selected = item;
                            _inlineError = null;
                          }),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
            ],

            if (bannerError != null && bannerError.isNotEmpty) ...[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: p.warnBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline_rounded, size: 17, color: p.warn),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        bannerError,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: p.ink,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            if (hasSaved) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: p.pale,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: p.accent.withValues(alpha: 0.25)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.verified_user_outlined,
                        size: 20, color: p.accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '检测到已保存的 ${selected.displayName} 会话',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: p.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '可直接恢复进入，无需重新扫码',
                            style: TextStyle(fontSize: 12, color: p.sub),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _busy ? null : _tryRestoreSaved,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(42),
                ),
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.login_rounded, size: 18),
                label: Text(_busy ? '正在恢复会话…' : '继续使用已保存账号'),
              ),
              const SizedBox(height: 10),
            ],

            // 各网盘专属登录表单或官方登录按钮
            if (selected != null &&
                (selected.id == 'baidu_client' || selected.id == 'quark')) ...[
              if (hasSaved)
                OutlinedButton.icon(
                  onPressed: _busy ? null : _startOfficialWebLogin,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(40),
                  ),
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                  label: Text('打开 ${selected.displayName} 官方登录页重新登录'),
                )
              else
                FilledButton.icon(
                  onPressed: _busy ? null : _startOfficialWebLogin,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(42),
                  ),
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.language_rounded, size: 18),
                  label: Text(
                    _busy
                        ? AppStrings.opening
                        : '打开 ${selected.displayName} 官方登录页',
                  ),
                ),
              const SizedBox(height: 10),
              Text(
                '在内嵌官方页面完成扫码或验证码登录；登录后重启程序将自动恢复会话。',
                style: TextStyle(fontSize: 12, color: p.muted, height: 1.5),
              ),
            ] else if (selected?.id == 'pan123') ...[
              TextField(
                controller: _pan123UserCtrl,
                decoration: InputDecoration(
                  labelText: AppStrings.accountOrEmail,
                  prefixIcon: const Icon(Icons.person_outline_rounded, size: 18),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _pan123PwdCtrl,
                obscureText: true,
                onSubmitted: (_) => _startPan123Login(),
                decoration: InputDecoration(
                  labelText: AppStrings.password,
                  prefixIcon: const Icon(Icons.lock_outline_rounded, size: 18),
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _busy ? null : _startPan123Login,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(42),
                ),
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.lock_open_rounded, size: 18),
                label: Text(_busy ? AppStrings.loggingIn : AppStrings.login),
              ),
            ],
          ],
        ),
      ),
    );

    if (widget.embedded) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: card,
        ),
      );
    }

    return Scaffold(
      backgroundColor: p.paper,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: card,
        ),
      ),
    );
  }
}

class _ProviderSegment extends StatelessWidget {
  final String label;
  final bool selected;
  final bool hasSaved;
  final bool reduceMotion;
  final VoidCallback onTap;

  const _ProviderSegment({
    required this.label,
    required this.selected,
    required this.hasSaved,
    required this.reduceMotion,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: AppMotion.duration(
            context,
            AppMotion.tabSwitch,
            appReduceMotion: reduceMotion,
          ),
          curve: AppMotion.easeOut,
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
          decoration: BoxDecoration(
            color: selected ? p.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: p.shadowNear,
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? p.ink : p.muted,
                ),
              ),
              if (hasSaved) ...[
                const SizedBox(width: 5),
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: p.success,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
