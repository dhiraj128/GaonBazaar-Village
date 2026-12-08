import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CustomerSessionTokens {
  final String? accessToken;
  final String? refreshToken;

  const CustomerSessionTokens({this.accessToken, this.refreshToken});
}

/// Hardware-backed secure session storage for Apna GaonBazaar Customer tokens,
/// with non-destructive migration from legacy SharedPreferences keys.
class CustomerSessionStore {
  static const String secureAccessKey = 'gb_customer_secure_access_token';
  static const String secureRefreshKey = 'gb_customer_secure_refresh_token';
  static const String legacyPrefsAccessKey = 'gb_auth_token';
  static const String legacyPrefsRefreshKey = 'gb_refresh_token';

  final FlutterSecureStorage _secureStorage;
  final Map<String, String> _testMemoryFallback = <String, String>{};

  CustomerSessionStore({FlutterSecureStorage? secureStorage})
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
      return _testMemoryFallback[key];
    }
  }

  Future<bool> _writeKey(String key, String value) async {
    try {
      await _secureStorage.write(key: key, value: value);
      return true;
    } on MissingPluginException {
      _testMemoryFallback[key] = value;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _deleteKey(String key) async {
    try {
      await _secureStorage.delete(key: key);
    } on MissingPluginException {
      _testMemoryFallback.remove(key);
    } catch (_) {
      _testMemoryFallback.remove(key);
    }
  }

  Future<CustomerSessionTokens> readTokens() async {
    var access = (await _readKey(secureAccessKey))?.trim();
    var refresh = (await _readKey(secureRefreshKey))?.trim();

    try {
      final prefs = await SharedPreferences.getInstance();
      final legacyAccess = prefs.getString(legacyPrefsAccessKey)?.trim();
      final legacyRefresh = prefs.getString(legacyPrefsRefreshKey)?.trim();

      if (legacyAccess != null && legacyAccess.isNotEmpty) {
        if (access == null || access.isEmpty) {
          access = legacyAccess;
          final migrated = await _writeKey(secureAccessKey, access);
          if (migrated) {
            await prefs.remove(legacyPrefsAccessKey);
          }
        } else {
          await prefs.remove(legacyPrefsAccessKey);
        }
      }

      if (legacyRefresh != null && legacyRefresh.isNotEmpty) {
        if (refresh == null || refresh.isEmpty) {
          refresh = legacyRefresh;
          final migrated = await _writeKey(secureRefreshKey, refresh);
          if (migrated) {
            await prefs.remove(legacyPrefsRefreshKey);
          }
        } else {
          await prefs.remove(legacyPrefsRefreshKey);
        }
      }
    } catch (_) {}

    return CustomerSessionTokens(
      accessToken: (access != null && access.isNotEmpty) ? access : null,
      refreshToken: (refresh != null && refresh.isNotEmpty) ? refresh : null,
    );
  }

  Future<void> saveTokens({required String accessToken, String? refreshToken}) async {
    final wroteAccess = await _writeKey(secureAccessKey, accessToken);
    final cleanRefresh = refreshToken?.trim();
    var wroteRefresh = true;
    if (cleanRefresh != null && cleanRefresh.isNotEmpty) {
      wroteRefresh = await _writeKey(secureRefreshKey, cleanRefresh);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (wroteAccess) {
        await prefs.remove(legacyPrefsAccessKey);
      } else {
        await prefs.setString(legacyPrefsAccessKey, accessToken);
      }
      if (cleanRefresh != null && cleanRefresh.isNotEmpty) {
        if (wroteRefresh) {
          await prefs.remove(legacyPrefsRefreshKey);
        } else {
          await prefs.setString(legacyPrefsRefreshKey, cleanRefresh);
        }
      }
    } catch (_) {}
  }

  Future<void> clearTokens() async {
    await _deleteKey(secureAccessKey);
    await _deleteKey(secureRefreshKey);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(legacyPrefsAccessKey);
      await prefs.remove(legacyPrefsRefreshKey);
    } catch (_) {}
  }
}
