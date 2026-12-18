/// 敏感凭据（Cookie / Token）的安全存储抽象与实现。
///
/// - 正式版默认走 Windows DPAPI（flutter_secure_storage），键名与原版 1.0.1
///   完全兼容（token_quark / token_baidu_client / token_pan123），无需用户重新登录。
/// - 隔离数据目录模式（--data-dir=...）与自动化测试可使用独立文件/内存存储，
///   绝不触碰原版 %APPDATA%\Pi Drive Hub 下的加密凭据文件。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract class TokenStoreBackend {
  Future<void> write(String key, String value);
  Future<String?> read(String key);
  Future<void> delete(String key);
}

class SecureStorageBackend implements TokenStoreBackend {
  final FlutterSecureStorage _storage;

  const SecureStorageBackend([
    this._storage = const FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true),
    ),
  ]);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// 内存存储后端（用于单元测试，不写磁盘）。
class MemoryTokenStoreBackend implements TokenStoreBackend {
  final Map<String, String> _data = {};

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
  }

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> delete(String key) async {
    _data.remove(key);
  }
}

/// 隔离测试专用本地文件后端（仅在显式传入 --data-dir 隔离目录时启用）。
class IsolatedFileTokenStoreBackend implements TokenStoreBackend {
  final File _file;

  IsolatedFileTokenStoreBackend(Directory dir)
      : _file = File('${dir.path}${Platform.pathSeparator}isolated_tokens.json');

  Future<Map<String, String>> _load() async {
    if (!await _file.exists()) return {};
    try {
      final raw = await _file.readAsString();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {
      return {};
    }
  }

  Future<void> _save(Map<String, String> map) async {
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode(map), flush: true);
    if (await _file.exists()) {
      await _file.delete();
    }
    await tmp.rename(_file.path);
  }

  @override
  Future<void> write(String key, String value) async {
    final map = await _load();
    map[key] = value;
    await _save(map);
  }

  @override
  Future<String?> read(String key) async {
    final map = await _load();
    return map[key];
  }

  @override
  Future<void> delete(String key) async {
    final map = await _load();
    map.remove(key);
    await _save(map);
  }
}

class TokenStore {
  static TokenStoreBackend _defaultBackend = const SecureStorageBackend();

  /// 当前生效的默认加密/隔离存储后端。
  static TokenStoreBackend get defaultBackend => _defaultBackend;

  /// 配置全局默认后端（用于隔离目录运行或测试）。
  static void configureDefaultBackend(TokenStoreBackend backend) {
    _defaultBackend = backend;
  }

  final TokenStoreBackend _backend;

  TokenStore({TokenStoreBackend? backend})
      : _backend = backend ?? _defaultBackend;

  /// 保存某 provider 的凭据 JSON（与原版 key 保持一致）
  Future<void> save(String providerId, String credentialsJson) async {
    await _backend.write('token_$providerId', credentialsJson);
  }

  /// 读取凭据 JSON；不存在返回 null
  Future<String?> read(String providerId) async {
    return _backend.read('token_$providerId');
  }

  /// 仅检测是否保存过非空凭据（脱敏检查）
  Future<bool> has(String providerId) async {
    final value = await read(providerId);
    return value != null && value.trim().isNotEmpty;
  }

  /// 清除某 provider 的凭据
  Future<void> clear(String providerId) async {
    await _backend.delete('token_$providerId');
  }
}
