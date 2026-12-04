// -----------------------------------------------------------------------------
// SafeSignal Mobile Security Suite
// Module: Community Threat Intelligence Service (100% On-Device Engine)
// Author: Umar Farooque (https://github.com/UmarFarooqueJi)
// Copyright (c) 2026 Umar Farooque (https://github.com/UmarFarooqueJi). All rights reserved.
// -----------------------------------------------------------------------------

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import '../models/threat_report.dart';
import 'api_config_service.dart';

/// Offline Threat Intelligence & Allowlist Service.
/// Loads curated local signatures from assets/threat_db/offline_intel.json
/// merged with user-reported indicators persisted in SharedPreferences.
class CrowdIntelService {
  static final CrowdIntelService _instance = CrowdIntelService._internal();
  factory CrowdIntelService() => _instance;
  CrowdIntelService._internal();

  static const _cacheKey = 'local_blocklist_cache';
  static const _remoteSyncKey = 'crowd_intel_remote_threats_v1';
  static const _remoteSyncAtKey = 'crowd_intel_remote_synced_at';
  static const _remoteFeedUrl =
      'https://raw.githubusercontent.com/UmarFarooqueJi/SafeSignal/main/assets/threat_db/offline_intel.json';
  static const _assetPath = 'assets/threat_db/offline_intel.json';

  // User-reported local hashes
  Set<String> _localBlocklist = {};

  // Curated offline IOC registry loaded from bundled asset
  final Map<String, Map<String, dynamic>> _bundledThreats = {};
  final Set<String> _verifiedUpiHandles = {};
  final Set<String> _verifiedBfsiHeaders = {};
  final Map<String, String> _trustedVendorPackages = {};
  bool _initialized = false;

  // ─── Initialize local & bundled threat database ─────────────────────────
  Future<void> init() async {
    if (_initialized) return;
    await Future.wait([_loadBundledIntel(), _loadLocalCache()]);
    _initialized = true;
  }

  Future<void> _loadBundledIntel() async {
    try {
      final raw = await rootBundle.loadString(_assetPath);
      final data = jsonDecode(raw) as Map<String, dynamic>;

      for (final section in ['malicious_domains', 'malicious_packages']) {
        final entries = data[section] as List<dynamic>? ?? const [];
        for (final entry in entries) {
          if (entry is Map<String, dynamic>) {
            final indicator = (entry['indicator'] ?? '').toString().trim().toLowerCase();
            if (indicator.isEmpty) continue;
            final hash = ThreatReport.hashValue(indicator);
            _bundledThreats[hash] = {
              'type': section == 'malicious_domains' ? 'domain' : 'package',
              'category': entry['category'] ?? 'Malicious Indicator',
              'severity': entry['severity'] ?? 'HIGH',
              'confidence': (entry['confidence'] as num?)?.toDouble() ?? 0.90,
            };
          }
        }
      }

      for (final h in (data['verified_upi_handles'] as List<dynamic>? ?? const [])) {
        _verifiedUpiHandles.add(h.toString().toLowerCase());
      }
      for (final s in (data['verified_bfsi_headers'] as List<dynamic>? ?? const [])) {
        _verifiedBfsiHeaders.add(s.toString().toUpperCase());
      }
      final signers = data['trusted_vendor_signers'] as Map<String, dynamic>? ?? const {};
      signers.forEach((k, v) {
        _trustedVendorPackages[k.toString()] = v.toString();
      });
    } catch (e) {
      debugPrint('[CrowdIntel] Bundled intel load warning: $e');
    }
  }

  Future<void> _loadLocalCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final json = prefs.getString(_cacheKey);
      if (json != null) {
        final list = jsonDecode(json) as List;
        _localBlocklist = Set<String>.from(list.map((e) => e.toString()));
      }
      final remoteJson = prefs.getString(_remoteSyncKey);
      if (remoteJson != null) {
        final remoteData = jsonDecode(remoteJson);
        if (remoteData is Map<String, dynamic>) {
          _ingestIntelMap(remoteData);
        }
      }
    } catch (e) {
      debugPrint('[CrowdIntel] Local cache load error: $e');
    }
  }

  int _ingestIntelMap(Map<String, dynamic> data) {
    int added = 0;
    for (final section in ['malicious_domains', 'malicious_packages']) {
      final entries = data[section] as List<dynamic>? ?? const [];
      for (final entry in entries) {
        if (entry is Map<String, dynamic>) {
          final indicator = (entry['indicator'] ?? '').toString().trim().toLowerCase();
          if (indicator.isEmpty) continue;
          final hash = ThreatReport.hashValue(indicator);
          if (!_bundledThreats.containsKey(hash)) added++;
          _bundledThreats[hash] = {
            'type': section == 'malicious_domains' ? 'domain' : 'package',
            'category': entry['category'] ?? 'Malicious Indicator',
            'severity': entry['severity'] ?? 'HIGH',
            'confidence': (entry['confidence'] as num?)?.toDouble() ?? 0.90,
          };
        }
      }
    }
    for (final h in (data['verified_upi_handles'] as List<dynamic>? ?? const [])) {
      _verifiedUpiHandles.add(h.toString().toLowerCase());
    }
    for (final s in (data['verified_bfsi_headers'] as List<dynamic>? ?? const [])) {
      _verifiedBfsiHeaders.add(s.toString().toUpperCase());
    }
    final signers = data['trusted_vendor_signers'] as Map<String, dynamic>? ?? const {};
    signers.forEach((k, v) {
      _trustedVendorPackages[k.toString()] = v.toString();
    });
    return added;
  }

  /// Fetches live community threat updates from SafeSignal's GitHub threat registry
  /// (throttled to every 12h unless [force] is true). Fails gracefully offline.
  Future<int> syncRemoteFeed({bool force = false}) async {
    await init();
    await ApiConfigService().init();
    if (!ApiConfigService().liveThreatFeedsEnabled) return 0;

    try {
      final prefs = await SharedPreferences.getInstance();
      final lastSyncMs = prefs.getInt(_remoteSyncAtKey) ?? 0;
      if (!force &&
          DateTime.now().millisecondsSinceEpoch - lastSyncMs <
              const Duration(hours: 12).inMilliseconds) {
        return 0;
      }

      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 6),
          responseType: ResponseType.plain,
        ),
      );
      final resp = await dio.get<String>(_remoteFeedUrl);
      if (resp.statusCode == 200 && resp.data != null) {
        final decoded = jsonDecode(resp.data!);
        if (decoded is Map<String, dynamic>) {
          final added = _ingestIntelMap(decoded);
          await prefs.setString(_remoteSyncKey, resp.data!);
          await prefs.setInt(
            _remoteSyncAtKey,
            DateTime.now().millisecondsSinceEpoch,
          );
          return added;
        }
      }
    } catch (e) {
      debugPrint('[CrowdIntel] Remote sync skipped (offline): $e');
    }
    return 0;
  }

  String _normalizeForHash(String rawValue) {
    final trimmed = rawValue.trim().toLowerCase();
    final uri = Uri.tryParse(trimmed.startsWith('http') ? trimmed : 'https://$trimmed');
    if (uri != null && uri.host.isNotEmpty && trimmed.contains('.')) {
      return uri.host;
    }
    return trimmed;
  }

  // ─── Fast local + bundled blocklist lookup (Zero network) ───────────────
  bool isKnownThreat(String rawValue) {
    final exactHash = ThreatReport.hashValue(rawValue.trim().toLowerCase());
    final normHash = ThreatReport.hashValue(_normalizeForHash(rawValue));
    return _bundledThreats.containsKey(exactHash) ||
        _bundledThreats.containsKey(normHash) ||
        _localBlocklist.contains(exactHash) ||
        _localBlocklist.contains(normHash);
  }

  bool isOfficialUpiHandle(String vpa) {
    final idx = vpa.lastIndexOf('@');
    if (idx <= 0 || idx == vpa.length - 1) return false;
    final handle = vpa.substring(idx + 1).trim().toLowerCase();
    return _verifiedUpiHandles.contains(handle);
  }

  bool isVerifiedBfsiHeader(String sender) {
    final clean = sender.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
    if (_verifiedBfsiHeaders.contains(clean)) return true;
    if (clean.length >= 6) {
      final suffix = clean.substring(clean.length - 6);
      return _verifiedBfsiHeaders.contains(suffix);
    }
    return false;
  }

  String? trustedPackageLabel(String packageName) => _trustedVendorPackages[packageName];

  Future<ThreatReport?> lookup(String rawValue) async {
    final exactHash = ThreatReport.hashValue(rawValue.trim().toLowerCase());
    final normHash = ThreatReport.hashValue(_normalizeForHash(rawValue));

    final bundled = _bundledThreats[exactHash] ?? _bundledThreats[normHash];
    if (bundled != null) {
      final matchedHash = _bundledThreats.containsKey(exactHash) ? exactHash : normHash;
      return ThreatReport(
        id: matchedHash,
        type: (bundled['type'] ?? 'domain').toString(),
        valueHash: matchedHash,
        verdict: 'SCAM',
        reporterCount: 1,
        confidence: (bundled['confidence'] as num?)?.toDouble() ?? 0.90,
        status: 'bundled_curated',
        createdAt: DateTime.now(),
      );
    }

    if (!_localBlocklist.contains(exactHash) && !_localBlocklist.contains(normHash)) {
      return null;
    }

    final matchedLocal = _localBlocklist.contains(exactHash) ? exactHash : normHash;
    return ThreatReport(
      id: matchedLocal,
      type: 'local',
      valueHash: matchedLocal,
      verdict: 'SCAM',
      reporterCount: 1,
      confidence: 0.65,
      status: 'user_reported',
      createdAt: DateTime.now(),
    );
  }

  // ─── Save threat to local database ──────────────────────────────────────
  Future<bool> reportThreat({
    required String rawValue,
    required String type,
    required String verdict,
  }) async {
    final hash = ThreatReport.hashValue(rawValue.trim().toLowerCase());
    if (verdict == 'SCAM' || verdict == 'DANGEROUS') {
      _localBlocklist.add(hash);
      await _saveLocalCache();
    }
    return true;
  }

  Future<void> _saveLocalCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, jsonEncode(_localBlocklist.toList()));
    } catch (e) {
      debugPrint('[CrowdIntel] Cache save error: $e');
    }
  }

  // ─── Local Stats for Dashboard ──────────────────────────────────────────
  Future<Map<String, int>> getStats() async {
    return {
      'total': _bundledThreats.length + _localBlocklist.length,
      'scams': _bundledThreats.length + _localBlocklist.length,
      'bundledThreats': _bundledThreats.length,
      'cachedThreats': _localBlocklist.length,
    };
  }
}
