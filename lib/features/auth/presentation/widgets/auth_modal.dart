import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../../../core/auth/auth_models.dart';
import '../../../../core/auth/auth_providers.dart';

/// Modal bottom sheet allowing users to sign in or create an account via
/// Firebase-backed Google Sign-In, Email/Password (Sign In / Create Account / Reset),
/// or Indian `+91` Phone OTP, while preserving Guest mode.
class AuthModal extends ConsumerStatefulWidget {
  final String? reason;
  final bool isJoining;
  final String? prefilledUpi;

  const AuthModal({
    super.key,
    this.reason,
    this.isJoining = false,
    this.prefilledUpi,
  });

  @override
  ConsumerState<AuthModal> createState() => _AuthModalState();
}

class _AuthModalState extends ConsumerState<AuthModal> {
  int _selectedTab = 0; // 0: Google, 1: Email, 2: Phone OTP
  bool _isCreateAccount = false;
  bool _obscurePassword = true;
  bool _isLoading = false;
  String? _errorMessage;
  String? _statusMessage;

  // Google OAuth Step 2 profile completion state
  bool _isGoogleProfileStep = false;
  GoogleSignInAccount? _pendingGoogleAccount;
  final _profileNameController = TextEditingController();
  final _profileUpiController = TextEditingController();
  String? _profileNameError;
  String? _profileUpiError;

  // Email/Password controllers
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _displayNameController = TextEditingController();

  // Phone OTP controllers & state
  final _phoneNameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _otpController = TextEditingController();
  bool _otpSent = false;
  String? _verificationId;
  int? _resendToken;

  @override
  void initState() {
    super.initState();
    final prefill = widget.prefilledUpi?.trim();
    if (prefill != null && prefill.isNotEmpty) {
      _profileUpiController.text = prefill;
    }
  }

  @override
  void dispose() {
    _profileNameController.dispose();
    _profileUpiController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _displayNameController.dispose();
    _phoneNameController.dispose();
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  String _formatError(Object e) {
    return e
        .toString()
        .replaceFirst('FormatException: ', '')
        .replaceFirst('AuthException: ', '')
        .replaceFirst('Exception: ', '');
  }

  Future<void> _handlePostSignIn(UserProfile user) async {
    final migrationService = ref.read(profileMigrationServiceProvider);
    final report = await migrationService.linkProfileToLocalTrips(user);

    if (mounted) {
      Navigator.of(context).pop(user);
      final msg = report.travelersLinked > 0
          ? 'Welcome, ${user.displayName}! Linked to ${report.travelersLinked} travelers in your trips.'
          : 'Welcome, ${user.displayName}!';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: Colors.green.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _handleGoogleOAuthSignIn() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _statusMessage = null;
      _profileNameError = null;
      _profileUpiError = null;
    });

    try {
      final auth = ref.read(authServiceProvider);
      final account = await auth.authenticateWithGoogleOAuth();

      if (mounted) {
        setState(() {
          _pendingGoogleAccount = account;
          _profileNameController.text =
              account.displayName?.trim().isNotEmpty == true
                  ? account.displayName!.trim()
                  : auth.deriveDisplayNameFromEmail(account.email);

          final prefill = widget.prefilledUpi?.trim();
          if (prefill != null && prefill.isNotEmpty) {
            _profileUpiController.text = prefill;
          } else {
            _profileUpiController.clear();
          }

          _isGoogleProfileStep = true;
          _isLoading = false;
          _errorMessage = null;
        });
      }
    } catch (e) {
      if (mounted) {
        final err = e.toString().toLowerCase();
        setState(() {
          _isLoading = false;
          if (err.contains('canceled') || err.contains('cancelled')) {
            _errorMessage = 'Google sign-in was cancelled.';
          } else {
            _errorMessage =
                'Google Sign-In failed: ${_formatError(e)}. You can also use Email or Phone OTP.';
          }
        });
      }
    }
  }

  Future<void> _handleCompleteGoogleProfile() async {
    final name = _profileNameController.text.trim();
    final upi = _profileUpiController.text.trim();

    setState(() {
      _profileNameError = null;
      _profileUpiError = null;
      _errorMessage = null;
    });

    if (name.isEmpty) {
      setState(() => _profileNameError = 'Please enter your display name');
      return;
    }

    if (upi.isEmpty) {
      setState(
        () => _profileUpiError =
            'UPI ID is mandatory (e.g. name@bank or 9876543210@upi)',
      );
      return;
    }

    if (!RegExp(r'^[\w.\-]+@[\w.\-]+$').hasMatch(upi)) {
      setState(
        () => _profileUpiError =
            'Please enter a valid UPI ID (e.g. name@bank or 9876543210@upi)',
      );
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final auth = ref.read(authServiceProvider);
      final user = await auth.completeGoogleOAuthSignIn(
        account: _pendingGoogleAccount!,
        displayName: name,
        defaultUpiVpa: upi,
      );
      await _handlePostSignIn(user);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = _formatError(e);
        });
      }
    }
  }

  Future<void> _handleEmailSubmit() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _statusMessage = null;
    });

    try {
      final auth = ref.read(authServiceProvider);
      final UserProfile user;
      if (_isCreateAccount) {
        user = await auth.createAccountWithEmailPassword(
          email: _emailController.text,
          password: _passwordController.text,
          displayName: _displayNameController.text,
        );
      } else {
        user = await auth.signInWithEmailPassword(
          email: _emailController.text,
          password: _passwordController.text,
        );
      }
      await _handlePostSignIn(user);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = _formatError(e);
        });
      }
    }
  }

  Future<void> _handlePasswordReset() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _statusMessage = null;
    });

    try {
      final auth = ref.read(authServiceProvider);
      final email = _emailController.text.trim();
      await auth.sendPasswordResetEmail(email: email);
      if (mounted) {
        setState(() {
          _isLoading = false;
          _statusMessage = 'Password reset link sent to $email. Check your inbox.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = _formatError(e);
        });
      }
    }
  }

  Future<void> _handleSendPhoneOtp({bool isResend = false}) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _statusMessage = null;
    });

    try {
      final auth = ref.read(authServiceProvider);
      final result = await auth.sendPhoneOtp(
        phoneNumber: _phoneController.text,
        displayName: _phoneNameController.text,
        forceResendingToken: isResend ? _resendToken : null,
      );

      if (result.isAutoVerified) {
        await _handlePostSignIn(result.autoVerifiedUser!);
        return;
      }

      if (mounted) {
        setState(() {
          _isLoading = false;
          _otpSent = true;
          _verificationId = result.verificationId;
          _resendToken = result.resendToken;
          _statusMessage =
              '6-digit OTP sent via SMS to +91 ${_phoneController.text.trim()}.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = _formatError(e);
        });
      }
    }
  }

  Future<void> _handleVerifyPhoneOtp() async {
    final verId = _verificationId;
    if (verId == null || verId.isEmpty) {
      setState(() => _errorMessage = 'Please request an OTP first.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _statusMessage = null;
    });

    try {
      final auth = ref.read(authServiceProvider);
      final user = await auth.verifyPhoneOtp(
        verificationId: verId,
        otp: _otpController.text,
        displayName: _phoneNameController.text,
      );
      await _handlePostSignIn(user);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = _formatError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    // Step 2 after Google OAuth succeeds: confirm display name and mandatory UPI ID
    if (_isGoogleProfileStep && _pendingGoogleAccount != null) {
      return Container(
        padding: EdgeInsets.fromLTRB(
          24,
          16,
          24,
          MediaQuery.of(context).viewInsets.bottom + 24,
        ),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color:
                        theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: theme.colorScheme.primaryContainer,
                    backgroundImage: _pendingGoogleAccount!.photoUrl != null
                        ? NetworkImage(_pendingGoogleAccount!.photoUrl!)
                        : null,
                    child: _pendingGoogleAccount!.photoUrl == null
                        ? Text(
                            _profileNameController.text.isNotEmpty
                                ? _profileNameController.text[0].toUpperCase()
                                : 'G',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 18,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Complete Profile',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Icon(
                              Icons.verified,
                              color: Color(0xFF4285F4),
                              size: 18,
                            ),
                          ],
                        ),
                        Text(
                          _pendingGoogleAccount!.email,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color:
                      theme.colorScheme.primaryContainer.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Google sign-in verified! Confirm your name and enter your UPI ID to settle debts with trip mates.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              TextField(
                key: const Key('google_profile_name_field'),
                controller: _profileNameController,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: 'Your Name *',
                  hintText: 'e.g. Supratik',
                  errorText: _profileNameError,
                  prefixIcon: const Icon(Icons.person_outline),
                  helperText:
                      'Pre-filled from your Google account. You can edit this.',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('google_profile_upi_field'),
                controller: _profileUpiController,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: 'Your UPI ID * (Mandatory)',
                  hintText: 'e.g. name@bank or 9876543210@upi',
                  errorText: _profileUpiError,
                  prefixIcon: const Icon(Icons.account_balance),
                  helperText: 'Please add correct UPI ID for seamless settlement',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.amber.shade900.withValues(alpha: 0.25)
                      : Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isDark
                        ? Colors.amber.shade700.withValues(alpha: 0.4)
                        : Colors.amber.shade300,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 18,
                      color:
                          isDark ? Colors.amber.shade300 : Colors.amber.shade800,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Caution: Please add correct UPI ID for seamless settlement',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: isDark
                              ? Colors.amber.shade200
                              : Colors.amber.shade900,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              if (_errorMessage != null) ...[
                _ErrorBanner(message: _errorMessage!),
                const SizedBox(height: 16),
              ],
              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  key: const Key('complete_google_profile_btn'),
                  onPressed: _isLoading ? null : _handleCompleteGoogleProfile,
                  icon: _isLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_circle_outline),
                  label: const Text(
                    'Complete Setup & Continue',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Center(
                child: TextButton(
                  onPressed: _isLoading
                      ? null
                      : () {
                          setState(() {
                            _isGoogleProfileStep = false;
                            _pendingGoogleAccount = null;
                            _errorMessage = null;
                          });
                        },
                  child: const Text('Use a different account'),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: EdgeInsets.fromLTRB(
        24,
        16,
        24,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color:
                      theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.account_circle,
                    color: theme.colorScheme.onPrimaryContainer,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Account & Cloud Profile',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        widget.reason ??
                            'Sign in to sync trips across devices and link your profile',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Method Selector
            SegmentedButton<int>(
              key: const Key('auth_method_segmented_btn'),
              segments: const [
                ButtonSegment(value: 0, label: Text('Google')),
                ButtonSegment(value: 1, label: Text('Email')),
                ButtonSegment(value: 2, label: Text('Phone OTP')),
              ],
              selected: {_selectedTab},
              onSelectionChanged: (set) => setState(() {
                _selectedTab = set.first;
                _errorMessage = null;
                _statusMessage = null;
              }),
            ),
            const SizedBox(height: 20),

            // Tab Content
            if (_selectedTab == 0) ...[
              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  key: const Key('google_oauth_sign_in_btn'),
                  onPressed: _isLoading ? null : _handleGoogleOAuthSignIn,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF1F1F1F),
                    elevation: 1,
                    side: BorderSide(color: Colors.grey.shade300),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: _isLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Container(
                          width: 24,
                          height: 24,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white,
                          ),
                          child: const Center(
                            child: Text(
                              'G',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF4285F4),
                              ),
                            ),
                          ),
                        ),
                  label: const Text(
                    'Sign in with Google',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Authenticates securely with your Google account via Firebase Authentication and lets you set your UPI ID for instant trip settlements.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ] else if (_selectedTab == 1) ...[
              // Email / Password: Separate Sign In and Create Account flows + Password Reset
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<bool>(
                  key: const Key('email_auth_mode_toggle'),
                  segments: const [
                    ButtonSegment(value: false, label: Text('Sign In')),
                    ButtonSegment(value: true, label: Text('Create Account')),
                  ],
                  selected: {_isCreateAccount},
                  onSelectionChanged: (set) => setState(() {
                    _isCreateAccount = set.first;
                    _errorMessage = null;
                    _statusMessage = null;
                  }),
                ),
              ),
              const SizedBox(height: 14),
              if (_isCreateAccount) ...[
                TextField(
                  key: const Key('auth_display_name_field'),
                  controller: _displayNameController,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: 'Full Name (optional)',
                    hintText: 'e.g. Supratik',
                    prefixIcon: const Icon(Icons.person_outline),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                key: const Key('auth_email_field'),
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: 'Email Address',
                  hintText: 'e.g. user@example.com',
                  prefixIcon: const Icon(Icons.email_outlined),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('auth_password_field'),
                controller: _passwordController,
                obscureText: _obscurePassword,
                decoration: InputDecoration(
                  labelText: 'Password',
                  hintText: 'At least 6 characters',
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              if (!_isCreateAccount) ...[
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const Key('forgot_password_btn'),
                    onPressed: _isLoading ? null : _handlePasswordReset,
                    child: const Text('Forgot password?'),
                  ),
                ),
              ] else
                const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  key: Key(
                    _isCreateAccount
                        ? 'email_create_account_btn'
                        : 'email_sign_in_btn',
                  ),
                  onPressed: _isLoading ? null : _handleEmailSubmit,
                  child: _isLoading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(_isCreateAccount ? 'Create Account' : 'Sign In'),
                ),
              ),
            ] else ...[
              // Real +91 Indian Mobile Phone OTP Form via Firebase verifyPhoneNumber
              TextField(
                key: const Key('auth_phone_name_field'),
                controller: _phoneNameController,
                textCapitalization: TextCapitalization.words,
                enabled: !_otpSent,
                decoration: InputDecoration(
                  labelText: 'Your Name (optional)',
                  hintText: 'e.g. Supratik',
                  prefixIcon: const Icon(Icons.person_outline),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('auth_phone_field'),
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                enabled: !_otpSent,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(10),
                ],
                decoration: InputDecoration(
                  labelText: 'Mobile Number',
                  prefixText: '+91 ',
                  hintText: '9876543210',
                  prefixIcon: const Icon(Icons.phone_android),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              if (_otpSent) ...[
                const SizedBox(height: 12),
                TextField(
                  key: const Key('auth_otp_field'),
                  controller: _otpController,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  decoration: InputDecoration(
                    labelText: '6-digit SMS OTP',
                    hintText: 'Enter 6-digit code',
                    prefixIcon: const Icon(Icons.pin),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      key: const Key('phone_change_number_btn'),
                      onPressed: _isLoading
                          ? null
                          : () => setState(() {
                                _otpSent = false;
                                _verificationId = null;
                                _otpController.clear();
                                _statusMessage = null;
                                _errorMessage = null;
                              }),
                      child: const Text('Change number'),
                    ),
                    TextButton(
                      key: const Key('phone_resend_otp_btn'),
                      onPressed: _isLoading
                          ? null
                          : () => _handleSendPhoneOtp(isResend: true),
                      child: const Text('Resend OTP'),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  key: const Key('phone_submit_btn'),
                  onPressed: _isLoading
                      ? null
                      : (_otpSent
                          ? _handleVerifyPhoneOtp
                          : () => _handleSendPhoneOtp()),
                  child: _isLoading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          _otpSent
                              ? 'Verify OTP & Sign In'
                              : 'Send Verification OTP',
                        ),
                ),
              ),
            ],

            if (_statusMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                _statusMessage!,
                style: TextStyle(
                  color: Colors.green.shade700,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],

            if (_errorMessage != null) ...[
              const SizedBox(height: 12),
              _ErrorBanner(message: _errorMessage!),
            ],

            if (!widget.isJoining) ...[
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  key: const Key('continue_as_guest_btn'),
                  onPressed: _isLoading ? null : () => Navigator.of(context).pop(),
                  child: const Text('Continue in Guest Mode (offline)'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  final String message;

  const _ErrorBanner({required this.message});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: theme.colorScheme.error, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: theme.colorScheme.onErrorContainer,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
