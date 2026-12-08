import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import '../../../../core/network/api_client.dart';
import '../../../../firebase_options.dart';
import '../../../auth/domain/entities/auth_user.dart';
import '../../../profile/domain/entities/personalization.dart';
import '../../domain/entities/assessment.dart';
import '../../domain/repositories/assessment_repository.dart';
import '../mappers/personalization_payload_mapper.dart';

class FirestoreAssessmentRepository implements AssessmentRepository {
  FirestoreAssessmentRepository({
    FirebaseFirestore? firestore,
    this.currentUserProvider,
    this.personalizationLoader,
    this.predictBurnoutOverride,
  }) : _customFirestore = firestore;

  final FirebaseFirestore? _customFirestore;
  FirebaseFirestore get _firestore => _customFirestore ?? FirebaseFirestore.instance;
  final AuthUser? Function()? currentUserProvider;
  final Future<Personalization?> Function(String userId)? personalizationLoader;
  final Future<Map<String, dynamic>?> Function(Map<String, dynamic> payload)?
      predictBurnoutOverride;

  Future<void> _ensureFirebase() async {
    if (Firebase.apps.isEmpty) {
      try {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
      } catch (e) {
        debugPrint('Auto-init Firebase warning: $e');
      }
    }
  }

  // Cache lokal dalam sesi aplikasi
  final Map<String, Assessment> _memoryCache = {};

  @override
  Future<Assessment?> getById(String id) async {
    if (_memoryCache.containsKey(id)) {
      return _memoryCache[id];
    }

    try {
      await _ensureFirebase();
      final doc = await _firestore.collection('assessments').doc(id).get();
      if (!doc.exists || doc.data() == null) {
        return null;
      }

      final data = doc.data()!;
      final assessment = _mapDocToAssessment(doc.id, data);
      _memoryCache[id] = assessment;
      return assessment;
    } catch (e) {
      debugPrint('FirestoreAssessmentRepository getById error: $e');
      return null;
    }
  }

  @override
  Future<Assessment> submit(Map<String, String> answers) async {
    final user = currentUserProvider?.call();
    final userId = user?.id ?? 'guest-user';
    final userName = user?.name ?? 'Pengguna Mobile';

    // 1. Ekstrak jawaban dari 7 pertanyaan survei (pertahankan null bila tidak diisi)
    final rawSleepQualityInput = answers['sleep_quality']?.trim();
    final parsedScreenHours = double.tryParse(answers['screen_hours'] ?? '');
    final parsedSleepHours = double.tryParse(answers['sleep_hours'] ?? '');
    final parsedCoffeeCups = int.tryParse(answers['coffee_cups'] ?? '');
    final rawActivityLoadInput = answers['activity_load']?.trim();
    final parsedMeditationMinutes =
        double.tryParse(answers['meditation_minutes'] ?? '');
    final parsedMoodRating = double.tryParse(answers['mood_rating'] ?? '');

    // Nilai aman untuk fallback heuristik lokal & ringkasan tampilan
    final rawSleepQuality = (rawSleepQualityInput != null &&
            rawSleepQualityInput.isNotEmpty)
        ? rawSleepQualityInput
        : 'Cukup';
    final screenHours = parsedScreenHours ?? 6.0;
    final sleepHours = parsedSleepHours ?? 7.0;
    final coffeeCups = parsedCoffeeCups ?? 2;
    final rawActivityLoad = (rawActivityLoadInput != null &&
            rawActivityLoadInput.isNotEmpty)
        ? rawActivityLoadInput
        : 'Sedang';
    final meditationMinutes = parsedMeditationMinutes ?? 10.0;
    final moodRating = parsedMoodRating ?? 65.0;

    // 2. Normalisasi format data survei (hanya untuk jawaban yang benar-benar diisi)
    final mappedSleepQualityApi = switch (rawSleepQualityInput) {
      'Buruk' => 'Poor',
      'Cukup' => 'Average',
      'Baik' => 'Good',
      'Sangat baik' => 'Excellent',
      _ => null,
    };

    final mappedStressLevelApi = switch (rawActivityLoadInput) {
      'Berat' => 'High',
      'Sedang' => 'Moderate',
      'Ringan' => 'Low',
      _ => null,
    };

    final mappedSleepQuality = mappedSleepQualityApi ?? 'Average';
    final mappedStressLevel = mappedStressLevelApi ?? 'Moderate';

    // 3. Muat data Personalisasi Profil & petakan ke kontrak payload ML/WebPBL
    Personalization? personalization;
    if (personalizationLoader != null && userId.isNotEmpty) {
      try {
        personalization = await personalizationLoader!(userId);
      } catch (e) {
        debugPrint('FirestoreAssessmentRepository personalizationLoader warning: $e');
      }
    }
    final mappedPersonalization = PersonalizationPayloadMapper.toApiPayload(
      personalization,
    );

    final now = DateTime.now();
    final personId = 'PID-MOB-${now.millisecondsSinceEpoch}';

    // 4. Siapkan payload API: hanya kirim field yang benar-benar diisi pengguna
    // agar atribut kosong diimputasi oleh SimpleImputer (mean/modus) di WebPBL.
    final payload = <String, dynamic>{
      'user_id': userId,
      'person_id': personId,
      'full_name': userName,
      'sleep_quality': ?mappedSleepQualityApi,
      'sleep_hours': ?parsedSleepHours,
      'screen_time_hours': ?parsedScreenHours,
      'coffee_cups_per_day': ?parsedCoffeeCups,
      'stress_level': ?mappedStressLevelApi,
      'meditation_minutes': ?parsedMeditationMinutes,
      'mood_score': ?parsedMoodRating,
      ...mappedPersonalization,
    };

    // 5. Minta inferensi ke API Machine Learning (dengan fallback lokal)
    double burnoutScore = 50.0;
    String burnoutRisk = 'Moderate';
    String recommendation = 'Jaga pola istirahat dan lakukan relaksasi secara rutin.';

    Map<String, dynamic>? apiResponse;
    try {
      apiResponse = predictBurnoutOverride != null
          ? await predictBurnoutOverride!(payload)
          : await ApiClient.instance.predictBurnout(payload);
    } catch (e) {
      debugPrint('ML prediction fallback heuristic error: $e');
    }

                                                                                                                                                                                                                                                                                                                                                                   if (apiResponse != null && apiResponse['evaluation'] != null) {
      final eval = apiResponse['evaluation'] as Map<String, dynamic>;
      burnoutScore = (eval['burnout_score'] as num?)?.toDouble() ?? 50.0;
      burnoutRisk = eval['burnout_risk']?.toString() ?? 'Moderate';
      final personalized = eval['personalized_recommendation']?.toString().trim();
      final fallbackRec = eval['ai_wellness_recommendation']?.toString().trim();
      if (personalized != null && personalized.isNotEmpty) {
        recommendation = personalized;
      } else if (fallbackRec != null && fallbackRec.isNotEmpty) {
        recommendation = fallbackRec;
      }
    } else {
      // Perhitungan Heuristic Cerdas AntiBurnout (Fallback)
      double calc = 45.0;
      if (mappedStressLevel == 'High') calc += 25.0;
      else if (mappedStressLevel == 'Moderate') calc += 10.0;
      else calc -= 15.0;

      if (sleepHours < 6.0) calc += 15.0;
      else if (sleepHours >= 7.5) calc -= 10.0;

      if (coffeeCups >= 4) calc += 8.0;
      if (screenHours >= 9.0) calc += 7.0;
      if (meditationMinutes >= 15.0) calc -= 8.0;

      burnoutScore = calc.clamp(5.0, 95.0);
      if (burnoutScore >= 70.0) {
        burnoutRisk = 'High';
        recommendation = 'Tingkat kelelahan kerja tinggi terdeteksi. Segera luangkan waktu untuk jeda dan pemulihan fisik & mental.';
      } else if (burnoutScore >= 40.0) {
        burnoutRisk = 'Moderate';
        recommendation = 'Mulai terindikasi kelelahan kerja. Disarankan untuk mengambil jeda berkala dan menjaga batasan kerja sehat.';
      } else {
        burnoutRisk = 'Low';
        recommendation = 'Kondisi kesehatan mental dan ritme kerjamu sangat baik. Pertahankan pola hidup sehat ini!';
      }
    }

    final riskLevel = switch (burnoutRisk.toLowerCase()) {
      'high' || 'tinggi' => RiskLevel.tinggi,
      'low' || 'rendah' => RiskLevel.rendah,
      _ => RiskLevel.sedang,
    };

    // 5. Bangun faktor penjelasan dinamis
    final factors = <AssessmentFactor>[];
    if (sleepHours < 6.5) {
      factors.add(AssessmentFactor(label: 'Durasi tidur kurang optimal ($sleepHours jam)'));
    }
    if (rawActivityLoad == 'Berat') {
      factors.add(const AssessmentFactor(label: 'Beban aktivitas dan stres harian tinggi'));
    }
    if (screenHours >= 8.0) {
      factors.add(AssessmentFactor(label: 'Paparan layar intensif ($screenHours jam)'));
    }
    if (coffeeCups >= 4) {
      factors.add(AssessmentFactor(label: 'Konsumsi kafein cukup tinggi ($coffeeCups cangkir)'));
    }
    if (meditationMinutes >= 15.0) {
      factors.add(const AssessmentFactor(label: 'Praktik relaksasi / meditasi sangat baik'));
    }
    if (factors.isEmpty) {
      factors.add(const AssessmentFactor(label: 'Aktivitas dan pola istirahat seimbang'));
    }

    // 6. Ringkasan jawaban survei
    final answerSummary = [
      AssessmentAnswerSummary(label: 'Kualitas tidur', value: rawSleepQuality),
      AssessmentAnswerSummary(label: 'Waktu layar', value: '$screenHours jam'),
      AssessmentAnswerSummary(label: 'Durasi tidur', value: '$sleepHours jam'),
      AssessmentAnswerSummary(label: 'Konsumsi kopi', value: '$coffeeCups cangkir'),
      AssessmentAnswerSummary(label: 'Beban aktivitas', value: rawActivityLoad),
      AssessmentAnswerSummary(label: 'Meditasi', value: '$meditationMinutes menit'),
      AssessmentAnswerSummary(label: 'Suasana hati', value: '${moodRating.toInt()}/100'),
    ];

    // 7. Simpan dokumen ke Cloud Firestore dengan proteksi Anti-Duplikasi
    String savedId = 'ASM-${now.millisecondsSinceEpoch}';

    // JIKA WebPBL berhasil menyimpan, gunakan ID dari WebPBL (ANTI-DUPLIKASI: TIDAK DOUBLE-INSERT)
    if (apiResponse != null &&
        apiResponse['data'] != null &&
        apiResponse['data']['id'] != null) {
      savedId = apiResponse['data']['id'].toString();
      debugPrint('FirestoreAssessmentRepository: Menggunakan dokumen dari WebPBL ($savedId) - Anti-Duplikasi Aktif.');
    } else {
      // JIKA WebPBL offline (Fallback Mode), baru Mobile yang menulis ke Firestore
      try {
        await _ensureFirebase();

        // Safety check anti-duplikasi lokal sebelum insert:
        bool isDuplicate = false;
        final recentQuery = await _firestore
            .collection('assessments')
            .where('user_id', isEqualTo: userId)
            .limit(5)
            .get();

        for (final doc in recentQuery.docs) {
          final d = doc.data();
          if (d['sleep_hours'] == sleepHours &&
              d['screen_time_hours'] == screenHours &&
              d['stress_level'] == mappedStressLevel &&
              d['coffee_cups_per_day'] == coffeeCups &&
              d['mood_score'] == moodRating) {
            // Data identik ditemukan! Gunakan dokumen ini alih-alih membuat duplikat
            savedId = doc.id;
            isDuplicate = true;
            debugPrint('FirestoreAssessmentRepository (Fallback): Data identik ditemukan ($savedId). Menghindari duplikasi.');
            break;
          }
        }

        if (!isDuplicate) {
          final docRef = await _firestore.collection('assessments').add({
            'user_id': userId,
            'person_id': personId,
            'full_name': userName,
            ...mappedPersonalization,
            'sleep_quality': mappedSleepQuality,
            'sleep_hours': sleepHours,
            'screen_time_hours': screenHours,
            'coffee_cups_per_day': coffeeCups,
            'stress_level': mappedStressLevel,
            'meditation_minutes': meditationMinutes,
            'mood_score': moodRating,
            'burnout_score': burnoutScore,
            'burnout_risk': burnoutRisk,
            'mental_health_status': burnoutRisk == 'High' ? 'Critical' : (burnoutRisk == 'Low' ? 'Healthy' : 'Needs Attention'),
            'ai_wellness_recommendation': recommendation,
            'personalized_recommendation': recommendation,
            'recommendation_source': 'mobile_offline_fallback',
            'created_at': FieldValue.serverTimestamp(),
          });
          savedId = docRef.id;
          debugPrint('FirestoreAssessmentRepository (Fallback): Berhasil menyimpan asesmen ke Firestore ($savedId)');
        }
      } catch (e) {
        debugPrint('FirestoreAssessmentRepository save error (fallback to local id): $e');
      }
    }

    final assessment = Assessment(
      id: savedId,
      riskLevel: riskLevel,
      takenAt: now,
      isExample: false,
      modelFactors: factors,
      answerSummary: answerSummary,
      aiRecommendation: recommendation,
    );

    _memoryCache[savedId] = assessment;
    return assessment;
  }

  Assessment _mapDocToAssessment(String docId, Map<String, dynamic> data) {
    final rawRisk = data['burnout_risk']?.toString().toLowerCase() ?? 'moderate';
    final riskLevel = switch (rawRisk) {
      'high' || 'tinggi' => RiskLevel.tinggi,
      'low' || 'rendah' => RiskLevel.rendah,
      _ => RiskLevel.sedang,
    };

    DateTime takenAt = DateTime.now();
    final rawDate = data['created_at'];
    if (rawDate is Timestamp) {
      takenAt = rawDate.toDate();
    } else if (rawDate is String) {
      takenAt = DateTime.tryParse(rawDate) ?? DateTime.now();
    }

    final sleepHours = (data['sleep_hours'] as num?)?.toDouble() ?? 7.0;
    final screenHours = (data['screen_time_hours'] as num?)?.toDouble() ?? 6.0;
    final coffeeCups = (data['coffee_cups_per_day'] as num?)?.toInt() ?? 2;
    final stressLevel = data['stress_level']?.toString() ?? 'Moderate';
    final personalizedRec = data['personalized_recommendation']?.toString().trim();
    final aiRecommendation = (personalizedRec != null && personalizedRec.isNotEmpty)
        ? personalizedRec
        : (data['ai_wellness_recommendation']?.toString() ??
            data['recommendation']?.toString());

    final factors = <AssessmentFactor>[
      if (stressLevel == 'High') const AssessmentFactor(label: 'Tingkat stres tergolong tinggi'),
      if (sleepHours < 6.5) AssessmentFactor(label: 'Durasi tidur kurang ($sleepHours jam)'),
      if (screenHours >= 8.0) AssessmentFactor(label: 'Waktu layar cukup tinggi ($screenHours jam)'),
      if (coffeeCups >= 4) AssessmentFactor(label: 'Konsumsi kafein tinggi ($coffeeCups cangkir)'),
    ];
    if (factors.isEmpty) {
      factors.add(const AssessmentFactor(label: 'Pola istirahat dan beban kerja terkendali'));
    }

    final answerSummary = [
      AssessmentAnswerSummary(label: 'Kualitas tidur', value: data['sleep_quality']?.toString() ?? 'Cukup'),
      AssessmentAnswerSummary(label: 'Durasi tidur', value: '$sleepHours jam'),
      AssessmentAnswerSummary(label: 'Waktu layar', value: '$screenHours jam'),
      AssessmentAnswerSummary(label: 'Konsumsi kopi', value: '$coffeeCups cangkir'),
      AssessmentAnswerSummary(label: 'Tingkat stres', value: stressLevel),
    ];

    return Assessment(
      id: docId,
      riskLevel: riskLevel,
      takenAt: takenAt,
      isExample: false,
      modelFactors: factors,
      answerSummary: answerSummary,
      aiRecommendation: aiRecommendation,
    );
  }
}

