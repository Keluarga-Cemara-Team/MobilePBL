import '../../../../core/config/app_config.dart';
import '../../../profile/domain/entities/personalization.dart';

/// Memetakan 12 atribut pada [Personalization] (UI Bahasa Indonesia & IDR)
/// ke format payload JSON yang sesuai dengan kontrak WebPBL (`RespondentAssessment`)
/// dan MachineLearningPBL (`model_metadata.json`).
class PersonalizationPayloadMapper {
  PersonalizationPayloadMapper._();

  static const double defaultAge = 25.0;
  static const double minValidAge = 15.0;
  static const double maxValidAge = 100.0;
  static const double defaultMonthlyIncomeUsd = 1500.0;

  /// Mengonversi seluruh 12 field [Personalization] menjadi pasangan key-value
  /// siap kirim ke endpoint `/assessment/api/predict`.
  static Map<String, dynamic> toApiPayload(
    Personalization? personalization, {
    DateTime? now,
    double? idrToUsdRate,
  }) {
    final p = personalization ?? const Personalization();
    final rate = idrToUsdRate ?? AppConfig.idrToUsdRate;
    final mappedOccupation = mapOccupation(p.occupation);

    return {
      'age': calculateAge(p.birthDate, now: now),
      'gender': mapGender(p.gender),
      'country': mapCountry(p.country),
      'education_level': mapEducation(p.education),
      'occupation': mappedOccupation,
      'employment_status': mapEmploymentStatus(
        p.employmentStatus,
        occupation: mappedOccupation,
      ),
      'remote_work': mapRemoteWork(p.workLocation),
      'smoking': mapYesNo(p.smoking),
      'alcohol_consumption': mapYesNo(p.alcohol),
      'monthly_income_usd': convertIdrToUsd(p.income, rate: rate),
      'family_history_mental_illness': mapYesNo(p.familyMentalHealthHistory),
      'therapy_attendance': mapYesNo(p.professionalSupport),
    };
  }

  /// Menghitung usia dalam tahun (double) dari [birthDate], di-clamp ke rentang
  /// validasi backend (`15.0..100.0`). Mengembalikan [defaultAge] jika kosong.
  static double calculateAge(DateTime? birthDate, {DateTime? now}) {
    if (birthDate == null) return defaultAge;
    final ref = now ?? DateTime.now();
    var years = ref.year - birthDate.year;
    final hasHadBirthdayThisYear =
        ref.month > birthDate.month ||
        (ref.month == birthDate.month && ref.day >= birthDate.day);
    if (!hasHadBirthdayThisYear) {
      years -= 1;
    }
    return years.toDouble().clamp(minValidAge, maxValidAge).toDouble();
  }

  /// Mengonversi input pendapatan bulanan (IDR) menjadi USD (dibulatkan 2 desimal).
  /// Mendukung pemisah ribuan seperti `"5.000.000"`, `"5,000,000"`, atau `"Rp 5.000.000"`.
  /// Mengembalikan [defaultMonthlyIncomeUsd] jika input kosong atau tidak valid.
  static double convertIdrToUsd(String rawIdr, {double? rate}) {
    final effectiveRate = (rate != null && rate > 0)
        ? rate
        : AppConfig.idrToUsdRate;
    final trimmed = rawIdr.trim();
    if (trimmed.isEmpty) return defaultMonthlyIncomeUsd;

    // Bersihkan karakter non-digit (titik, koma, spasi, simbol "Rp")
    final digitsOnly = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    if (digitsOnly.isEmpty) return defaultMonthlyIncomeUsd;

    final idrAmount = double.tryParse(digitsOnly);
    if (idrAmount == null || idrAmount < 0) return defaultMonthlyIncomeUsd;

    final usd = idrAmount / effectiveRate;
    return double.parse(usd.toStringAsFixed(2));
  }

  static String mapGender(String raw) {
    return switch (raw.trim().toLowerCase()) {
      'perempuan' || 'female' => 'Female',
      'laki-laki' || 'male' => 'Male',
      'lainnya' || 'other' => 'Other',
      _ => 'Male',
    };
  }

  static String mapCountry(String raw) {
    return switch (raw.trim().toLowerCase()) {
      'indonesia' => 'Indonesia',
      'malaysia' => 'Malaysia',
      'singapura' || 'singapore' => 'Singapore',
      'thailand' => 'Thailand',
      'filipina' || 'philippines' => 'Philippines',
      'vietnam' => 'Vietnam',
      'lainnya' || 'other' => 'Other',
      '' => 'Indonesia',
      _ => raw.trim(),
    };
  }

  static String mapEducation(String raw) {
    return switch (raw.trim().toLowerCase()) {
      'sd / sederajat' ||
      'smp / sederajat' ||
      'sma / smk / sederajat' ||
      'high school' => 'High School',
      'diploma' => 'Diploma',
      'd4 / s1' || 'bachelor' => 'Bachelor',
      's2' || 'master' => 'Master',
      's3' || 'phd' => 'PhD',
      _ => 'Bachelor',
    };
  }

  static String mapOccupation(String raw) {
    return switch (raw.trim().toLowerCase()) {
      'pelajar / mahasiswa' || 'student' => 'Student',
      'karyawan' || 'employee' => 'Employee',
      'wirausaha' || 'entrepreneur' => 'Entrepreneur',
      'freelancer' => 'Freelancer',
      'mengurus rumah tangga' || 'homemaker' => 'Homemaker',
      'belum bekerja' || 'unemployed' => 'Unemployed',
      'lainnya' || 'other' => 'Other',
      '' => 'Student',
      _ => raw.trim(),
    };
  }

  static String mapEmploymentStatus(String raw, {String? occupation}) {
    final normalized = raw.trim().toLowerCase();
    if (normalized.isEmpty) {
      if (occupation == 'Student') return 'Student';
      if (occupation == 'Freelancer') return 'Freelancer';
      if (occupation == 'Unemployed') return 'Unemployed';
      return 'Employed';
    }
    return switch (normalized) {
      'penuh waktu' ||
      'paruh waktu' ||
      'kontrak' ||
      'magang' ||
      'employed' => 'Employed',
      'bekerja mandiri' || 'self-employed' =>
        occupation == 'Freelancer' ? 'Freelancer' : 'Self-Employed',
      'freelancer' => 'Freelancer',
      'student' => 'Student',
      'tidak bekerja' || 'unemployed' => 'Unemployed',
      _ => 'Employed',
    };
  }

  static String mapRemoteWork(String raw) {
    return switch (raw.trim().toLowerCase()) {
      'rumah' || 'yes' || 'remote' => 'Yes',
      'kantor' || 'no' || 'onsite' => 'No',
      'hybrid' => 'Hybrid',
      _ => 'Hybrid',
    };
  }

  static String mapYesNo(String raw) {
    return switch (raw.trim().toLowerCase()) {
      'ya' || 'yes' || 'true' => 'Yes',
      'tidak' || 'no' || 'false' => 'No',
      _ => 'No',
    };
  }
}
