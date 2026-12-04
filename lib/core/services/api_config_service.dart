// -----------------------------------------------------------------------------
// SafeSignal Mobile Security Suite
// Module: Encrypted Hybrid Threat API & BYOK Key Vault Service
// Author: Umar Farooque (https://github.com/UmarFarooqueJi)
// Copyright (c) 2026 Umar Farooque (https://github.com/UmarFarooqueJi). All rights reserved.
// Stores optional user-supplied API keys inside Android KeyStore / TEE via
// FlutterSecureStorage (zero plaintext API secrets in APK or SharedPreferences).
// -----------------------------------------------------------------------------

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants.dart';

class ApiProviderIds {
  static const gemini = 'gemini';
  static const openRouter = 'openrouter';
  static const deepSeek = 'deepseek';
  static const grok = 'grok';
  static const cloudflareAccount = 'cloudflare_account';
  static const cloudflareToken = 'cloudflare_token';
  static const virusTotal = 'virustotal';
  static const googleSafeBrowsing = 'google_safe_browsing';
  static const hibp = 'hibp';
}

class ApiConfigService {
  static final ApiConfigService _instance = ApiConfigService._internal();
  factory ApiConfigService() => _instance;
  ApiConfigService._internal();

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      keyCipherAlgorithm:
          KeyCipherAlgorithm.RSA_ECB_OAEPwithSHA_256andMGF1Padding,
      storageCipherAlgorithm: StorageCipherAlgorithm.AES_GCM_NoPadding,
    ),
  );

  static const String _prefHybridAi = 'pref_hybrid_ai_enabled';
  static const String _prefLiveThreatFeeds = 'pref_live_threat_feeds_enabled';
  static const String _legacyVtPrefKey = 'pref_virustotal_api_key';

  static const Map<String, String> _storageKeys = {
    ApiProviderIds.gemini: 'ss_byok_gemini',
    ApiProviderIds.openRouter: 'ss_byok_openrouter',
    ApiProviderIds.deepSeek: 'ss_byok_deepseek',
    ApiProviderIds.grok: 'ss_byok_grok',
    ApiProviderIds.cloudflareAccount: 'ss_byok_cf_account',
    ApiProviderIds.cloudflareToken: 'ss_byok_cf_token',
    ApiProviderIds.virusTotal: 'ss_byok_virustotal',
    ApiProviderIds.googleSafeBrowsing: 'ss_byok_gsb',
    ApiProviderIds.hibp: 'ss_byok_hibp',
  };

  final Map<String, String> _cache = {};
  bool _loaded = false;
  bool _hybridAiEnabled = true;
  bool _liveThreatFeedsEnabled = true;

  bool get isLoaded => _loaded;
  bool get hybridAiEnabled => _hybridAiEnabled;
  bool get liveThreatFeedsEnabled => _liveThreatFeedsEnabled;

  Future<void> init({bool forceReload = false}) async {
    if (_loaded && !forceReload) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _hybridAiEnabled = prefs.getBool(_prefHybridAi) ?? true;
      _liveThreatFeedsEnabled = prefs.getBool(_prefLiveThreatFeeds) ?? true;

      for (final entry in _storageKeys.entries) {
        try {
          final v = await _storage.read(key: entry.value);
          if (v != null && v.trim().isNotEmpty) {
            _cache[entry.key] = v.trim();
          } else {
            _cache.remove(entry.key);
          }
        } catch (_) {
          // Headless / test environment fallback without keystore channel
        }
      }

      // Migrate legacy SharedPreferences VirusTotal key into KeyStore if present
      final legacyVt = prefs.getString(_legacyVtPrefKey)?.trim();
      if (legacyVt != null &&
          legacyVt.isNotEmpty &&
          !_cache.containsKey(ApiProviderIds.virusTotal)) {
        _cache[ApiProviderIds.virusTotal] = legacyVt;
        try {
          await _storage.write(
            key: _storageKeys[ApiProviderIds.virusTotal]!,
            value: legacyVt,
          );
          await prefs.remove(_legacyVtPrefKey);
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[ApiConfig] Init fallback (headless/test): $e');
    }
    _loaded = true;
  }

  String _constantsFallback(String providerId) {
    switch (providerId) {
      case ApiProviderIds.gemini:
        return AppConstants.geminiApiKey.trim();
      case ApiProviderIds.openRouter:
        return AppConstants.openRouterApiKey.trim();
      case ApiProviderIds.deepSeek:
        return AppConstants.deepSeekApiKey.trim();
      case ApiProviderIds.grok:
        return AppConstants.grokApiKey.trim();
      case ApiProviderIds.cloudflareAccount:
        return AppConstants.cloudflareAccountId.trim();
      case ApiProviderIds.cloudflareToken:
        return AppConstants.cloudflareAiToken.trim();
      case ApiProviderIds.virusTotal:
        return AppConstants.virusTotalApiKey.trim();
      case ApiProviderIds.googleSafeBrowsing:
        return AppConstants.googleSafeBrowsingApiKey.trim();
      case ApiProviderIds.hibp:
        return AppConstants.hibpApiKey.trim();
      default:
        return '';
    }
  }

  String getKeySync(String providerId) {
    final cached = _cache[providerId];
    if (cached != null && cached.isNotEmpty) return cached;
    return _constantsFallback(providerId);
  }

  Future<String> getKey(String providerId) async {
    await init();
    return getKeySync(providerId);
  }

  bool hasKeySync(String providerId) {
    final k = getKeySync(providerId);
    return k.isNotEmpty && !k.contains('your-');
  }

  Future<void> setKey(String providerId, String rawValue) async {
    await init();
    final storageKey = _storageKeys[providerId];
    if (storageKey == null) return;
    final clean = rawValue.trim();

    if (clean.isEmpty) {
      _cache.remove(providerId);
      try {
        await _storage.delete(key: storageKey);
      } catch (_) {}
      if (providerId == ApiProviderIds.virusTotal) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove(_legacyVtPrefKey);
        } catch (_) {}
      }
    } else {
      _cache[providerId] = clean;
      try {
        await _storage.write(key: storageKey, value: clean);
      } catch (_) {}
    }
  }

  Future<void> setHybridAiEnabled(bool enabled) async {
    _hybridAiEnabled = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefHybridAi, enabled);
    } catch (_) {}
  }

  Future<void> setLiveThreatFeedsEnabled(bool enabled) async {
    _liveThreatFeedsEnabled = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefLiveThreatFeeds, enabled);
    } catch (_) {}
  }

  Future<void> clearAllKeys() async {
    _cache.clear();
    for (final k in _storageKeys.values) {
      try {
        await _storage.delete(key: k);
      } catch (_) {}
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_legacyVtPrefKey);
    } catch (_) {}
  }

  bool get hasAnyAiKeySync =>
      hasKeySync(ApiProviderIds.gemini) ||
      hasKeySync(ApiProviderIds.openRouter) ||
      hasKeySync(ApiProviderIds.deepSeek) ||
      hasKeySync(ApiProviderIds.grok) ||
      (hasKeySync(ApiProviderIds.cloudflareAccount) &&
          hasKeySync(ApiProviderIds.cloudflareToken));

  bool get isHybridAiActiveSync => _hybridAiEnabled && hasAnyAiKeySync;

  int get configuredKeyCountSync =>
      _storageKeys.keys.where(hasKeySync).length;

  /// Masks key for safe UI display (e.g. `AIzaSy••••9f2a`).
  static String maskKey(String key) {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.length <= 8) return '••••••••';
    return '${trimmed.substring(0, 6)}••••${trimmed.substring(trimmed.length - 4)}';
  }
}
