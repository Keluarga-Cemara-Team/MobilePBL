import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../assessment/di/assessment_providers.dart';
import '../../../assessment/domain/entities/assessment.dart';
import '../../../history/presentation/controllers/history_controller.dart';

final dashboardAssessmentsProvider = Provider<List<Assessment>>((ref) {
  final sessionAssessments = ref.watch(assessmentSessionCacheProvider);
  final historyState = ref.watch(historyControllerProvider);
  final historyItems = historyState.items;

  // 1. Kumpulkan seluruh asesmen riil (dari riwayat Firestore & cache sesi)
  final realMap = <String, Assessment>{};

  // Dari riwayat Firestore pengguna
  for (final item in historyItems) {
    final isDemo = item.id.startsWith('demo-') ||
        item.id == '1' ||
        item.id == '2' ||
        item.id == '3' ||
        item.id == '4';
    if (isDemo) continue;
    realMap[item.id] = Assessment(
      id: item.id,
      riskLevel: item.riskLevel,
      takenAt: item.takenAt,
      isExample: false,
    );
  }

  // Dari sesi aktif (menimpa dengan data lengkap modelFactors & answerSummary)
  for (final sessionItem in sessionAssessments.values) {
    if (sessionItem.isExample) continue;
    realMap[sessionItem.id] = sessionItem;
  }

  // 2. Urutkan dari yang terbaru; kembalikan list kosong jika akun belum punya asesmen riil
  final realAssessments = realMap.values.toList()
    ..sort((a, b) => b.takenAt.compareTo(a.takenAt));

  return List.unmodifiable(realAssessments);
});

final latestAssessmentProvider = Provider<Assessment?>((ref) {
  final assessments = ref.watch(dashboardAssessmentsProvider);
  return assessments.isEmpty ? null : assessments.first;
});
