import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:safesignal/core/agent/agentic_investigator.dart';
import 'package:safesignal/core/forensics/threat_graph_service.dart';
import 'package:safesignal/core/inference/on_device_inference_engine.dart';
import 'package:safesignal/core/services/ai_expert_service.dart';
import 'package:safesignal/core/services/api_config_service.dart';
import 'package:safesignal/core/services/crowd_intel_service.dart';
import 'package:safesignal/core/services/hibp_service.dart';
import 'package:safesignal/core/services/url_intelligence_engine.dart';
import 'package:safesignal/core/services/virus_total_service.dart';
import 'package:safesignal/features/chat/chat_screen.dart';

class _MockIntelAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _MockIntelAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SafeSignal Audit Remediation Regression Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test(
      'CrowdIntelService loads bundled offline threat DB & differentiates user reports',
      () async {
        final crowd = CrowdIntelService();
        await crowd.init();

        final bundled = await crowd.lookup('https://sbi-kyc-update.xyz/login');
        expect(bundled, isNotNull);
        expect(bundled!.status, equals('bundled_curated'));
        expect(bundled.confidence, greaterThanOrEqualTo(0.9));

        expect(crowd.isKnownThreat('com.mobile.spy'), isTrue);
        expect(crowd.isOfficialUpiHandle('shop@oksbi'), isTrue);
        expect(crowd.isOfficialUpiHandle('user@gmail.com'), isFalse);
        expect(crowd.isVerifiedBfsiHeader('AX-SBIINB'), isTrue);

        await crowd.reportThreat(
          rawValue: 'http://local-test-phish.invalid/claim',
          type: 'url',
          verdict: 'SCAM',
        );
        final reported = await crowd.lookup(
          'http://local-test-phish.invalid/claim',
        );
        expect(reported, isNotNull);
        expect(reported!.status, equals('user_reported'));
        expect(reported.confidence, lessThan(0.75));
      },
    );

    test(
      'AgenticInvestigator does not misclassify emails as UPI VPAs',
      () async {
        final investigator = AgenticInvestigator();
        final report = await investigator.investigate(
          rawInput: 'Reply sent from support@gmail.com and info@example.com',
          sender: 'info@example.com',
        );

        final ranUpiTool = report.auditTrace.any(
          (step) => step.toolName == 'verify_upi',
        );
        expect(ranUpiTool, isFalse);

        final upiReport = await investigator.investigate(
          rawInput: 'Pay via upi://pay?pa=merchant@ybl&pn=Merchant',
        );
        expect(
          upiReport.auditTrace.any((s) => s.toolName == 'verify_upi'),
          isTrue,
        );
      },
    );

    test(
      'ThreatGraphService persists nodes, edges, and SHA-256 chain across reload',
      () async {
        final graph = ThreatGraphService();
        graph.clear();

        graph.addOrUpdateNode(
          ThreatNode(
            id: 'url_1',
            type: ThreatNodeType.url,
            value: 'https://rtochallan-pay.com/challan.apk',
            threatScore: 95,
            firstSeen: DateTime.utc(2026, 11, 29),
            lastSeen: DateTime.utc(2026, 11, 29),
          ),
        );
        graph.addOrUpdateNode(
          ThreatNode(
            id: 'pkg_1',
            type: ThreatNodeType.apkPackage,
            value: 'challan.apk',
            threatScore: 95,
            firstSeen: DateTime.utc(2026, 11, 29),
            lastSeen: DateTime.utc(2026, 11, 29),
          ),
        );
        graph.addEdge(
          sourceNodeId: 'url_1',
          targetNodeId: 'pkg_1',
          relationship: 'drops-payload',
          timestamp: DateTime.utc(2026, 11, 29),
        );
        graph.recordEvidence(
          eventType: 'PERSISTENCE_TEST',
          payload: {'url': 'https://rtochallan-pay.com/challan.apk'},
        );
        await graph.saveToStorage();

        expect(graph.verifyChainIntegrity(), isTrue);

        // Verify raw serialized state reloads into ThreatGraphService
        final prefs = await SharedPreferences.getInstance();
        final savedJson = prefs.getString('safesignal_threat_graph_v1');
        expect(savedJson, isNotNull);

        graph.clear();
        await prefs.setString('safesignal_threat_graph_v1', savedJson!);
        await graph.loadFromStorage();

        expect(graph.nodes.containsKey('url_1'), isTrue);
        expect(graph.edges.length, equals(1));
        expect(graph.evidenceChain.length, equals(1));
        expect(graph.verifyChainIntegrity(), isTrue);
      },
    );

    test(
      'OnDeviceInferenceEngine outputs calibrated offline ML probabilities',
      () async {
        final engine = OnDeviceInferenceEngine();
        final scam = await engine.infer(
          prompt:
              'CBI Digital Arrest notice! Install https://rto.xyz/verify.apk immediately to avoid arrest.',
          systemPrompt: 'Security analyzer',
          taskType: 'sms',
        );
        final scamProb = scam.structuredJson!['mlProbability'] as double;
        expect(scamProb, greaterThan(0.7));
        expect(scam.structuredJson!['verdict'], equals('SCAM'));

        final clean = await engine.infer(
          prompt:
              'Dear Customer, your electricity bill of Rs 450 has been successfully paid. Ref: TXN12345.',
          systemPrompt: 'Security analyzer',
          taskType: 'sms',
        );
        final cleanProb = clean.structuredJson!['mlProbability'] as double;
        expect(cleanProb, lessThan(0.3));
        expect(clean.structuredJson!['verdict'], equals('SAFE'));
      },
    );

    test(
      'AiExpertService returns tailored context-aware advice for sms, device, and phone',
      () async {
        final expert = AiExpertService();
        final smsAdvice = await expert.explainWithExpert(
          domain: 'sms',
          context:
              'Risk score: 90/100. Fake e-Challan APK dropper https://evil.xyz/ch.apk',
          language: 'en',
        );
        expect(smsAdvice, contains('90/100'));
        expect(smsAdvice, contains('APK DROPPER'));

        final devAdvice = await expert.explainWithExpert(
          domain: 'device',
          context: 'USB debugging ADB enabled; accessibility abuser active',
          language: 'en',
        );
        expect(devAdvice, contains('ACCESSIBILITY'));
        expect(devAdvice, contains('USB DEBUGGING'));

        final phoneAdvice = await expert.explainWithExpert(
          domain: 'phone',
          context: 'Incoming call +92 VoIP spoof prefix detected',
          language: 'en',
        );
        expect(phoneAdvice, contains('INTERNATIONAL'));
      },
    );

    test(
      'AI Threat Copilot routes cyber questions properly, detects pasted scams, and saves history',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final notifier = container.read(chatProvider.notifier);

        // 1. Educational question must give rich Digital Arrest advisory (not generic 65% trap)
        await notifier.analyzeMessage('Digital Arrest kya hai?', language: 'hi');
        var messages = container.read(chatProvider);
        expect(messages.last.isUser, isFalse);
        final replyBlob = messages.last.text.isNotEmpty
            ? messages.last.text
            : '${messages.last.verdict?.scamType ?? ''} ${messages.last.verdict?.why.join(' ') ?? ''}';
        expect(replyBlob.toLowerCase(), contains('digital arrest'));
        expect(replyBlob.toLowerCase(), isNot(contains('unverified sanket')));

        // 2. Real pasted scam message must invoke multi-engine forensic verdict
        await notifier.analyzeMessage(
          'CBI Digital Arrest warrant! Transfer Rs 25000 to scam@oksbi or download https://sbi-kyc-update.xyz/app.apk immediately.',
          language: 'en',
        );
        messages = container.read(chatProvider);
        expect(messages.last.verdict, isNotNull);
        expect(messages.last.verdict!.verdict, equals('SCAM'));

        // 3. History must be persisted for HistoryScreen
        final prefs = await SharedPreferences.getInstance();
        final savedHistory = prefs.getStringList('chat_analysis_history') ?? [];
        expect(savedHistory.length, greaterThanOrEqualTo(2));
      },
    );

    test(
      'ApiConfigService manages toggles, key storage, and safe masking cleanly',
      () async {
        final cfg = ApiConfigService();
        await cfg.init(forceReload: true);
        await cfg.setKey(ApiProviderIds.gemini, 'AIzaSyTestSecretKey9876');
        expect(cfg.hasKeySync(ApiProviderIds.gemini), isTrue);
        expect(cfg.isHybridAiActiveSync, isTrue);
        expect(ApiConfigService.maskKey('AIzaSyTestSecretKey9876'), 'AIzaSy••••9876');

        await cfg.setHybridAiEnabled(false);
        expect(cfg.isHybridAiActiveSync, isFalse);
        await cfg.setHybridAiEnabled(true);
        await cfg.clearAllKeys();
        expect(cfg.configuredKeyCountSync, 0);
      },
    );

    test(
      'HibpService.checkPasswordPwned verifies k-anonymity SHA-1 prefix and suffix count',
      () async {
        const samplePwd = 'P@ssword123!';
        final sha1Hex =
            sha1.convert(utf8.encode(samplePwd)).toString().toUpperCase();
        final suffix = sha1Hex.substring(5);

        final mockDio = Dio();
        mockDio.httpClientAdapter = _MockIntelAdapter((options) async {
          expect(options.path, endsWith(sha1Hex.substring(0, 5)));
          return ResponseBody.fromString(
            '00000000000000000000000000000000000:2\r\n$suffix:4821\r\n',
            200,
            headers: {
              Headers.contentTypeHeader: ['text/plain'],
            },
          );
        });

        final leaks = await HibpService().checkPasswordPwned(
          samplePwd,
          customDio: mockDio,
        );
        expect(leaks, equals(4821));
      },
    );

    test(
      'UrlIntelligenceEngine integrates live URLhaus and RDAP domain age signals',
      () async {
        final recentDate = DateTime.now()
            .toUtc()
            .subtract(const Duration(days: 7))
            .toIso8601String();
        final mockDio = Dio();
        mockDio.httpClientAdapter = _MockIntelAdapter((options) async {
          final uriStr = options.uri.toString();
          if (uriStr.contains('urlhaus-api.abuse.ch')) {
            return ResponseBody.fromString(
              jsonEncode({'query_status': 'is_threat', 'threat': 'malware_download'}),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          if (uriStr.contains('rdap.org/domain/')) {
            return ResponseBody.fromString(
              jsonEncode({
                'events': [
                  {'eventAction': 'registration', 'eventDate': recentDate},
                ],
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          if (uriStr.contains('security.cloudflare-dns.com')) {
            return ResponseBody.fromString(
              jsonEncode({'Status': 0, 'Answer': [{'data': '1.2.3.4'}]}),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          return ResponseBody.fromString('', 404);
        });

        final res = await UrlIntelligenceEngine.analyze(
          'https://fresh-portal-drop.com/login',
          checkVirusTotal: false,
          customDio: mockDio,
        );
        expect(res.verdict, equals(UrlVerdict.dangerous));
        expect(res.domainChecks.any((c) => c.name.contains('URLhaus') && c.passed == false), isTrue);
        expect(res.domainChecks.any((c) => c.name.contains('RDAP Domain Age') && c.passed == false), isTrue);
      },
    );

    test(
      'VirusTotalService.queryFileHash detects MalwareBazaar binary SHA-256 hits',
      () async {
        const fakeSha256 =
            '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
        final mockDio = Dio();
        mockDio.httpClientAdapter = _MockIntelAdapter((options) async {
          expect(options.uri.toString(), contains('mb-api.abuse.ch'));
          return ResponseBody.fromString(
            jsonEncode({
              'query_status': 'ok',
              'data': [
                {
                  'signature': 'SpyNote.RAT',
                  'tags': ['apk', 'rat'],
                },
              ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        });

        final hit = await VirusTotalService.queryFileHash(
          fakeSha256,
          customDio: mockDio,
        );
        expect(hit.found, isTrue);
        expect(hit.malicious, isTrue);
        expect(hit.signature, equals('SpyNote.RAT'));
      },
    );
  });
}
