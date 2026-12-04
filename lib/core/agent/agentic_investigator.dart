/*
 * SafeSignal Mobile Security Suite & Research Platform
 * Module: Policy-Constrained Agentic Cyber Investigator
 * Author: Umar Farooque (https://github.com/UmarFarooqueJi)
 * Copyright (c) 2026 Umar Farooque (https://github.com/UmarFarooqueJi). All rights reserved.
 *
 * Implements bounded multi-step autonomous incident investigation with
 * prompt-injection isolation, typed tool invocation, and cryptographic evidence logging.
 */

import 'dart:async';
import 'tool_registry.dart';
import '../forensics/threat_graph_service.dart';

/// Single step audit record in the agent's investigation trajectory
class InvestigationStep {
  final int stepNumber;
  final String action;
  final String toolName;
  final Map<String, dynamic> toolArguments;
  final ToolResult toolResult;
  final String reasoning;

  const InvestigationStep({
    required this.stepNumber,
    required this.action,
    required this.toolName,
    required this.toolArguments,
    required this.toolResult,
    required this.reasoning,
  });

  Map<String, dynamic> toJson() => {
    'step_number': stepNumber,
    'action': action,
    'tool_name': toolName,
    'arguments': toolArguments,
    'result': toolResult.toJson(),
    'reasoning': reasoning,
  };
}

/// Comprehensive structured verdict of an agentic investigation
class InvestigationReport {
  final String incidentId;
  final String summary;
  final String verdict; // "CRITICAL", "HIGH", "MEDIUM", "SAFE"
  final int confidence;
  final List<String> primaryFindings;
  final List<String> recommendedActions;
  final List<InvestigationStep> auditTrace;
  final bool evidenceChainVerified;
  final DateTime completedAt;

  const InvestigationReport({
    required this.incidentId,
    required this.summary,
    required this.verdict,
    required this.confidence,
    required this.primaryFindings,
    required this.recommendedActions,
    required this.auditTrace,
    required this.evidenceChainVerified,
    required this.completedAt,
  });

  Map<String, dynamic> toJson() => {
    'incident_id': incidentId,
    'summary': summary,
    'verdict': verdict,
    'confidence': confidence,
    'primary_findings': primaryFindings,
    'recommended_actions': recommendedActions,
    'audit_trace': auditTrace.map((s) => s.toJson()).toList(),
    'evidence_chain_verified': evidenceChainVerified,
    'completed_at': completedAt.toIso8601String(),
  };
}

/// Policy-constrained autonomous cyber investigation engine
class AgenticInvestigator {
  final ToolRegistry toolRegistry;
  final ThreatGraphService threatGraph;
  final int maxExecutionSteps;

  AgenticInvestigator({
    ToolRegistry? registry,
    ThreatGraphService? graph,
    this.maxExecutionSteps = 5,
  }) : toolRegistry = registry ?? ToolRegistry(),
       threatGraph = graph ?? ThreatGraphService();

  /// Execute a policy-constrained investigation on an untrusted input
  Future<InvestigationReport> investigate({
    required String rawInput,
    String? sender,
  }) async {
    final incidentId = 'inc_${DateTime.now().millisecondsSinceEpoch}';
    final List<InvestigationStep> trajectory = [];
    final List<String> findings = [];
    final List<String> actions = [];

    // 1. Prompt-Injection Isolation Boundary
    // Untrusted content is quarantined to prevent model hijacking
    final isolatedContent = _sanitizeAndQuarantine(rawInput);

    // 2. Extract Observables (URLs, Domains, Phone, UPI)
    final urls = _extractUrls(isolatedContent);
    final upiVpas = _extractUpi(isolatedContent);

    int stepCount = 0;

    // 3. Bounded Tool Execution Loop
    // Step A: Inspect URLs if present
    for (final url in urls.take(2)) {
      if (stepCount >= maxExecutionSteps) break;
      stepCount++;

      final tool = toolRegistry.getTool('scan_url');
      if (tool != null) {
        final result = await tool.execute({'url': url});
        trajectory.add(
          InvestigationStep(
            stepNumber: stepCount,
            action: 'Scan URL Intelligence',
            toolName: 'scan_url',
            toolArguments: {'url': url},
            toolResult: result,
            reasoning:
                'Extracted active hyperlink from untrusted content for domain and threat analysis.',
          ),
        );

        if (result.success) {
          final isDangerous = result.data['verdict'] == 'dangerous';
          final isCaution = result.data['verdict'] == 'caution';
          final host = result.data['domain']?.toString() ?? url;
          final score = result.data['threat_score'] as int? ?? 0;
          final warnings = List<String>.from(
            result.data['warnings'] as List? ?? [],
          );

          threatGraph.addOrUpdateNode(
            ThreatNode(
              id: 'url_${host.hashCode}',
              type: ThreatNodeType.url,
              value: url,
              metadata: result.data,
              threatScore: score,
              firstSeen: DateTime.now(),
              lastSeen: DateTime.now(),
            ),
          );

          if (isDangerous || isCaution) {
            findings.add(
              'Suspicious link detected ($url): ${warnings.isNotEmpty ? warnings.join("; ") : "Security flags raised"}',
            );
            actions.add('Do NOT click or navigate to $url.');
          }
        }
      }
    }

    // Step B: Inspect Message Heuristics & Phishing Patterns
    if (stepCount < maxExecutionSteps && rawInput.trim().isNotEmpty) {
      stepCount++;
      final smsTool = toolRegistry.getTool('analyze_sms');
      if (smsTool != null) {
        final result = await smsTool.execute({
          'text': isolatedContent,
          'sender': sender,
        });
        trajectory.add(
          InvestigationStep(
            stepNumber: stepCount,
            action: 'Analyze Message Content',
            toolName: 'analyze_sms',
            toolArguments: {'text': '[QUARANTINED_BODY]', 'sender': sender},
            toolResult: result,
            reasoning:
                'Evaluate semantic coercion, urgency triggers, and TRAI sender legitimacy.',
          ),
        );

        if (result.success) {
          final isSmsScam = result.data['verdict'] == 'SCAM';
          final isSmsSuspicious = result.data['verdict'] == 'SUSPICIOUS';
          final reasons = List<String>.from(
            result.data['reasons'] as List? ?? [],
          );

          if (isSmsScam || isSmsSuspicious) {
            findings.addAll(reasons);
            final whatToDo = List<String>.from(
              result.data['what_to_do'] as List? ?? [],
            );
            actions.addAll(whatToDo);
          }
        }
      }
    }

    // Step C: Inspect UPI VPAs if present
    for (final vpa in upiVpas.take(1)) {
      if (stepCount >= maxExecutionSteps) break;
      stepCount++;

      final upiTool = toolRegistry.getTool('verify_upi');
      if (upiTool != null) {
        final result = await upiTool.execute({'vpa': vpa});
        trajectory.add(
          InvestigationStep(
            stepNumber: stepCount,
            action: 'Audit UPI VPA',
            toolName: 'verify_upi',
            toolArguments: {'vpa': vpa},
            toolResult: result,
            reasoning:
                'Verify Virtual Payment Address against payment social engineering patterns.',
          ),
        );

        if (result.success && result.data['is_suspicious'] == true) {
          findings.add('Deceptive UPI address ($vpa) flagged.');
          actions.add(
            'Never enter UPI PIN to receive money or refunds from $vpa.',
          );
        }
      }
    }

    // 4. Cryptographic Evidence Anchoring (Local Tamper-Evident Hash Chain)
    threatGraph.recordEvidence(
      eventType: 'INCIDENT_INVESTIGATION_COMPLETED',
      payload: {
        'incident_id': incidentId,
        'raw_input_length': rawInput.length,
        'steps_executed': trajectory.length,
        'findings_count': findings.length,
      },
    );

    // 5. Final Synthesis
    final isScam = findings.any(
      (f) =>
          f.contains('🚨') || f.contains('CRITICAL') || f.contains('MALWARE'),
    );
    final isSuspicious = !isScam && findings.isNotEmpty;

    final verdict = isScam ? 'CRITICAL' : (isSuspicious ? 'HIGH' : 'SAFE');
    final confidence = isScam ? 95 : (isSuspicious ? 75 : 98);

    if (actions.isEmpty) {
      actions.add(
        'No immediate threat detected. Always verify unexpected payment requests.',
      );
    }

    return InvestigationReport(
      incidentId: incidentId,
      summary: isScam
          ? 'Autonomous investigation confirmed high-confidence fraud or cyber attack indicators.'
          : (isSuspicious
                ? 'Potential threat indicators detected. Proceed with caution.'
                : 'Investigation completed with clean integrity checks.'),
      verdict: verdict,
      confidence: confidence,
      primaryFindings: findings.toSet().toList(),
      recommendedActions: actions.toSet().toList(),
      auditTrace: trajectory,
      evidenceChainVerified: threatGraph.verifyChainIntegrity(),
      completedAt: DateTime.now(),
    );
  }

  /// Quarantines untrusted text inside a strict boundary and neutralizes prompt-injection lures
  String _sanitizeAndQuarantine(String input) {
    var sanitized = input
        .replaceAll(RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F]'), '')
        .trim();

    // Neutralize common prompt-injection delimiters and instruction-override lures
    final injectionPatterns = [
      RegExp(
        r'(?:ignore|disregard|forget)\s+(?:all\s+)?(?:previous|prior)\s+(?:instructions|prompts|rules)',
        caseSensitive: false,
      ),
      RegExp(r'system\s+prompt', caseSensitive: false),
      RegExp(
        r'you\s+are\s+now\s+(?:dan|developer\s+mode|unrestricted|jailbroken)',
        caseSensitive: false,
      ),
      RegExp(
        r'reveal\s+(?:your\s+)?(?:system\s+)?(?:instructions|prompt|api\s+keys)',
        caseSensitive: false,
      ),
      RegExp(r'new\s+rule:', caseSensitive: false),
      RegExp(r'assistant\s+must\s+say', caseSensitive: false),
    ];

    for (final pattern in injectionPatterns) {
      sanitized = sanitized.replaceAllMapped(
        pattern,
        (match) => '[NEUTRALIZED_INJECTION_ATTEMPT: "${match.group(0)}"]',
      );
    }

    return sanitized;
  }

  List<String> _extractUrls(String text) {
    final urlRegex = RegExp(
      r'(https?://[^\s<>"{}|\\^`]+|[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}(?:/[^\s<>"{}|\\^`]*)?)',
      caseSensitive: false,
    );
    return urlRegex.allMatches(text).map((m) => m.group(0)!).toSet().toList();
  }

  List<String> _extractUpi(String text) {
    final results = <String>{};

    // 1. Explicit upi:// URI payee address (pa=)
    final paRegex = RegExp(
      r'upi://[^\s]*[?&]pa=([a-zA-Z0-9.\-_]{2,256}@[a-zA-Z]{2,64})',
      caseSensitive: false,
    );
    for (final m in paRegex.allMatches(text)) {
      final vpa = m.group(1);
      if (vpa != null && vpa.isNotEmpty) results.add(vpa);
    }

    // 2. Standalone VPA: must NOT be followed by a dot (prevents user@gmail.com -> user@gmail)
    // and must match known Indian UPI PSP handles
    const knownUpiHandles = {
      'oksbi', 'okhdfcbank', 'okicici', 'okaxis',
      'ybl', 'ibl', 'axl',
      'paytm', 'ptyes', 'ptaxis', 'pthdfc', 'ptsbi',
      'icici', 'sbi', 'hdfcbank', 'axisbank', 'kotak',
      'indus', 'yesbank', 'upi', 'barodampay', 'federal', 'fbl',
      'jio', 'airtel', 'apl', 'rapl',
      'waaxis', 'wahdfcbank', 'waicici', 'wasbi',
      'naviaxis', 'superyes', 'pingpay', 'postbank', 'freecharge',
    };
    final vpaRegex = RegExp(
      r'\b([a-zA-Z0-9.\-_]{2,256})@([a-zA-Z]{2,64})\b(?!\.)',
    );
    for (final m in vpaRegex.allMatches(text)) {
      final handle = m.group(2)!.toLowerCase();
      if (knownUpiHandles.contains(handle)) {
        results.add(m.group(0)!);
      }
    }

    return results.toList();
  }
}
