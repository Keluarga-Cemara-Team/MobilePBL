import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/assessment/data/mappers/personalization_payload_mapper.dart';
import 'package:mobile/features/assessment/data/repositories/firestore_assessment_repository.dart';
import 'package:mobile/features/assessment/domain/entities/risk_level.dart';
import 'package:mobile/features/auth/domain/entities/auth_user.dart';
import 'package:mobile/features/profile/domain/entities/personalization.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PersonalizationPayloadMapper - Konversi IDR ke USD', () {
    test('Mengonversi angka IDR polos ke USD (default Rp16.000/USD)', () {
      expect(
        PersonalizationPayloadMapper.convertIdrToUsd('5000000', rate: 16000),
        312.5,
      );
      expect(
        PersonalizationPayloadMapper.convertIdrToUsd('16000000', rate: 16000),
        1000.0,
      );
    });

    test('Membersihkan pemisah ribuan titik/koma/simbol Rp sebelum konversi', () {
      expect(
        PersonalizationPayloadMapper.convertIdrToUsd('Rp 8.000.000', rate: 16000),
        500.0,
      );
      expect(
        PersonalizationPayloadMapper.convertIdrToUsd('4,800,000', rate: 16000),
        300.0,
      );
    });

    test('Menangani nilai nol, kosong, dan string tidak valid dengan aman (null untuk imputer)', () {
      expect(
        PersonalizationPayloadMapper.convertIdrToUsd('0', rate: 16000),
        0.0,
      );
      expect(
        PersonalizationPayloadMapper.convertIdrToUsd('', rate: 16000),
        isNull,
      );
      expect(
        PersonalizationPayloadMapper.convertIdrToUsd('abc', rate: 16000),
        isNull,
      );
    });
  });

  group('PersonalizationPayloadMapper - Perhitungan Usia dari birthDate', () {
    test('Menghitung usia akurat sebelum dan sesudah ulang tahun', () {
      final refDate = DateTime(2026, 6, 15);
      // Sudah ulang tahun di 2026
      expect(
        PersonalizationPayloadMapper.calculateAge(
          DateTime(2000, 1, 1),
          now: refDate,
        ),
        26.0,
      );
      // Belum ulang tahun di 2026
      expect(
        PersonalizationPayloadMapper.calculateAge(
          DateTime(2000, 12, 20),
          now: refDate,
        ),
        25.0,
      );
    });

    test('Clamp usia ke rentang validasi backend 15..100 dan null jika birthDate kosong', () {
      final refDate = DateTime(2026, 6, 15);
      expect(
        PersonalizationPayloadMapper.calculateAge(
          DateTime(2020, 1, 1),
          now: refDate,
        ),
        15.0,
      );
      expect(
        PersonalizationPayloadMapper.calculateAge(
          DateTime(1900, 1, 1),
          now: refDate,
        ),
        100.0,
      );
      expect(
        PersonalizationPayloadMapper.calculateAge(null, now: refDate),
        isNull,
      );
    });
  });

  group('PersonalizationPayloadMapper - Mapping 12 Field ke Kontrak ML', () {
    test('Memetakan seluruh 12 atribut Personalization Indonesia ke format ML Inggris & USD', () {
      final personalization = Personalization(
        birthDate: DateTime(2001, 5, 10),
        gender: 'Perempuan',
        country: 'Singapura',
        education: 'D4 / S1',
        occupation: 'Pelajar / Mahasiswa',
        employmentStatus: 'Magang',
        workLocation: 'Rumah',
        smoking: 'Ya',
        alcohol: 'Tidak',
        income: '6400000',
        familyMentalHealthHistory: 'Ya',
        professionalSupport: 'Ya',
      );

      final mapped = PersonalizationPayloadMapper.toApiPayload(
        personalization,
        now: DateTime(2026, 6, 15),
        idrToUsdRate: 16000,
      );

      expect(mapped['age'], 25.0);
      expect(mapped['gender'], 'Female');
      expect(mapped['country'], 'Singapore');
      expect(mapped['education_level'], 'Bachelor');
      expect(mapped['occupation'], 'Student');
      expect(mapped['employment_status'], 'Employed');
      expect(mapped['remote_work'], 'Yes');
      expect(mapped['smoking'], 'Yes');
      expect(mapped['alcohol_consumption'], 'No');
      expect(mapped['monthly_income_usd'], 400.0);
      expect(mapped['family_history_mental_illness'], 'Yes');
      expect(mapped['therapy_attendance'], 'Yes');
    });

    test('Memetakan variasi lokasi kerja, pendidikan, dan status kerja dengan benar', () {
      expect(PersonalizationPayloadMapper.mapRemoteWork('Kantor'), 'No');
      expect(PersonalizationPayloadMapper.mapRemoteWork('Hybrid'), 'Hybrid');
      expect(PersonalizationPayloadMapper.mapEducation('SMA / SMK / sederajat'), 'High School');
      expect(PersonalizationPayloadMapper.mapEducation('S2'), 'Master');
      expect(PersonalizationPayloadMapper.mapEducation('S3'), 'PhD');
      expect(
        PersonalizationPayloadMapper.mapEmploymentStatus('Bekerja mandiri', occupation: 'Freelancer'),
        'Freelancer',
      );
      expect(
        PersonalizationPayloadMapper.mapEmploymentStatus('Bekerja mandiri', occupation: 'Entrepreneur'),
        'Self-Employed',
      );
      expect(
        PersonalizationPayloadMapper.mapEmploymentStatus('', occupation: 'Student'),
        'Student',
      );
    });
  });

  group('Integrasi FirestoreAssessmentRepository + PersonalizationPayloadMapper', () {
    test('submit() menyertakan seluruh 12 field Personalization terpetakan ke payload API', () async {
      Map<String, dynamic>? capturedPayload;

      final repo = FirestoreAssessmentRepository(
        currentUserProvider: () => const AuthUser(
          id: 'uid-personal-1',
          email: 'user@example.com',
          name: 'Reza Tester',
        ),
        personalizationLoader: (_) async => Personalization(
          birthDate: DateTime(2002, 1, 1),
          gender: 'Laki-laki',
          country: 'Indonesia',
          education: 'D4 / S1',
          occupation: 'Karyawan',
          employmentStatus: 'Penuh waktu',
          workLocation: 'Kantor',
          smoking: 'Tidak',
          alcohol: 'Ya',
          income: '8000000',
          familyMentalHealthHistory: 'Tidak',
          professionalSupport: 'Ya',
        ),
        predictBurnoutOverride: (payload) async {
          capturedPayload = Map<String, dynamic>.from(payload);
          return {
            'status': 'success',
            'data': {'id': 'WEBPBL-TEST-99'},
            'evaluation': {
              'burnout_score': 62.5,
              'burnout_risk': 'Moderate',
              'ai_wellness_recommendation': 'Take Regular Breaks',
            },
          };
        },
      );

      final result = await repo.submit({
        'sleep_quality': 'Cukup',
        'sleep_hours': '6.0',
        'screen_hours': '8.5',
        'coffee_cups': '3',
        'activity_load': 'Sedang',
        'meditation_minutes': '10',
        'mood_rating': '55',
      });

      expect(result.id, 'WEBPBL-TEST-99');
      expect(result.riskLevel, RiskLevel.sedang);
      expect(capturedPayload, isNotNull);
      expect(capturedPayload!['monthly_income_usd'], 500.0);
      expect(capturedPayload!['gender'], 'Male');
      expect(capturedPayload!['country'], 'Indonesia');
      expect(capturedPayload!['education_level'], 'Bachelor');
      expect(capturedPayload!['occupation'], 'Employee');
      expect(capturedPayload!['employment_status'], 'Employed');
      expect(capturedPayload!['remote_work'], 'No');
      expect(capturedPayload!['smoking'], 'No');
      expect(capturedPayload!['alcohol_consumption'], 'Yes');
      expect(capturedPayload!['family_history_mental_illness'], 'No');
      expect(capturedPayload!['therapy_attendance'], 'Yes');
      expect((capturedPayload!['age'] as double), greaterThanOrEqualTo(20.0));
      expect(capturedPayload!.containsKey('work_hours_per_week'), isFalse);
    });

    test('submit() tidak menyertakan field hardcoded bila personalisasi kosong agar diimputasi WebPBL', () async {
      Map<String, dynamic>? capturedPayload;

      final repo = FirestoreAssessmentRepository(
        currentUserProvider: () => const AuthUser(
          id: 'uid-empty-personal',
          email: 'empty@example.com',
          name: 'Empty Personalization',
        ),
        personalizationLoader: (_) async => const Personalization(),
        predictBurnoutOverride: (payload) async {
          capturedPayload = Map<String, dynamic>.from(payload);
          return {
            'status': 'success',
            'data': {'id': 'WEBPBL-TEST-100'},
            'evaluation': {
              'burnout_score': 71.0,
              'burnout_risk': 'High',
              'ai_wellness_recommendation': 'Seek Professional Support',
            },
          };
        },
      );

      final result = await repo.submit({
        'sleep_quality': 'Buruk',
        'sleep_hours': '4.5',
        'screen_hours': '11.0',
        'coffee_cups': '5',
        'activity_load': 'Berat',
        'meditation_minutes': '0',
        'mood_rating': '25',
      });

      expect(result.id, 'WEBPBL-TEST-100');
      expect(result.riskLevel, RiskLevel.tinggi);
      expect(capturedPayload, isNotNull);
      expect(capturedPayload!['sleep_quality'], 'Poor');
      expect(capturedPayload!['stress_level'], 'High');
      expect(capturedPayload!.containsKey('work_hours_per_week'), isFalse);
      expect(capturedPayload!.containsKey('age'), isFalse);
      expect(capturedPayload!.containsKey('gender'), isFalse);
      expect(capturedPayload!.containsKey('monthly_income_usd'), isFalse);
      expect(capturedPayload!.containsKey('remote_work'), isFalse);
      expect(capturedPayload!.containsKey('smoking'), isFalse);
      expect(capturedPayload!.containsKey('alcohol_consumption'), isFalse);
      expect(capturedPayload!.containsKey('family_history_mental_illness'), isFalse);
      expect(capturedPayload!.containsKey('therapy_attendance'), isFalse);
    });
  });
}
