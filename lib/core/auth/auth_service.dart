import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../app_logger.dart';
import 'auth_models.dart';
import 'auth_storage.dart';

/// Exception thrown for user-facing authentication failures.
class AuthException implements Exception {
  final String message;
  const AuthException(this.message);

  @override
  String toString() => message;
}

/// Normalized user snapshot returned by an [AuthBackend].
@immutable
class AuthUserSnapshot {
  final String uid;
  final String? displayName;
  final String? email;
  final String? phoneNumber;
  final String? photoUrl;
  final DateTime? createdAt;

  const AuthUserSnapshot({
    required this.uid,
    this.displayName,
    this.email,
    this.phoneNumber,
    this.photoUrl,
    this.createdAt,
  });
}

/// Low-level phone verification outcome returned by [AuthBackend.verifyPhoneNumber].
@immutable
class PhoneBackendOutcome {
  final String? verificationId;
  final int? resendToken;
  final AuthUserSnapshot? autoVerifiedUser;

  const PhoneBackendOutcome({
    this.verificationId,
    this.resendToken,
    this.autoVerifiedUser,
  });
}

/// Result returned to the UI after initiating `+91` phone OTP verification.
@immutable
class PhoneOtpResult {
  final String? verificationId;
  final int? resendToken;
  final UserProfile? autoVerifiedUser;

  const PhoneOtpResult({
    this.verificationId,
    this.resendToken,
    this.autoVerifiedUser,
  });

  bool get isAutoVerified => autoVerifiedUser != null;
}

/// Abstraction over Firebase Authentication so unit & widget tests can verify
/// real auth flows deterministically without live network/Play Services calls.
abstract interface class AuthBackend {
  AuthUserSnapshot? get currentUser;

  Future<String?> getIdToken({bool forceRefresh = false});

  Future<AuthUserSnapshot> signInWithEmailAndPassword({
    required String email,
    required String password,
  });

  Future<AuthUserSnapshot> createUserWithEmailAndPassword({
    required String email,
    required String password,
    String? displayName,
  });

  Future<void> sendPasswordResetEmail({required String email});

  Future<PhoneBackendOutcome> verifyPhoneNumber({
    required String phoneNumber,
    int? forceResendingToken,
  });

  Future<AuthUserSnapshot> signInWithPhoneCredential({
    required String verificationId,
    required String smsCode,
    String? displayName,
  });

  Future<AuthUserSnapshot> signInWithGoogleCredential({
    required String idToken,
    String? accessToken,
    String? displayName,
  });

  Future<void> updateDisplayName(String displayName);

  Future<void> signOut();
}

/// Production [AuthBackend] powered by [FirebaseAuth].
class FirebaseAuthBackend implements AuthBackend {
  final FirebaseAuth? _injectedAuth;

  FirebaseAuthBackend([FirebaseAuth? auth]) : _injectedAuth = auth;

  FirebaseAuth? get _authOrNull {
    if (_injectedAuth != null) return _injectedAuth;
    if (Firebase.apps.isEmpty) return null;
    return FirebaseAuth.instance;
  }

  FirebaseAuth get _requireAuth {
    final auth = _authOrNull;
    if (auth == null) {
      throw const AuthException(
        'Firebase Authentication is not configured yet. Complete Firebase setup and restart the app.',
      );
    }
    return auth;
  }

  @override
  AuthUserSnapshot? get currentUser {
    final user = _authOrNull?.currentUser;
    return user != null ? _toSnapshot(user) : null;
  }

  @override
  Future<String?> getIdToken({bool forceRefresh = false}) async {
    final user = _authOrNull?.currentUser;
    if (user == null) return null;
    try {
      return await user.getIdToken(forceRefresh);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<AuthUserSnapshot> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    final auth = _requireAuth;
    try {
      final cred = await auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      final user = cred.user;
      if (user == null) {
        throw const AuthException('Sign-in succeeded without a user record.');
      }
      return _toSnapshot(user);
    } on FirebaseAuthException catch (e) {
      throw AuthException(friendlyFirebaseAuthError(e));
    }
  }

  @override
  Future<AuthUserSnapshot> createUserWithEmailAndPassword({
    required String email,
    required String password,
    String? displayName,
  }) async {
    final auth = _requireAuth;
    try {
      final cred = await auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      var user = cred.user;
      if (user == null) {
        throw const AuthException('Account creation returned no user record.');
      }
      final cleanName = displayName?.trim();
      if (cleanName != null && cleanName.isNotEmpty) {
        await user.updateDisplayName(cleanName);
        await user.reload();
        user = auth.currentUser ?? user;
      }
      return _toSnapshot(user, fallbackDisplayName: cleanName);
    } on FirebaseAuthException catch (e) {
      throw AuthException(friendlyFirebaseAuthError(e));
    }
  }

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {
    final auth = _requireAuth;
    try {
      await auth.sendPasswordResetEmail(email: email);
    } on FirebaseAuthException catch (e) {
      throw AuthException(friendlyFirebaseAuthError(e));
    }
  }

  @override
  Future<PhoneBackendOutcome> verifyPhoneNumber({
    required String phoneNumber,
    int? forceResendingToken,
  }) async {
    final auth = _requireAuth;
    final completer = Completer<PhoneBackendOutcome>();

    try {
      await auth.verifyPhoneNumber(
        phoneNumber: phoneNumber,
        forceResendingToken: forceResendingToken,
        timeout: const Duration(seconds: 60),
        verificationCompleted: (PhoneAuthCredential credential) async {
          try {
            final cred = await auth.signInWithCredential(credential);
            final user = cred.user;
            if (!completer.isCompleted) {
              if (user != null) {
                completer.complete(
                  PhoneBackendOutcome(autoVerifiedUser: _toSnapshot(user)),
                );
              } else {
                completer.completeError(
                  const AuthException('Phone verification returned no user.'),
                );
              }
            }
          } on FirebaseAuthException catch (e) {
            if (!completer.isCompleted) {
              completer.completeError(AuthException(friendlyFirebaseAuthError(e)));
            }
          } catch (e) {
            if (!completer.isCompleted) {
              completer.completeError(AuthException('Phone sign-in failed: $e'));
            }
          }
        },
        verificationFailed: (FirebaseAuthException e) {
          if (!completer.isCompleted) {
            completer.completeError(AuthException(friendlyFirebaseAuthError(e)));
          }
        },
        codeSent: (String verificationId, int? resendToken) {
          if (!completer.isCompleted) {
            completer.complete(
              PhoneBackendOutcome(
                verificationId: verificationId,
                resendToken: resendToken,
              ),
            );
          }
        },
        codeAutoRetrievalTimeout: (String verificationId) {
          if (!completer.isCompleted) {
            completer.complete(
              PhoneBackendOutcome(verificationId: verificationId),
            );
          }
        },
      );
    } on FirebaseAuthException catch (e) {
      if (!completer.isCompleted) {
        completer.completeError(AuthException(friendlyFirebaseAuthError(e)));
      }
    }

    return completer.future;
  }

  @override
  Future<AuthUserSnapshot> signInWithPhoneCredential({
    required String verificationId,
    required String smsCode,
    String? displayName,
  }) async {
    final auth = _requireAuth;
    try {
      final credential = PhoneAuthProvider.credential(
        verificationId: verificationId,
        smsCode: smsCode,
      );
      final cred = await auth.signInWithCredential(credential);
      var user = cred.user;
      if (user == null) {
        throw const AuthException('OTP verification returned no user record.');
      }
      final cleanName = displayName?.trim();
      if (cleanName != null &&
          cleanName.isNotEmpty &&
          (user.displayName == null || user.displayName!.trim().isEmpty)) {
        await user.updateDisplayName(cleanName);
        await user.reload();
        user = auth.currentUser ?? user;
      }
      return _toSnapshot(user, fallbackDisplayName: cleanName);
    } on FirebaseAuthException catch (e) {
      throw AuthException(friendlyFirebaseAuthError(e));
    }
  }

  @override
  Future<AuthUserSnapshot> signInWithGoogleCredential({
    required String idToken,
    String? accessToken,
    String? displayName,
  }) async {
    final auth = _requireAuth;
    try {
      final credential = GoogleAuthProvider.credential(
        idToken: idToken,
        accessToken: accessToken,
      );
      final cred = await auth.signInWithCredential(credential);
      var user = cred.user;
      if (user == null) {
        throw const AuthException('Google sign-in returned no user record.');
      }
      final cleanName = displayName?.trim();
      if (cleanName != null &&
          cleanName.isNotEmpty &&
          cleanName != user.displayName?.trim()) {
        await user.updateDisplayName(cleanName);
        await user.reload();
        user = auth.currentUser ?? user;
      }
      return _toSnapshot(user, fallbackDisplayName: cleanName);
    } on FirebaseAuthException catch (e) {
      throw AuthException(friendlyFirebaseAuthError(e));
    }
  }

  @override
  Future<void> updateDisplayName(String displayName) async {
    final user = _authOrNull?.currentUser;
    if (user == null) return;
    await user.updateDisplayName(displayName);
  }

  @override
  Future<void> signOut() async {
    await _authOrNull?.signOut();
  }

  static AuthUserSnapshot _toSnapshot(
    User user, {
    String? fallbackDisplayName,
  }) {
    final name = user.displayName?.trim().isNotEmpty == true
        ? user.displayName!.trim()
        : fallbackDisplayName;
    return AuthUserSnapshot(
      uid: user.uid,
      displayName: name,
      email: user.email,
      phoneNumber: user.phoneNumber,
      photoUrl: user.photoURL,
      createdAt: user.metadata.creationTime?.toUtc(),
    );
  }

  /// Translates [FirebaseAuthException] codes into concise UI messages.
  static String friendlyFirebaseAuthError(FirebaseAuthException e) {
    return switch (e.code) {
      'invalid-credential' ||
      'wrong-password' ||
      'user-not-found' ||
      'invalid-login-credentials' =>
        'Incorrect email or password. Please verify your credentials.',
      'invalid-email' => 'Please enter a valid email address.',
      'email-already-in-use' =>
        'An account already exists for this email. Sign in instead or reset your password.',
      'weak-password' => 'Password must be at least 6 characters long.',
      'user-disabled' => 'This account has been disabled.',
      'invalid-verification-code' =>
        'Incorrect 6-digit OTP. Please check the SMS code and try again.',
      'invalid-verification-id' ||
      'session-expired' =>
        'OTP session expired. Please request a new code.',
      'invalid-phone-number' =>
        'Please enter a valid 10-digit +91 Indian mobile number.',
      'too-many-requests' ||
      'quota-exceeded' =>
        'Too many attempts. Please wait a moment and try again.',
      'network-request-failed' =>
        'Network error. Please check your internet connection.',
      'operation-not-allowed' =>
        'This sign-in method is not enabled in Firebase Authentication.',
      'account-exists-with-different-credential' =>
        'An account already exists with this email using a different sign-in method.',
      _ => e.message ?? 'Authentication failed (${e.code}).',
    };
  }
}

/// Service managing Firebase user authentication, sessions, and profile lifecycle.
class AuthService {
  final AuthBackend _backend;
  final AuthStorage _storage;
  final GoogleSignIn _googleSignIn;
  final Future<GoogleSignInAccount> Function()? _googleAuthenticatorOverride;
  bool _isGoogleSignInInitialized = false;

  final _authStateController = StreamController<AuthState>.broadcast();
  AuthState _currentState = AuthState.guest();

  AuthService({
    AuthBackend? backend,
    AuthStorage? storage,
    GoogleSignIn? googleSignIn,
    this._googleAuthenticatorOverride,
  })  : _backend = backend ?? FirebaseAuthBackend(),
        _storage = storage ?? InMemoryAuthStorage(),
        _googleSignIn = googleSignIn ?? GoogleSignIn.instance;

  AuthState get currentState => _currentState;
  Stream<AuthState> get authStateChanges => _authStateController.stream;

  /// Google Web / Server Client ID configured in Google Cloud Console.
  static const String googleServerClientId =
      '673277644230-g3s08484hsr8r8i87q2986tej1216l90.apps.googleusercontent.com';

  void _setState(AuthState state) {
    _currentState = state;
    if (!_authStateController.isClosed) {
      _authStateController.add(state);
    }
  }

  /// Restores the active session strictly from Firebase Authentication
  /// (`FirebaseAuth.currentUser`), rather than trusting cached SharedPreferences.
  Future<AuthState> restoreSession() async {
    _setState(_currentState.copyWith(isLoading: true));
    try {
      final fbUser = _backend.currentUser;
      if (fbUser == null) {
        final state = AuthState.guest();
        _setState(state);
        return state;
      }

      final stored = await _storage.loadStoredProfile();
      final matchingExtras = stored?.uid == fbUser.uid ? stored : null;
      final user = _buildUserProfile(
        fbUser,
        defaultUpiVpa: matchingExtras?.defaultUpiVpa,
        preferredLanguage: matchingExtras?.preferredLanguage ?? 'en',
        overrideDisplayName: matchingExtras?.displayName,
      );
      await _storage.saveProfile(user);
      final state = AuthState.authenticated(user);
      _setState(state);
      return state;
    } catch (_) {
      final state = AuthState.guest();
      _setState(state);
      return state;
    }
  }

  /// Returns a fresh Firebase ID token for RTDB REST sync, or `null` when guest.
  Future<String?> getIdToken({bool forceRefresh = false}) {
    return _backend.getIdToken(forceRefresh: forceRefresh);
  }

  /// Signs in an existing user with Firebase Email & Password authentication.
  Future<UserProfile> signInWithEmailPassword({
    required String email,
    required String password,
  }) async {
    final cleanEmail = _validateEmail(email);
    _validatePassword(password);

    _setState(_currentState.copyWith(isLoading: true, errorMessage: null));
    try {
      final snapshot = await _backend.signInWithEmailAndPassword(
        email: cleanEmail,
        password: password,
      );
      return await _completeSignInFromSnapshot(snapshot);
    } catch (e) {
      _setState(_currentState.copyWith(isLoading: false));
      rethrow;
    }
  }

  /// Creates a new Firebase Email & Password account.
  Future<UserProfile> createAccountWithEmailPassword({
    required String email,
    required String password,
    String? displayName,
  }) async {
    final cleanEmail = _validateEmail(email);
    _validatePassword(password);
    final resolvedName = displayName?.trim().isNotEmpty == true
        ? displayName!.trim()
        : deriveDisplayNameFromEmail(cleanEmail);

    _setState(_currentState.copyWith(isLoading: true, errorMessage: null));
    try {
      final snapshot = await _backend.createUserWithEmailAndPassword(
        email: cleanEmail,
        password: password,
        displayName: resolvedName,
      );
      return await _completeSignInFromSnapshot(
        snapshot,
        overrideDisplayName: resolvedName,
      );
    } catch (e) {
      _setState(_currentState.copyWith(isLoading: false));
      rethrow;
    }
  }

  /// Sends a password reset email via Firebase Authentication.
  Future<void> sendPasswordResetEmail({required String email}) async {
    final cleanEmail = _validateEmail(email);
    await _backend.sendPasswordResetEmail(email: cleanEmail);
  }

  Future<void> _ensureGoogleSignInInitialized() async {
    if (!_isGoogleSignInInitialized) {
      try {
        await _googleSignIn.initialize(
          serverClientId: googleServerClientId,
          clientId: kIsWeb ? googleServerClientId : null,
        );
      } catch (e, st) {
        // May already be initialized or running in test mode
        AppLogger.logError('Google Sign-In initialization fallback', e, st);
      }
      _isGoogleSignInInitialized = true;
    }
  }

  /// Authenticates with native Google OAuth and returns the signed-in
  /// [GoogleSignInAccount] so the user can confirm their name and mandatory UPI ID.
  Future<GoogleSignInAccount> authenticateWithGoogleOAuth() async {
    final override = _googleAuthenticatorOverride;
    if (override != null) {
      return override();
    }
    await _ensureGoogleSignInInitialized();
    return _googleSignIn.authenticate();
  }

  /// Links a Google OAuth account to Firebase Auth via credential and saves
  /// customized display name + mandatory UPI ID.
  Future<UserProfile> completeGoogleOAuthSignIn({
    required GoogleSignInAccount account,
    required String displayName,
    required String defaultUpiVpa,
  }) async {
    final cleanUpi = defaultUpiVpa.trim();
    if (cleanUpi.isEmpty) {
      throw const FormatException('UPI ID is mandatory');
    }
    if (!RegExp(r'^[\w.\-]+@[\w.\-]+$').hasMatch(cleanUpi)) {
      throw const FormatException(
        'Please enter a valid UPI ID (e.g. name@okhdfcbank)',
      );
    }

    final idToken = account.authentication.idToken?.trim();
    if (idToken == null || idToken.isEmpty) {
      throw const AuthException(
        'Google Sign-In did not return an ID token. Check Firebase SHA-1 and Web Client ID configuration.',
      );
    }

    final resolvedName = displayName.trim().isNotEmpty
        ? displayName.trim()
        : (account.displayName?.trim().isNotEmpty == true
            ? account.displayName!.trim()
            : deriveDisplayNameFromEmail(account.email));

    _setState(_currentState.copyWith(isLoading: true, errorMessage: null));
    try {
      final snapshot = await _backend.signInWithGoogleCredential(
        idToken: idToken,
        displayName: resolvedName,
      );
      return await _completeSignInFromSnapshot(
        snapshot,
        overrideDisplayName: resolvedName,
        defaultUpiVpa: cleanUpi,
        fallbackAvatarUrl: account.photoUrl,
      );
    } catch (e) {
      _setState(_currentState.copyWith(isLoading: false));
      rethrow;
    }
  }

  /// Signs in directly with Google OAuth + Firebase Auth credential.
  Future<UserProfile> signInWithGoogleOAuth({
    String? customName,
    String? defaultUpiVpa,
  }) async {
    _setState(_currentState.copyWith(isLoading: true, errorMessage: null));
    try {
      final account = await authenticateWithGoogleOAuth();
      final idToken = account.authentication.idToken?.trim();
      if (idToken == null || idToken.isEmpty) {
        throw const AuthException(
          'Google Sign-In did not return an ID token. Check Firebase SHA-1 and Web Client ID configuration.',
        );
      }

      final resolvedName = customName?.trim().isNotEmpty == true
          ? customName!.trim()
          : (account.displayName?.trim().isNotEmpty == true
              ? account.displayName!.trim()
              : deriveDisplayNameFromEmail(account.email));

      final upi = defaultUpiVpa?.trim().isNotEmpty == true
          ? defaultUpiVpa!.trim()
          : null;

      final snapshot = await _backend.signInWithGoogleCredential(
        idToken: idToken,
        displayName: resolvedName,
      );
      return await _completeSignInFromSnapshot(
        snapshot,
        overrideDisplayName: resolvedName,
        defaultUpiVpa: upi,
        fallbackAvatarUrl: account.photoUrl,
      );
    } catch (e) {
      _setState(_currentState.copyWith(isLoading: false));
      rethrow;
    }
  }

  /// Normalizes a 10-digit Indian mobile number into `+91XXXXXXXXXX` E.164 format.
  static String normalizeIndianPhoneNumber(String phoneNumber) {
    var digits = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
    if (digits.length == 12 && digits.startsWith('91')) {
      digits = digits.substring(2);
    } else if (digits.length == 11 && digits.startsWith('0')) {
      digits = digits.substring(1);
    }
    if (digits.length != 10) {
      throw const FormatException('Please enter a valid 10-digit mobile number');
    }
    return '+91$digits';
  }

  /// Sends a real SMS OTP to a `+91` Indian mobile number using Firebase Phone Auth.
  Future<PhoneOtpResult> sendPhoneOtp({
    required String phoneNumber,
    String? displayName,
    int? forceResendingToken,
  }) async {
    final e164Phone = normalizeIndianPhoneNumber(phoneNumber);
    _setState(_currentState.copyWith(isLoading: true, errorMessage: null));
    try {
      final outcome = await _backend.verifyPhoneNumber(
        phoneNumber: e164Phone,
        forceResendingToken: forceResendingToken,
      );
      if (outcome.autoVerifiedUser != null) {
        final cleanName = displayName?.trim().isNotEmpty == true
            ? displayName!.trim()
            : null;
        if (cleanName != null) {
          await _backend.updateDisplayName(cleanName);
        }
        final profile = await _completeSignInFromSnapshot(
          outcome.autoVerifiedUser!,
          overrideDisplayName: cleanName,
        );
        return PhoneOtpResult(
          verificationId: outcome.verificationId,
          resendToken: outcome.resendToken,
          autoVerifiedUser: profile,
        );
      }
      _setState(_currentState.copyWith(isLoading: false));
      return PhoneOtpResult(
        verificationId: outcome.verificationId,
        resendToken: outcome.resendToken,
      );
    } catch (e) {
      _setState(_currentState.copyWith(isLoading: false));
      rethrow;
    }
  }

  /// Completes `+91` Phone Auth using the verification ID & 6-digit SMS OTP.
  Future<UserProfile> verifyPhoneOtp({
    required String verificationId,
    required String otp,
    String? displayName,
  }) async {
    final cleanVerificationId = verificationId.trim();
    if (cleanVerificationId.isEmpty) {
      throw const FormatException('Request a verification OTP first');
    }
    final cleanOtp = otp.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(cleanOtp)) {
      throw const FormatException('Invalid OTP. Please enter 6-digit code');
    }

    _setState(_currentState.copyWith(isLoading: true, errorMessage: null));
    try {
      final cleanName =
          displayName?.trim().isNotEmpty == true ? displayName!.trim() : null;
      final snapshot = await _backend.signInWithPhoneCredential(
        verificationId: cleanVerificationId,
        smsCode: cleanOtp,
        displayName: cleanName,
      );
      return await _completeSignInFromSnapshot(
        snapshot,
        overrideDisplayName: cleanName,
      );
    } catch (e) {
      _setState(_currentState.copyWith(isLoading: false));
      rethrow;
    }
  }

  String deriveDisplayNameFromEmail(String email) {
    final prefix = email.split('@').first;
    final parts =
        prefix.split(RegExp(r'[._\-]')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return 'Traveler';
    return parts
        .map((p) => p[0].toUpperCase() + (p.length > 1 ? p.substring(1) : ''))
        .join(' ');
  }

  /// Updates profile details (display name, default UPI ID, avatar, language).
  Future<UserProfile> updateProfile({
    String? displayName,
    String? defaultUpiVpa,
    String? avatarUrl,
    String? preferredLanguage,
  }) async {
    final current = _currentState.user;
    if (current == null) {
      throw Exception('Cannot update profile: user is not signed in');
    }

    final cleanName = displayName?.trim();
    if (cleanName != null &&
        cleanName.isNotEmpty &&
        cleanName != current.displayName) {
      await _backend.updateDisplayName(cleanName);
    }

    final updated = current.copyWith(
      displayName: cleanName?.isNotEmpty == true ? cleanName : current.displayName,
      defaultUpiVpa: defaultUpiVpa?.trim().isNotEmpty == true
          ? defaultUpiVpa!.trim()
          : current.defaultUpiVpa,
      avatarUrl: avatarUrl ?? current.avatarUrl,
      preferredLanguage: preferredLanguage ?? current.preferredLanguage,
    );

    await _storage.saveProfile(updated);
    _setState(AuthState.authenticated(updated));
    return updated;
  }

  /// Signs out from Firebase + Google Sign-In, returning to Guest mode
  /// without modifying local trips.
  Future<void> signOut() async {
    try {
      await _googleSignIn.signOut();
    } catch (e, st) {
      AppLogger.logError('Google signOut failed during sign out', e, st);
    }
    try {
      await _backend.signOut();
    } catch (e, st) {
      AppLogger.logError('Backend signOut failed during sign out', e, st);
    }
    await _storage.clear();
    _setState(AuthState.guest());
  }

  void dispose() {
    _authStateController.close();
  }

  static String _validateEmail(String email) {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty ||
        !cleanEmail.contains('@') ||
        !cleanEmail.split('@').last.contains('.')) {
      throw const FormatException('Please enter a valid email address');
    }
    return cleanEmail;
  }

  static void _validatePassword(String password) {
    if (password.length < 6) {
      throw const FormatException('Password must be at least 6 characters');
    }
  }

  Future<UserProfile> _completeSignInFromSnapshot(
    AuthUserSnapshot snapshot, {
    String? overrideDisplayName,
    String? defaultUpiVpa,
    String? fallbackAvatarUrl,
  }) async {
    final stored = await _storage.loadStoredProfile();
    final matchingExtras = stored?.uid == snapshot.uid ? stored : null;
    final profile = _buildUserProfile(
      snapshot,
      overrideDisplayName: overrideDisplayName ?? matchingExtras?.displayName,
      defaultUpiVpa: defaultUpiVpa ?? matchingExtras?.defaultUpiVpa,
      preferredLanguage: matchingExtras?.preferredLanguage ?? 'en',
      fallbackAvatarUrl: fallbackAvatarUrl,
    );
    await _storage.saveProfile(profile);
    _setState(AuthState.authenticated(profile));
    return profile;
  }

  UserProfile _buildUserProfile(
    AuthUserSnapshot snapshot, {
    String? overrideDisplayName,
    String? defaultUpiVpa,
    String preferredLanguage = 'en',
    String? fallbackAvatarUrl,
  }) {
    String resolvedName;
    if (snapshot.displayName?.trim().isNotEmpty == true) {
      resolvedName = snapshot.displayName!.trim();
    } else if (overrideDisplayName?.trim().isNotEmpty == true) {
      resolvedName = overrideDisplayName!.trim();
    } else if (snapshot.email?.trim().isNotEmpty == true) {
      resolvedName = deriveDisplayNameFromEmail(snapshot.email!);
    } else if (snapshot.phoneNumber != null &&
        snapshot.phoneNumber!.length >= 4) {
      final phone = snapshot.phoneNumber!;
      resolvedName = 'Traveler +91-${phone.substring(phone.length - 4)}';
    } else {
      resolvedName = 'Traveler';
    }

    return UserProfile(
      uid: snapshot.uid,
      displayName: resolvedName,
      email: snapshot.email?.trim().toLowerCase(),
      phoneNumber: snapshot.phoneNumber,
      avatarUrl: snapshot.photoUrl ??
          fallbackAvatarUrl ??
          'https://api.dicebear.com/7.x/initials/svg?seed=$resolvedName',
      defaultUpiVpa: defaultUpiVpa,
      preferredLanguage: preferredLanguage,
      createdAt: snapshot.createdAt ?? DateTime.now().toUtc(),
    );
  }
}
