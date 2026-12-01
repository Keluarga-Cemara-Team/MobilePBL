import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mobile/core/storage/secure_storage.dart';
import 'package:mobile/features/auth/data/repositories/firestore_auth_repository.dart';
import 'package:mobile/features/auth/di/auth_providers.dart';
import 'package:mobile/features/auth/presentation/controllers/auth_controller.dart';
import 'package:mobile/features/auth/presentation/controllers/auth_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SecureTokenStorage.instance.resetMemoryCacheForTest();
  });

  group('Session & Token Persistence (Google Sign-In / Cold Start)', () {
    test('saveSession menyimpan token dan cached user ke persistent storage & bertahan setelah cold start', () async {
      final saved = await SecureTokenStorage.instance.saveSession(
        accessToken: 'google-firebase-id-token-xyz',
        refreshToken: 'refresh-google-uid-001',
        userJson: {
          'id': 'google-uid-001',
          'email': 'reza.google@gmail.com',
          'name': 'Reza Google',
          'photo_url': 'https://example.com/avatar.png',
        },
      );

      expect(saved, isTrue);

      // Simulasi aplikasi ditutup dan dibuka ulang (memory cache kosong, SharedPreferences tetap ada)
      SecureTokenStorage.instance.resetMemoryCacheForTest();

      final freshRepo = FirestoreAuthRepository();
      final restoredUser = await freshRepo.getCurrentUser();
      final restoredTokens = await SecureTokenStorage.instance.getTokens();

      expect(restoredUser, isNotNull);
      expect(restoredUser!.id, 'google-uid-001');
      expect(restoredUser.email, 'reza.google@gmail.com');
      expect(restoredUser.name, 'Reza Google');
      expect(restoredUser.photoUrl, 'https://example.com/avatar.png');

      expect(restoredTokens, isNotNull);
      expect(restoredTokens!.accessToken, 'google-firebase-id-token-xyz');
      expect(restoredTokens.refreshToken, 'refresh-google-uid-001');
      expect(restoredTokens.isExpired, isFalse);
    });

    test('getCurrentUser otomatis memulihkan token jika cached user ada tetapi token sempat kosong', () async {
      await SecureTokenStorage.instance.saveCachedUser({
        'id': 'google-uid-legacy',
        'email': 'legacy.google@gmail.com',
        'name': 'Legacy Google User',
        'photo_url': null,
      });

      // Simulasi cold start
      SecureTokenStorage.instance.resetMemoryCacheForTest();

      final repo = FirestoreAuthRepository();
      final restoredUser = await repo.getCurrentUser();
      final restoredAccessToken = await SecureTokenStorage.instance.getAccessToken();

      expect(restoredUser, isNotNull);
      expect(restoredUser!.id, 'google-uid-legacy');
      expect(restoredAccessToken, isNotNull);
      expect(restoredAccessToken, isNotEmpty);
    });

    test('login fallback menyimpan token dan cached user sehingga sesi bertahan saat cold start', () async {
      final repo1 = FirestoreAuthRepository();
      final loggedIn = await repo1.login(
        email: 'dummy@example.com',
        password: '123456',
      );
      expect(loggedIn.id, 'dummy-user-id');

      // Simulasi tutup dan buka ulang aplikasi
      SecureTokenStorage.instance.resetMemoryCacheForTest();
      final repo2 = FirestoreAuthRepository();
      final restored = await repo2.getCurrentUser();
      final token = await SecureTokenStorage.instance.getAccessToken();

      expect(restored, isNotNull);
      expect(restored!.email, 'dummy@example.com');
      expect(token, 'dummy-access-token-123');
    });

    test('AuthController memulihkan status authenticated secara otomatis saat app dibuka ulang', () async {
      await SecureTokenStorage.instance.saveSession(
        accessToken: 'google-token-abc',
        refreshToken: 'refresh-google-uid-002',
        userJson: {
          'id': 'google-uid-002',
          'email': 'user.google@gmail.com',
          'name': 'Google User',
          'photo_url': null,
        },
      );

      // Simulasi cold start dengan ProviderContainer baru
      SecureTokenStorage.instance.resetMemoryCacheForTest();
      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(FirestoreAuthRepository()),
        ],
      );
      addTearDown(container.dispose);

      // Picu build AuthController dan tunggu restoreSession selesai
      container.read(authControllerProvider);
      await container.read(authControllerProvider.notifier).restoreSession();

      final authState = container.read(authControllerProvider);
      expect(authState.status, AuthStatus.authenticated);
      expect(authState.user?.id, 'google-uid-002');
      expect(authState.user?.email, 'user.google@gmail.com');
    });

    test('logout menghapus token dan cached user sehingga cold start berikutnya unauthenticated', () async {
      await SecureTokenStorage.instance.saveSession(
        accessToken: 'google-token-to-clear',
        refreshToken: 'refresh-to-clear',
        userJson: {
          'id': 'google-uid-003',
          'email': 'logout.google@gmail.com',
          'name': 'Logout User',
          'photo_url': null,
        },
      );

      final repo = FirestoreAuthRepository();
      await repo.logout();

      // Simulasi cold start setelah logout
      SecureTokenStorage.instance.resetMemoryCacheForTest();
      final tokensAfter = await SecureTokenStorage.instance.getTokens();
      final cachedAfter = await SecureTokenStorage.instance.getCachedUser();

      expect(tokensAfter, isNull);
      expect(cachedAfter, isNull);
    });
  });
}
