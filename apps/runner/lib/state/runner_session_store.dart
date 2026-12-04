import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class RunnerSessionTokens {
  final String? accessToken;
  final String? refreshToken;

  const RunnerSessionTokens({this.accessToken, this.refreshToken});
}

/// Hardware-backed secure session storage for Gaon Mitra access & refresh tokens.
class RunnerSessionStore {
  static const String secureAccessKey = 'gb_runner_secure_access_token';
  static const String secureRefreshKey = 'gb_runner_secure_refresh_token';
  static const String legacyPrefsAccessKey = 'gb_runner_token';

  final FlutterSecureStorage _secureStorage;
  final Map<String, String> _testMemoryFallback = <String, String>{};

  RunnerSessionStore({FlutterSecureStorage? secureStorage})
      : _secureStorage = secureStorage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(resetOnError: true),
            );

  Future<String?> _readKey(String key) async {
    try {
      return await _secureStorage.read(key: key);
    } on MissingPluginException {
      return _testMemoryFallback[key];
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeKey(String key, String value) async {
    try {
      await _secureStorage.write(key: key, value: value);
    } on MissingPluginException {
      _testMemoryFallback[key] = value;
    } catch (_) {}
  }

  Future<void> _deleteKey(String key) async {
    try {
      await _secureStorage.delete(key: key);
    } on MissingPluginException {
      _testMemoryFallback.remove(key);
    } catch (_) {}
  }

  Future<RunnerSessionTokens> readTokens() async {
    var access = (await _readKey(secureAccessKey))?.trim();
    final refresh = (await _readKey(secureRefreshKey))?.trim();

    try {
      final prefs = await SharedPreferences.getInstance();
      final legacyToken = prefs.getString(legacyPrefsAccessKey)?.trim();
      if (legacyToken != null && legacyToken.isNotEmpty) {
        if (access == null || access.isEmpty) {
          access = legacyToken;
          await _writeKey(secureAccessKey, access);
        }
        await prefs.remove(legacyPrefsAccessKey);
      }
    } catch (_) {}

    return RunnerSessionTokens(
      accessToken: (access != null && access.isNotEmpty) ? access : null,
      refreshToken: (refresh != null && refresh.isNotEmpty) ? refresh : null,
    );
  }

  Future<void> saveTokens({required String accessToken, String? refreshToken}) async {
    await _writeKey(secureAccessKey, accessToken);
    if (refreshToken != null && refreshToken.trim().isNotEmpty) {
      await _writeKey(secureRefreshKey, refreshToken.trim());
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(legacyPrefsAccessKey)) {
        await prefs.remove(legacyPrefsAccessKey);
      }
    } catch (_) {}
  }

  Future<void> clearTokens() async {
    await _deleteKey(secureAccessKey);
    await _deleteKey(secureRefreshKey);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(legacyPrefsAccessKey);
    } catch (_) {}
  }
}
