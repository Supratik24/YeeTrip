import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:mocktail/mocktail.dart';
import 'package:yeetrip/core/auth/auth_models.dart';
import 'package:yeetrip/core/auth/auth_providers.dart';
import 'package:yeetrip/core/auth/auth_service.dart';
import 'package:yeetrip/core/auth/auth_storage.dart';
import 'package:yeetrip/core/auth/profile_migration_service.dart';
import 'package:yeetrip/data/local/app_database.dart' hide Traveler;
import 'package:yeetrip/data/providers.dart';
import 'package:yeetrip/features/auth/presentation/widgets/auth_modal.dart';
import 'package:yeetrip/features/auth/presentation/widgets/edit_profile_dialog.dart';
import 'package:yeetrip/features/settings/presentation/screens/settings_screen.dart';
import 'package:yeetrip/features/trips/domain/trip_model.dart';

class _FakeMigrationService extends ProfileMigrationService {
  _FakeMigrationService(super.db);

  @override
  Future<ProfileMigrationReport> linkProfileToLocalTrips(UserProfile user) async {
    return const ProfileMigrationReport(
      tripsInspected: 1,
      travelersLinked: 1,
      upisUpdated: 1,
    );
  }
}

class _MockGoogleAccount extends Mock implements GoogleSignInAccount {}

class _FakeWidgetAuthBackend implements AuthBackend {
  final Map<String, ({String password, AuthUserSnapshot user})> _users = {};
  final Set<String> resetSent = {};
  AuthUserSnapshot? _current;

  @override
  AuthUserSnapshot? get currentUser => _current;

  @override
  Future<String?> getIdToken({bool forceRefresh = false}) async =>
      _current != null ? 'widget-test-id-token' : null;

  @override
  Future<AuthUserSnapshot> createUserWithEmailAndPassword({
    required String email,
    required String password,
    String? displayName,
  }) async {
    final user = AuthUserSnapshot(
      uid: 'fb_${_users.length + 1}',
      displayName: displayName,
      email: email,
      createdAt: DateTime.utc(2026, 12, 8),
    );
    _users[email] = (password: password, user: user);
    _current = user;
    return user;
  }

  @override
  Future<AuthUserSnapshot> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    final rec = _users[email];
    if (rec == null || rec.password != password) {
      throw const AuthException(
        'Incorrect email or password. Please verify your credentials.',
      );
    }
    _current = rec.user;
    return rec.user;
  }

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {
    resetSent.add(email);
  }

  @override
  Future<PhoneBackendOutcome> verifyPhoneNumber({
    required String phoneNumber,
    int? forceResendingToken,
  }) async {
    return const PhoneBackendOutcome(verificationId: 'ver-91', resendToken: 1);
  }

  @override
  Future<AuthUserSnapshot> signInWithPhoneCredential({
    required String verificationId,
    required String smsCode,
    String? displayName,
  }) async {
    if (smsCode != '654321') {
      throw const AuthException(
        'Incorrect 6-digit OTP. Please check the SMS code and try again.',
      );
    }
    final user = AuthUserSnapshot(
      uid: 'fb_phone_1',
      displayName: displayName,
      phoneNumber: '+919876543210',
      createdAt: DateTime.utc(2026, 12, 8),
    );
    _current = user;
    return user;
  }

  @override
  Future<AuthUserSnapshot> signInWithGoogleCredential({
    required String idToken,
    String? accessToken,
    String? displayName,
  }) async {
    final user = AuthUserSnapshot(
      uid: 'fb_google_1',
      displayName: displayName ?? 'Supratik',
      email: 'supratik@gmail.com',
      createdAt: DateTime.utc(2026, 12, 8),
    );
    _current = user;
    return user;
  }

  @override
  Future<void> updateDisplayName(String displayName) async {}

  @override
  Future<void> signOut() async {
    _current = null;
  }
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  final trip = TripWithDetails(
    id: 'trip-1',
    name: 'Goa Weekend 🌴',
    totalBudgetPaise: 5000000,
    days: 4,
    currency: 'INR',
    createdAt: DateTime.now(),
    travelers: const [
      Traveler(id: 't-1', tripId: 'trip-1', name: 'Aarav'),
    ],
    categoryAllocations: const {
      'Stay': 30,
      'Food': 25,
      'Transport': 20,
      'Activities': 15,
      'Shopping': 5,
      'Buffer': 5,
    },
    totalSpentPaise: 100000,
  );

  group('AuthModal UI Tests', () {
    testWidgets('Google tab uses real OAuth without manual email bypass and links Firebase credential', (tester) async {
      final account = _MockGoogleAccount();
      when(() => account.id).thenReturn('g-1');
      when(() => account.email).thenReturn('supratik@gmail.com');
      when(() => account.displayName).thenReturn('Supratik');
      when(() => account.photoUrl).thenReturn(null);
      when(() => account.authentication)
          .thenReturn(const GoogleSignInAuthentication(idToken: 'fake-google-id-token'));

      final authService = AuthService(
        backend: _FakeWidgetAuthBackend(),
        storage: InMemoryAuthStorage(),
        googleAuthenticatorOverride: () async => account,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWithValue(authService),
            profileMigrationServiceProvider.overrideWithValue(
              _FakeMigrationService(AppDatabase()),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: AuthModal()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('google_oauth_sign_in_btn')), findsOneWidget);
      expect(find.byKey(const Key('google_email_field')), findsNothing);

      await tester.tap(find.byKey(const Key('google_oauth_sign_in_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('google_profile_name_field')), findsOneWidget);
      expect(find.byKey(const Key('google_profile_upi_field')), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('google_profile_upi_field')),
        'supratik@okhdfcbank',
      );
      await tester.tap(find.byKey(const Key('complete_google_profile_btn')));
      await tester.pumpAndSettle();

      expect(authService.currentState.isAuthenticated, isTrue);
      expect(authService.currentState.user?.email, equals('supratik@gmail.com'));
      expect(
        authService.currentState.user?.defaultUpiVpa,
        equals('supratik@okhdfcbank'),
      );
    });

    testWidgets('Email tab separates Sign In and Create Account and supports password reset', (tester) async {
      final backend = _FakeWidgetAuthBackend();
      final authService = AuthService(
        backend: backend,
        storage: InMemoryAuthStorage(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWithValue(authService),
            profileMigrationServiceProvider.overrideWithValue(
              _FakeMigrationService(AppDatabase()),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: AuthModal()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Email'));
      await tester.pumpAndSettle();

      // Default is Sign In mode: no display name field, Forgot password button shown
      expect(find.byKey(const Key('auth_display_name_field')), findsNothing);
      expect(find.byKey(const Key('forgot_password_btn')), findsOneWidget);

      // Password reset sends email
      await tester.enterText(
        find.byKey(const Key('auth_email_field')),
        'diya@example.com',
      );
      await tester.tap(find.byKey(const Key('forgot_password_btn')));
      await tester.pumpAndSettle();
      expect(backend.resetSent, contains('diya@example.com'));
      expect(find.textContaining('Password reset link sent'), findsOneWidget);

      // Signing in before creating account fails cleanly
      await tester.enterText(
        find.byKey(const Key('auth_password_field')),
        'password123',
      );
      await tester.tap(find.byKey(const Key('email_sign_in_btn')));
      await tester.pumpAndSettle();
      expect(authService.currentState.isAuthenticated, isFalse);
      expect(find.textContaining('Incorrect email or password'), findsOneWidget);

      // Switch to Create Account mode and register
      await tester.tap(find.text('Create Account'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('auth_display_name_field')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('auth_display_name_field')),
        'Diya Patel',
      );
      await tester.tap(find.byKey(const Key('email_create_account_btn')));
      await tester.pumpAndSettle();

      expect(authService.currentState.isAuthenticated, isTrue);
      expect(authService.currentState.user?.displayName, equals('Diya Patel'));
    });

    testWidgets('Phone OTP tab sends SMS OTP and verifies 6-digit code', (tester) async {
      final authService = AuthService(
        backend: _FakeWidgetAuthBackend(),
        storage: InMemoryAuthStorage(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWithValue(authService),
            profileMigrationServiceProvider.overrideWithValue(
              _FakeMigrationService(AppDatabase()),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: AuthModal()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Phone OTP'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('auth_phone_name_field')),
        'Kabir Verma',
      );
      await tester.enterText(
        find.byKey(const Key('auth_phone_field')),
        '9876543210',
      );
      await tester.tap(find.byKey(const Key('phone_submit_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('auth_otp_field')), findsOneWidget);

      // Wrong OTP displays error
      await tester.enterText(find.byKey(const Key('auth_otp_field')), '111111');
      await tester.tap(find.byKey(const Key('phone_submit_btn')));
      await tester.pumpAndSettle();
      expect(authService.currentState.isAuthenticated, isFalse);
      expect(find.textContaining('Incorrect 6-digit OTP'), findsOneWidget);

      // Correct OTP authenticates user
      await tester.enterText(find.byKey(const Key('auth_otp_field')), '654321');
      await tester.tap(find.byKey(const Key('phone_submit_btn')));
      await tester.pumpAndSettle();
      expect(authService.currentState.isAuthenticated, isTrue);
      expect(authService.currentState.user?.displayName, equals('Kabir Verma'));
    });
  });

  group('EditProfileDialog UI Tests', () {
    testWidgets('Pre-populates fields and saves updated display name and UPI ID', (tester) async {
      final authService = AuthService(
        backend: _FakeWidgetAuthBackend(),
        storage: InMemoryAuthStorage(),
      );
      final initialUser = await authService.createAccountWithEmailPassword(
        email: 'aarav@gmail.com',
        password: 'password123',
        displayName: 'Aarav Sharma',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWithValue(authService),
            profileMigrationServiceProvider.overrideWithValue(
              _FakeMigrationService(AppDatabase()),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: EditProfileDialog(user: initialUser),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('profile_name_input')), 'Aarav S.');
      await tester.enterText(find.byKey(const Key('profile_upi_input')), 'aarav@okaxis');

      await tester.tap(find.byKey(const Key('save_profile_btn')));
      await tester.pumpAndSettle();

      expect(authService.currentState.user?.displayName, equals('Aarav S.'));
      expect(authService.currentState.user?.defaultUpiVpa, equals('aarav@okaxis'));
    });
  });

  group('SettingsScreen Account Card Integration Tests', () {
    testWidgets('Renders Guest User state initially and opens AuthModal on tap', (tester) async {
      final authService = AuthService(
        backend: _FakeWidgetAuthBackend(),
        storage: InMemoryAuthStorage(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWithValue(authService),
            tripExpensesProvider(trip.id).overrideWith((ref) => Stream.value([])),
          ],
          child: MaterialApp(
            home: SettingsScreen(trip: trip),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('account_profile_card')), findsOneWidget);
      expect(find.text('Guest User'), findsOneWidget);
      expect(find.text('Local offline mode'), findsOneWidget);

      await tester.tap(find.byKey(const Key('open_auth_modal_btn')));
      await tester.pumpAndSettle();

      expect(find.byType(AuthModal), findsOneWidget);
    });

    testWidgets('Renders authenticated user profile, allows editing, and signs out', (tester) async {
      final authService = AuthService(
        backend: _FakeWidgetAuthBackend(),
        storage: InMemoryAuthStorage(),
      );
      await authService.createAccountWithEmailPassword(
        email: 'aarav@example.com',
        password: 'password123',
        displayName: 'Aarav Sharma',
      );
      await authService.updateProfile(defaultUpiVpa: 'aarav@oksbi');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWithValue(authService),
            tripExpensesProvider(trip.id).overrideWith((ref) => Stream.value([])),
          ],
          child: MaterialApp(
            home: SettingsScreen(trip: trip),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Aarav Sharma'), findsWidgets);
      expect(find.text('aarav@example.com'), findsOneWidget);
      expect(find.text('UPI: aarav@oksbi'), findsOneWidget);
      expect(find.byKey(const Key('edit_profile_btn')), findsOneWidget);
      expect(find.byKey(const Key('sign_out_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('sign_out_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Guest User'), findsOneWidget);
      expect(find.text('Sign In / Create Account'), findsOneWidget);
    });
  });
}
