import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/auth/auth_models.dart';
import '../../../../core/auth/auth_providers.dart';
import '../../../../core/money.dart';
import '../../../../core/sync/local_share_server.dart';
import '../../../../core/sync/remote_sync_repository.dart';
import '../../../../core/sync/sync_providers.dart';
import '../../../../core/sync/trip_invite_codec.dart';
import '../../../../data/providers.dart';
import '../../../auth/presentation/widgets/auth_modal.dart';
import '../../../trips/domain/trip_model.dart';
import '../../../trips/services/trip_backup_service.dart';
import 'qr_scanner_dialog.dart';

/// Modal dialog allowing users to join a collaborative YeeTrip via:
/// - An invite code (e.g. `GOA-7K2M-9XQ4-HT3P`, legacy `GOA-782`)
/// - A compressed offline `yeetrip://join?code=...&p=...` QR scan or link
/// - A WhatsApp/clipboard `YEETRIP1:...` invite token or `.yeetrip`/`.json` file
class JoinTripDialog extends ConsumerStatefulWidget {
  final String? initialInviteInput;

  const JoinTripDialog({
    super.key,
    this.initialInviteInput,
  });

  @override
  ConsumerState<JoinTripDialog> createState() => _JoinTripDialogState();
}

class _JoinTripDialogState extends ConsumerState<JoinTripDialog> {
  final _controller = TextEditingController();
  final _upiController = TextEditingController();
  bool _isLoading = false;
  String? _errorMessage;
  String? _upiErrorMessage;

  RemoteTripSnapshot? _embeddedSnapshot;
  String? _embeddedCode;
  String? _lanHost;

  @override
  void initState() {
    super.initState();
    final currentUpi = ref.read(currentUserProvider)?.defaultUpiVpa;
    if (currentUpi != null && currentUpi.isNotEmpty) {
      _upiController.text = currentUpi;
    }
    final initial = widget.initialInviteInput?.trim();
    if (initial != null && initial.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _applyInviteInput(initial);
        }
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _upiController.dispose();
    super.dispose();
  }

  void _applyInviteInput(String rawInput) {
    final parsed = TripInviteCodec.extract(rawInput);
    if (parsed != null) {
      setState(() {
        _controller.text = parsed.hasLanHost && !parsed.hasEmbeddedSnapshot
            ? 'http://${parsed.lanHost}/join'
            : parsed.inviteCode;
        _controller.selection = TextSelection.collapsed(
          offset: _controller.text.length,
        );
        _embeddedSnapshot = parsed.snapshot;
        _embeddedCode = parsed.hasEmbeddedSnapshot ? parsed.inviteCode : null;
        _lanHost = parsed.lanHost;
        _errorMessage = null;
      });
    } else {
      setState(() {
        _controller.text = rawInput.trim();
        _controller.selection = TextSelection.collapsed(
          offset: _controller.text.length,
        );
        _embeddedSnapshot = null;
        _embeddedCode = null;
        _lanHost = null;
        _errorMessage = null;
      });
    }
  }

  void _onCodeFieldChanged(String value) {
    final parsed = TripInviteCodec.extract(value);
    if (parsed != null && (parsed.hasEmbeddedSnapshot || parsed.hasLanHost)) {
      setState(() {
        _embeddedSnapshot = parsed.snapshot;
        _embeddedCode = parsed.hasEmbeddedSnapshot ? parsed.inviteCode : null;
        _lanHost = parsed.lanHost;
        if (parsed.hasEmbeddedSnapshot) {
          _controller.text = parsed.inviteCode;
          _controller.selection = TextSelection.collapsed(
            offset: _controller.text.length,
          );
        }
        _errorMessage = null;
      });
      return;
    }

    if ((_embeddedSnapshot != null || _lanHost != null) &&
        TripInviteCodec.normalizeInviteCode(value) != _embeddedCode) {
      setState(() {
        _embeddedSnapshot = null;
        _embeddedCode = null;
        _lanHost = null;
      });
    } else if (_errorMessage != null) {
      setState(() => _errorMessage = null);
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      setState(() => _errorMessage = 'Clipboard is empty');
      return;
    }
    final parsed = TripInviteCodec.extract(text);
    if (parsed == null) {
      setState(
        () => _errorMessage =
            'Clipboard does not contain a valid YeeTrip invite link or code',
      );
      return;
    }
    _applyInviteInput(text);
  }

  Future<void> _importFromFile() async {
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['yeetrip', 'json', 'txt'],
      );
      if (picked.isEmpty || !mounted) return;

      final content = await picked.first.xFile.readAsString();
      if (!mounted) return;

      final parsed = TripInviteCodec.extract(content);
      if (parsed != null) {
        _applyInviteInput(content);
        return;
      }

      // Check if file is a full `.yeetrip.json` trip package and join directly
      await _joinFromBackupJson(content);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = 'Could not read invite file: $e';
        });
      }
    }
  }

  Future<void> _joinFromBackupJson(String jsonContent) async {
    final authResult = await _ensureSignedInAndUpi();
    if (authResult == null) return;
    final upi = authResult;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _upiErrorMessage = null;
    });

    try {
      final db = ref.read(databaseProvider);
      final backupService = TripBackupService(db);
      final newTripId = await backupService.restoreTripFromJson(jsonContent);

      final auth = ref.read(authServiceProvider);
      await auth.updateProfile(defaultUpiVpa: upi);

      final currentUser = ref.read(currentUserProvider);
      final engine = ref.read(syncEngineProvider);
      if (currentUser != null) {
        await engine.ensureJoiningTraveler(
          tripId: newTripId,
          name: currentUser.displayName,
          upiVpa: upi,
        );
        final migration = ref.read(profileMigrationServiceProvider);
        await migration.linkProfileToLocalTrips(
          currentUser.copyWith(defaultUpiVpa: upi),
        );
      }

      final trip = await ref.read(tripRepositoryProvider).getTripById(newTripId);
      if (!mounted) return;

      final router = GoRouter.maybeOf(context);
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.of(context).pop(trip);
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            trip != null
                ? 'Successfully joined "${trip.name}"!'
                : 'Trip imported successfully!',
          ),
          backgroundColor: Colors.green.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
      if (trip != null) {
        router?.go('/trips/${trip.id}');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = e.toString().replaceFirst('FormatException: ', '');
        });
      }
    }
  }

  /// Ensures user is signed in and UPI ID is valid; returns trimmed UPI or null.
  Future<String?> _ensureSignedInAndUpi() async {
    final auth = ref.read(authServiceProvider);
    if (auth.currentState.isGuest) {
      final user = await showModalBottomSheet<UserProfile>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => AuthModal(
          reason: 'Sign in or create an account to join this trip',
          isJoining: true,
          prefilledUpi: _upiController.text.trim().isNotEmpty
              ? _upiController.text.trim()
              : null,
        ),
      );
      if (!mounted) return null;
      if (user == null) {
        setState(() => _errorMessage = 'Sign-in is required to join a trip');
        return null;
      }
      if (user.defaultUpiVpa != null && user.defaultUpiVpa!.isNotEmpty) {
        _upiController.text = user.defaultUpiVpa!;
      }
    }

    final upi = _upiController.text.trim();
    if (upi.isEmpty) {
      setState(() => _upiErrorMessage = 'UPI ID is required to join a trip');
      return null;
    }

    if (!RegExp(r'^[\w.\-]+@[\w.\-]+$').hasMatch(upi)) {
      setState(
        () =>
            _upiErrorMessage = 'Enter a valid UPI ID (e.g. name@okhdfcbank)',
      );
      return null;
    }

    return upi;
  }

  Future<void> _handleJoin() async {
    final rawInput = _controller.text.trim();
    if (rawInput.isEmpty && _embeddedSnapshot == null) {
      setState(() => _errorMessage = 'Please enter an invite code');
      return;
    }

    final parsed = TripInviteCodec.extract(rawInput);
    var snapshot = _embeddedSnapshot ?? parsed?.snapshot;
    final lanHost = _lanHost ?? parsed?.lanHost;
    final code = snapshot?.inviteCode ?? parsed?.inviteCode;

    if (code == null && lanHost == null) {
      setState(() => _errorMessage = 'Code must be in ABC-123 format');
      return;
    }

    final upi = await _ensureSignedInAndUpi();
    if (upi == null) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _upiErrorMessage = null;
    });

    try {
      final auth = ref.read(authServiceProvider);
      final engine = ref.read(syncEngineProvider);
      final currentUser = ref.read(currentUserProvider);

      if (snapshot == null && lanHost != null) {
        snapshot = await LocalShareServer.fetchFromHost(lanHost);
      }

      final TripWithDetails trip;
      if (snapshot != null) {
        trip = await engine.joinFromSnapshot(
          snapshot,
          joiningTravelerName: currentUser?.displayName,
          joiningTravelerUpi: upi,
        );
      } else {
        trip = await engine.joinTripByCode(code!);
        if (currentUser != null) {
          await engine.ensureJoiningTraveler(
            tripId: trip.id,
            name: currentUser.displayName,
            upiVpa: upi,
          );
        }
      }
      if (lanHost != null && lanHost.isNotEmpty) {
        await engine.attachLanHost(trip.id, lanHost);
      } else if (engine.hasLiveTransport(trip.id)) {
        engine.scheduleAutoSync(trip.id);
      }

      // Save confirmed mandatory UPI to profile & sync across local trips
      await auth.updateProfile(defaultUpiVpa: upi);

      final updatedUser = ref.read(currentUserProvider);
      if (updatedUser != null) {
        final migration = ref.read(profileMigrationServiceProvider);
        await migration.linkProfileToLocalTrips(
          updatedUser.copyWith(defaultUpiVpa: upi),
        );
      }

      if (mounted) {
        final router = GoRouter.maybeOf(context);
        final messenger = ScaffoldMessenger.maybeOf(context);
        Navigator.of(context).pop(trip);
        messenger?.showSnackBar(
          SnackBar(
            content: Text('Successfully joined "${trip.name}"!'),
            backgroundColor: Colors.green.shade700,
            behavior: SnackBarBehavior.floating,
          ),
        );
        router?.go('/trips/${trip.id}');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _scanQrCode() async {
    final scanned = await QrScannerDialog.show(context);
    if (scanned != null && mounted) {
      _applyInviteInput(scanned);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final embedded = _embeddedSnapshot;
    final embeddedName = embedded?.trip.data['name'] as String?;
    final embeddedBudget = embedded?.trip.data['totalBudgetPaise'] as int?;
    final embeddedCurrency =
        embedded?.trip.data['currency'] as String? ?? 'INR';

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.group_add, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          const Text('Join Trip'),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Enter the invite code, paste a Wi-Fi link / invite token, or scan your friend\'s QR code.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('invite_code_input'),
              controller: _controller,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              onChanged: _onCodeFieldChanged,
              decoration: InputDecoration(
                labelText: 'Invite Code / Wi-Fi Link *',
                hintText: 'GOA-7K2M-9XQ4-HT3P or http://192.168...',
                errorText: _errorMessage,
                errorMaxLines: 4,
                prefixIcon: const Icon(Icons.key),
                suffixIcon: IconButton(
                  key: const Key('scan_invite_qr_btn'),
                  icon: const Icon(Icons.qr_code_scanner),
                  tooltip: 'Scan Invite QR Code',
                  onPressed: _isLoading ? null : _scanQrCode,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onSubmitted: (_) => _handleJoin(),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ActionChip(
                  key: const Key('paste_invite_link_btn'),
                  avatar: const Icon(Icons.content_paste, size: 16),
                  label: const Text('Paste Link'),
                  onPressed: _isLoading ? null : _pasteFromClipboard,
                ),
                ActionChip(
                  key: const Key('import_invite_file_btn'),
                  avatar: const Icon(Icons.file_open_outlined, size: 16),
                  label: const Text('Import File'),
                  onPressed: _isLoading ? null : _importFromFile,
                ),
              ],
            ),
            if (embedded != null && embeddedName != null) ...[
              const SizedBox(height: 10),
              Container(
                key: const Key('embedded_invite_preview'),
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.green.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.green.shade200),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.check_circle,
                      color: Colors.green.shade700,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Ready to join offline: "$embeddedName" • ${embedded.travelers.length} travelers'
                        '${embeddedBudget != null ? " • ${Money.formatAmount(embeddedBudget, currencyCode: embeddedCurrency)}" : ""}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.green.shade900,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (_lanHost != null) ...[
              const SizedBox(height: 10),
              Container(
                key: const Key('lan_invite_preview'),
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.blue.shade200),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.wifi_tethering,
                      color: Colors.blue.shade700,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Connected to friend on Wi-Fi ($_lanHost). Tap Join Trip below!',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.blue.shade900,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            TextField(
              key: const Key('join_trip_upi_input'),
              controller: _upiController,
              keyboardType: TextInputType.emailAddress,
              onChanged: (_) {
                if (_upiErrorMessage != null) {
                  setState(() => _upiErrorMessage = null);
                }
              },
              decoration: InputDecoration(
                labelText: 'Your UPI ID * (Required)',
                hintText: 'e.g. name@bank or 9876543210@upi',
                helperText:
                    'Caution: Please add correct UPI ID for seamless settlement',
                errorText: _upiErrorMessage,
                prefixIcon: const Icon(Icons.account_balance),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onSubmitted: (_) => _handleJoin(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isLoading ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('submit_join_trip_btn'),
          onPressed: _isLoading ? null : _handleJoin,
          child: _isLoading
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Join Trip'),
        ),
      ],
    );
  }
}
