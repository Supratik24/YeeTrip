import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:mocktail/mocktail.dart';
import 'package:yeetrip/core/auth/auth_models.dart';
import 'package:yeetrip/core/auth/auth_service.dart';
import 'package:yeetrip/core/auth/auth_storage.dart';

class _MockGoogleAccount extends Mock implements GoogleSignInAccount {}

class _FakeAuthBackend implements AuthBackend {
  final Map<String, ({String password, AuthUserSnapshot user})> _emailUsers = {};
  final Set<String> passwordResetEmailsSent = {};
  String? lastPhoneRequested;
  bool autoVerifyNextPhone = false;
  String validSmsOtp = '654321';
  AuthUserSnapshot? _currentUser;
  String? idTokenValue = 'firebase-id-token-1';

  @override
  AuthUserSnapshot? get currentUser => _currentUser;

  @override
  Future<String?> getIdToken({bool forceRefresh = false}) async {
    if (_currentUser == null) return null;
    return forceRefresh ? '${idTokenValue}_refreshed' : idTokenValue;
  }

  @override
  Future<AuthUserSnapshot> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    final record = _emailUsers[email];
    if (record == null || record.password != password) {
      throw const AuthException(
        'Incorrect email or password. Please verify your credentials.',
      );
    }
    _currentUser = record.user;
    return record.user;
  }

  @override
  Future<AuthUserSnapshot> createUserWithEmailAndPassword({
    required String email,
    required String password,
    String? displayName,
  }) async {
    if (_emailUsers.containsKey(email)) {
      throw const AuthException(
        'An account already exists for this email. Sign in instead or reset your password.',
      );
    }
    final user = AuthUserSnapshot(
      uid: 'fb_email_${_emailUsers.length + 1}',
      displayName: displayName,
      email: email,
      createdAt: DateTime.utc(2026, 12, 8),
    );
    _emailUsers[email] = (password: password, user: user);
    _currentUser = user;
    return user;
  }

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {
    passwordResetEmailsSent.add(email);
  }

  @override
  Future<PhoneBackendOutcome> verifyPhoneNumber({
    required String phoneNumber,
    int? forceResendingToken,
  }) async {
    lastPhoneRequested = phoneNumber;
    if (autoVerifyNextPhone) {
      final user = AuthUserSnapshot(
        uid: 'fb_phone_${phoneNumber.substring(phoneNumber.length - 4)}',
        phoneNumber: phoneNumber,
        createdAt: DateTime.utc(2026, 12, 8),
      );
      _currentUser = user;
      return PhoneBackendOutcome(autoVerifiedUser: user);
    }
    return const PhoneBackendOutcome(
      verificationId: 'ver-id-91',
      resendToken: 7,
    );
  }

  @override
  Future<AuthUserSnapshot> signInWithPhoneCredential({
    required String verificationId,
    required String smsCode,
    String? displayName,
  }) async {
    if (verificationId != 'ver-id-91') {
      throw const AuthException('OTP session expired. Please request a new code.');
    }
    if (smsCode != validSmsOtp) {
      throw const AuthException(
        'Incorrect 6-digit OTP. Please check the SMS code and try again.',
      );
    }
    final phone = lastPhoneRequested ?? '+919876543210';
    final user = AuthUserSnapshot(
      uid: 'fb_phone_${phone.substring(phone.length - 4)}',
      displayName: displayName,
      phoneNumber: phone,
      createdAt: DateTime.utc(2026, 12, 8),
    );
    _currentUser = user;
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
      displayName: displayName ?? 'Google User',
      email: 'supratik@gmail.com',
      photoUrl: 'https://example.com/avatar.png',
      createdAt: DateTime.utc(2026, 12, 8),
    );
    _currentUser = user;
    return user;
  }

  @override
  Future<void> updateDisplayName(String displayName) async {
    if (_currentUser != null) {
      _currentUser = AuthUserSnapshot(
        uid: _currentUser!.uid,
        displayName: displayName,
        email: _currentUser!.email,
        phoneNumber: _currentUser!.phoneNumber,
        photoUrl: _currentUser!.photoUrl,
        createdAt: _currentUser!.createdAt,
      );
    }
  }

  @override
  Future<void> signOut() async {
    _currentUser = null;
  }
}

GoogleSignInAccount _fakeGoogleAccount({
  String idToken = 'google-id-token-123',
  String email = 'supratik@gmail.com',
  String? displayName = 'Supratik Sangram',
}) {
  final account = _MockGoogleAccount();
  when(() => account.id).thenReturn('g-123');
  when(() => account.email).thenReturn(email);
  when(() => account.displayName).thenReturn(displayName);
  when(() => account.photoUrl).thenReturn('https://example.com/photo.png');
  when(() => account.authentication)
      .thenReturn(GoogleSignInAuthentication(idToken: idToken));
  return account;
}

void main() {
  late InMemoryAuthStorage storage;
  late _FakeAuthBackend backend;
  late AuthService service;

  setUp(() {
    storage = InMemoryAuthStorage();
    backend = _FakeAuthBackend();
    service = AuthService(backend: backend, storage: storage);
  });

  tearDown(() {
    service.dispose();
  });

  group('Firebase AuthService Tests', () {
    test('Initial state is Guest and restoreSession ignores SharedPreferences if Firebase currentUser is null', () async {
      expect(service.currentState.isGuest, isTrue);
      expect(service.currentState.isAuthenticated, isFalse);
      expect(await service.getIdToken(), isNull);

      // Even if local storage contains a cached profile, Firebase currentUser == null stays Guest.
      await storage.saveProfile(
        UserProfile(
          uid: 'stale-local-uid',
          displayName: 'Stale User',
          email: 'stale@example.com',
          createdAt: DateTime.utc(2026, 12, 8),
        ),
      );

      final restored = await service.restoreSession();
      expect(restored.isGuest, isTrue);
      expect(restored.user, isNull);
    });

    test('restoreSession recovers authenticated user from Firebase currentUser and merges matching local UPI', () async {
      await service.createAccountWithEmailPassword(
        email: 'rohan@gmail.com',
        password: 'password123',
        displayName: 'Rohan Mehra',
      );
      await service.updateProfile(defaultUpiVpa: 'rohan@okaxis', preferredLanguage: 'hi');

      // New AuthService instance sharing the same Firebase session + storage
      final relaunched = AuthService(backend: backend, storage: storage);
      addTearDown(relaunched.dispose);

      final restoredState = await relaunched.restoreSession();
      expect(restoredState.isAuthenticated, isTrue);
      expect(restoredState.user?.uid, equals('fb_email_1'));
      expect(restoredState.user?.displayName, equals('Rohan Mehra'));
      expect(restoredState.user?.defaultUpiVpa, equals('rohan@okaxis'));
      expect(restoredState.user?.preferredLanguage, equals('hi'));
      expect(await relaunched.getIdToken(), equals('firebase-id-token-1'));
    });

    test('Create account & sign in with email verifies credentials and password reset works', () async {
      await expectLater(
        service.createAccountWithEmailPassword(email: 'bad', password: 'password123'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        service.createAccountWithEmailPassword(email: 'test@example.com', password: '123'),
        throwsA(isA<FormatException>()),
      );

      final created = await service.createAccountWithEmailPassword(
        email: 'diya.patel@gmail.com',
        password: 'securePass123',
        displayName: 'Diya Patel',
      );
      expect(created.displayName, equals('Diya Patel'));
      expect(created.email, equals('diya.patel@gmail.com'));
      await service.signOut();

      // Wrong password fails
      await expectLater(
        service.signInWithEmailPassword(
          email: 'diya.patel@gmail.com',
          password: 'wrongPassword',
        ),
        throwsA(isA<AuthException>()),
      );

      // Correct password succeeds
      final signedIn = await service.signInWithEmailPassword(
        email: 'diya.patel@gmail.com',
        password: 'securePass123',
      );
      expect(signedIn.uid, equals(created.uid));
      expect(service.currentState.isAuthenticated, isTrue);

      // Password reset validates and delegates to Firebase
      await service.sendPasswordResetEmail(email: 'Diya.Patel@gmail.com');
      expect(backend.passwordResetEmailsSent, contains('diya.patel@gmail.com'));
    });

    test('Phone OTP formats +91 numbers, sends OTP, rejects wrong SMS code, and verifies valid OTP', () async {
      await expectLater(
        service.sendPhoneOtp(phoneNumber: '98765'),
        throwsA(isA<FormatException>()),
      );

      final otpRequest = await service.sendPhoneOtp(
        phoneNumber: '9876543210',
        displayName: 'Kabir Verma',
      );
      expect(otpRequest.isAutoVerified, isFalse);
      expect(otpRequest.verificationId, equals('ver-id-91'));
      expect(backend.lastPhoneRequested, equals('+919876543210'));

      // Wrong OTP is rejected by Firebase backend
      await expectLater(
        service.verifyPhoneOtp(
          verificationId: otpRequest.verificationId!,
          otp: '123456',
          displayName: 'Kabir Verma',
        ),
        throwsA(isA<AuthException>()),
      );

      // Valid OTP signs user in
      final user = await service.verifyPhoneOtp(
        verificationId: otpRequest.verificationId!,
        otp: '654321',
        displayName: 'Kabir Verma',
      );
      expect(user.phoneNumber, equals('+919876543210'));
      expect(user.displayName, equals('Kabir Verma'));
      expect(service.currentState.isAuthenticated, isTrue);
    });

    test('Phone OTP supports instant Android auto-verification callback', () async {
      backend.autoVerifyNextPhone = true;
      final res = await service.sendPhoneOtp(
        phoneNumber: '+91 9876543210',
        displayName: 'Auto User',
      );
      expect(res.isAutoVerified, isTrue);
      expect(res.autoVerifiedUser?.displayName, equals('Auto User'));
      expect(service.currentState.isAuthenticated, isTrue);
    });

    test('Google OAuth links to Firebase via GoogleAuthProvider credential and validates UPI', () async {
      final account = _fakeGoogleAccount();

      await expectLater(
        service.completeGoogleOAuthSignIn(
          account: account,
          displayName: 'Supratik',
          defaultUpiVpa: '',
        ),
        throwsA(isA<FormatException>()),
      );

      final user = await service.completeGoogleOAuthSignIn(
        account: account,
        displayName: 'Supratik S.',
        defaultUpiVpa: 'supratik@okhdfcbank',
      );
      expect(user.uid, equals('fb_google_1'));
      expect(user.displayName, equals('Supratik S.'));
      expect(user.defaultUpiVpa, equals('supratik@okhdfcbank'));
      expect(service.currentState.isAuthenticated, isTrue);

      final missingTokenAccount = _fakeGoogleAccount(idToken: '');
      await expectLater(
        service.completeGoogleOAuthSignIn(
          account: missingTokenAccount,
          displayName: 'Supratik',
          defaultUpiVpa: 'supratik@okhdfcbank',
        ),
        throwsA(isA<AuthException>()),
      );
    });

    test('Update profile syncs name to Firebase backend and Sign out clears Firebase session & storage', () async {
      await service.createAccountWithEmailPassword(
        email: 'aarav@gmail.com',
        password: 'password123',
        displayName: 'Aarav Sharma',
      );

      final updated = await service.updateProfile(
        displayName: 'Aarav S.',
        defaultUpiVpa: 'aarav@okaxis',
        preferredLanguage: 'hi',
      );
      expect(updated.displayName, equals('Aarav S.'));
      expect(backend.currentUser?.displayName, equals('Aarav S.'));

      await service.signOut();
      expect(service.currentState.isGuest, isTrue);
      expect(backend.currentUser, isNull);
      expect(await service.getIdToken(), isNull);
      expect(await storage.loadStoredProfile(), isNull);
    });
  });
}
