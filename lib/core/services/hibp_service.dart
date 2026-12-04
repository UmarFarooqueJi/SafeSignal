// -----------------------------------------------------------------------------
// SafeSignal Mobile Security Suite
// Module: Identity Exposure & Dark Web Intelligence Service
// Author: Umar Farooque (https://github.com/UmarFarooqueJi)
// Copyright (c) 2026 Umar Farooque (https://github.com/UmarFarooqueJi). All rights reserved.
// XposedOrNot breach analytics for dark-web credential monitoring.
// -----------------------------------------------------------------------------
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'api_config_service.dart';

class BreachInfo {
  final String title;
  final String domain;
  final String breachDate;
  final int pwnCount;
  final String description;
  final List<String> dataClasses;
  final bool isVerified;
  final String logoPath;
  final String industry;
  final String passwordRisk;
  final String? referenceUrl;

  const BreachInfo({
    required this.title,
    required this.domain,
    required this.breachDate,
    required this.pwnCount,
    required this.description,
    required this.dataClasses,
    required this.isVerified,
    required this.logoPath,
    this.industry = 'General',
    this.passwordRisk = 'unknown',
    this.referenceUrl,
  });
}

class HibpService {
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 12),
      validateStatus: (status) => true,
      headers: {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) SafeSignal/1.0',
        'Accept': 'application/json',
      },
    ),
  );

  Future<List<BreachInfo>> checkEmail(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    bool reachedAnyServer = false;

    // 1. Optional Official HIBP v3 (if user configured hibp-api-key in Key Vault)
    final mergedByTitle = <String, BreachInfo>{};
    final hibpKey = await ApiConfigService().getKey(ApiProviderIds.hibp);
    if (hibpKey.isNotEmpty) {
      try {
        final hibpRes = await _dio.get(
          'https://haveibeenpwned.com/api/v3/breachedaccount/${Uri.encodeComponent(cleanEmail)}',
          queryParameters: {'truncateResponse': 'false'},
          options: Options(
            headers: {
              'hibp-api-key': hibpKey,
              'user-agent': 'SafeSignal-Android',
            },
          ),
        );
        if (hibpRes.statusCode == 200 || hibpRes.statusCode == 404) {
          reachedAnyServer = true;
        }
        if (hibpRes.statusCode == 200 && hibpRes.data is List) {
          for (final item in (hibpRes.data as List)) {
            if (item is Map) {
              final title = (item['Title'] ?? item['Name'] ?? 'Breach').toString().trim();
              final domain = (item['Domain'] ?? '').toString().trim();
              final desc = (item['Description'] ?? '')
                  .toString()
                  .replaceAll(RegExp(r'<[^>]*>'), '')
                  .trim();
              final dataClasses = (item['DataClasses'] is List)
                  ? (item['DataClasses'] as List).map((e) => e.toString()).toList()
                  : <String>['Email addresses'];
              mergedByTitle[title.toLowerCase()] = BreachInfo(
                title: title,
                domain: domain.isNotEmpty ? domain : '$title.com'.toLowerCase(),
                breachDate: (item['BreachDate'] ?? 'Historical').toString(),
                pwnCount: (item['PwnCount'] as num?)?.toInt() ?? 0,
                description: desc.isNotEmpty
                    ? desc
                    : 'Verified credential breach indexed in HaveIBeenPwned v3.',
                dataClasses: dataClasses,
                isVerified: item['IsVerified'] == true,
                logoPath: (item['LogoPath'] ?? '').toString(),
              );
            }
          }
        }
      } catch (e) {
        debugPrint('HIBP v3 lookup error: $e');
      }
    }

    // 2. XposedOrNot Deep Breach-Analytics endpoint (zero-key default)
    try {
      final res = await _dio.get(
        'https://api.xposedornot.com/v1/breach-analytics',
        queryParameters: {'email': cleanEmail},
      );

      if (res.statusCode == 200 || res.statusCode == 404) {
        reachedAnyServer = true;
      }

      if (res.statusCode == 200 && res.data is Map) {
        final data = res.data as Map;

        // Check if no breach found
        if (data.containsKey('Error') &&
            data['Error'].toString().toLowerCase().contains('not found')) {
          return [];
        }

        final exposed = data['ExposedBreaches'];
        if (exposed == null) {
          // Clean email: no breaches recorded on dark web databases
          return [];
        }
        if (exposed is Map && exposed['breaches_details'] is List) {
          final list = exposed['breaches_details'] as List;
          final result = <BreachInfo>[];

          for (final item in list) {
            if (item is Map) {
              final title =
                  item['breach']?.toString().trim() ?? 'Unknown Breach';
              final domain = item['domain']?.toString().trim() ?? '';
              final details =
                  item['details']?.toString().trim() ??
                  'Data records compromised in unauthorized access.';
              final logo = item['logo']?.toString().trim() ?? '';
              final industry =
                  item['industry']?.toString().trim() ?? 'Technology';
              final passRisk =
                  item['password_risk']?.toString().trim() ?? 'unknown';
              final rawDate = item['xposed_date']?.toString().trim() ?? '';
              final date = rawDate.isNotEmpty ? rawDate : 'Historical';
              final records =
                  int.tryParse(item['xposed_records']?.toString() ?? '0') ?? 0;
              final ref = item['references']?.toString().trim();
              final verified =
                  item['verified']?.toString().toLowerCase() == 'yes';

              final rawData =
                  item['xposed_data']?.toString() ??
                  'Email addresses;Passwords';
              final dataClasses = rawData
                  .split(';')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList();

              result.add(
                BreachInfo(
                  title: title,
                  domain: domain.isNotEmpty
                      ? domain
                      : '$title.com'.toLowerCase(),
                  breachDate: date,
                  pwnCount: records,
                  description: details,
                  dataClasses: dataClasses.isNotEmpty
                      ? dataClasses
                      : ['Email addresses', 'Passwords'],
                  isVerified: verified,
                  logoPath: logo.isNotEmpty
                      ? logo
                      : 'https://xposedornot.com/static/logos/$title.png',
                  industry: industry,
                  passwordRisk: passRisk,
                  referenceUrl: (ref != null && ref.startsWith('http'))
                      ? ref
                      : null,
                ),
              );
            }
          }

          if (result.isNotEmpty) {
            for (final b in result) {
              mergedByTitle.putIfAbsent(b.title.toLowerCase(), () => b);
            }
            return mergedByTitle.values.toList();
          }
          if (mergedByTitle.isNotEmpty) {
            return mergedByTitle.values.toList();
          }
        }
      }
    } catch (e) {
      debugPrint('breach-analytics query error: $e');
    }

    // 2. Fallback to basic check-email endpoint if analytics is busy or rate-limited
    try {
      final res = await _dio.get(
        'https://api.xposedornot.com/v1/check-email/${Uri.encodeComponent(cleanEmail)}',
      );

      if (res.statusCode == 200 || res.statusCode == 404) {
        reachedAnyServer = true;
      }

      if (res.statusCode == 200 && res.data is Map) {
        final data = res.data as Map;
        if (data['Error'] != null &&
            data['Error'].toString().toLowerCase().contains('not found')) {
          return [];
        }

        if (data.containsKey('breaches') && data['breaches'] != null) {
          final breachesArray = data['breaches'] as List;
          if (breachesArray.isNotEmpty && breachesArray.first is List) {
            final List<dynamic> breachNames = breachesArray.first;
            return breachNames.map((name) {
              final strName = name.toString().trim();
              final domain = strName.contains('.')
                  ? strName
                  : '${strName.replaceAll(RegExp(r'\s+'), '').toLowerCase()}.com';
              return BreachInfo(
                title: strName,
                domain: domain,
                breachDate: 'Verified Leak Record',
                pwnCount: 0,
                description:
                    'Your account credentials associated with $strName were identified in public dark web leak databases.',
                dataClasses: [
                  'Email addresses',
                  'Encrypted Passwords',
                  'Account Credentials',
                ],
                isVerified: true,
                logoPath: 'https://xposedornot.com/static/logos/$strName.png',
                industry: 'Online Service',
                passwordRisk: 'encrypted',
              );
            }).toList();
          }
        }
      }
    } catch (e) {
      debugPrint('check-email fallback error: $e');
    }

    if (mergedByTitle.isNotEmpty) {
      return mergedByTitle.values.toList();
    }

    if (!reachedAnyServer) {
      throw Exception(
        'Network error: Unable to reach breach intelligence servers.',
      );
    }

    return [];
  }

  /// Zero-knowledge SHA-1 k-anonymity password leak check via HIBP Pwned Passwords.
  /// Only the 5-character SHA-1 prefix leaves the device; the password itself is never sent.
  Future<int> checkPasswordPwned(String password, {Dio? customDio}) async {
    if (password.isEmpty) return 0;
    final sha1Hex = sha1.convert(utf8.encode(password)).toString().toUpperCase();
    final prefix = sha1Hex.substring(0, 5);
    final suffix = sha1Hex.substring(5);

    final res = await (customDio ?? _dio).get<String>(
      'https://api.pwnedpasswords.com/range/$prefix',
      options: Options(
        headers: {'Add-Padding': 'true'},
        responseType: ResponseType.plain,
        receiveTimeout: const Duration(seconds: 8),
      ),
    );

    if (res.statusCode != 200 || res.data == null) {
      throw Exception('Unable to query Pwned Passwords API (${res.statusCode})');
    }

    for (final line in res.data!.split(RegExp(r'\r?\n'))) {
      final parts = line.split(':');
      if (parts.length == 2 && parts[0].trim().toUpperCase() == suffix) {
        return int.tryParse(parts[1].trim()) ?? 0;
      }
    }
    return 0;
  }
}
