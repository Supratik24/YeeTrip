import 'dart:convert';
import 'dart:io' show zlib;

import 'remote_sync_repository.dart';
import 'sync_models.dart';

/// Result of parsing text, a URL, or a QR scan inside the Join Trip flow.
class ParsedInviteInput {
  final String inviteCode;
  final RemoteTripSnapshot? snapshot;
  final String? lanHost;
  final String rawTokenOrCode;

  const ParsedInviteInput({
    required this.inviteCode,
    required this.rawTokenOrCode,
    this.snapshot,
    this.lanHost,
  });

  bool get hasEmbeddedSnapshot => snapshot != null;
  bool get hasLanHost => lanHost != null && lanHost!.isNotEmpty;
}

/// Encoded QR URI along with whether older expenses had to be omitted to keep
/// QR density scannable on mobile cameras.
class InviteQrEncodingResult {
  final String uri;
  final bool includesAllExpenses;
  final int includedExpenseCount;
  final int totalExpenseCount;

  const InviteQrEncodingResult({
    required this.uri,
    required this.includesAllExpenses,
    required this.includedExpenseCount,
    required this.totalExpenseCount,
  });
}

/// Lossless, compressed portable codec for cross-device YeeTrip invitations.
///
/// Allows two separate devices to exchange a trip via QR code, deep link
/// (`yeetrip://join?code=GOA-782&p=...`), WhatsApp message paste, or `.yeetrip`
/// invite file with zero backend server required.
class TripInviteCodec {
  TripInviteCodec._();

  static const String tokenPrefix = 'YEETRIP1:';
  static const int currentVersion = 1;
  static const int defaultMaxQrUriLength = 2100;

  static final RegExp _deepLinkPattern = RegExp(
    r'yeetrip://[^\s<>"]+',
    caseSensitive: false,
  );
  static final RegExp _lanHttpPattern = RegExp(
    r'https?://(\d{1,3}(?:\.\d{1,3}){3}:\d+(?:/(?!(?:join|trip(?:\.json)?|sync)(?:[/?#\s<>"]|$))[A-Za-z0-9\-_]+)?)(?:[^\s<>"]*)',
    caseSensitive: false,
  );
  static final RegExp _tokenPattern = RegExp(
    r'YEETRIP1:[A-Za-z0-9\-_=]+',
    caseSensitive: false,
  );
  static final RegExp _codeInTextPattern = RegExp(
    r'(?:invite\s*code|code)\s*[:\-]?\s*([A-Z0-9]{3}-?[A-Z0-9]{3})',
    caseSensitive: false,
  );

  /// Normalizes `GOA782` or `goa-782` -> `GOA-782`. Returns `null` if invalid.
  static String? normalizeInviteCode(String input) {
    final clean = input.trim().toUpperCase().replaceAll(' ', '');
    if (RegExp(r'^[A-Z0-9]{3}-[A-Z0-9]{3}$').hasMatch(clean)) {
      return clean;
    }
    if (RegExp(r'^[A-Z0-9]{6}$').hasMatch(clean)) {
      return '${clean.substring(0, 3)}-${clean.substring(3)}';
    }
    return null;
  }

  /// Compresses [snapshot] into a URL-safe base64 payload string (`p=...`).
  static String encodeCompressedPayload(
    RemoteTripSnapshot snapshot, {
    int? maxExpenses,
  }) {
    final allExpenses = List<SyncEntityRecord>.from(snapshot.expenses)
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final selectedExpenses = maxExpenses == null
        ? allExpenses
        : allExpenses.take(maxExpenses).toList();

    final tripData = snapshot.trip.data;
    final compact = <String, dynamic>{
      'v': currentVersion,
      'c': snapshot.inviteCode,
      't': {
        'id': snapshot.trip.tripId,
        'n': tripData['name'] as String,
        'b': tripData['totalBudgetPaise'] as int,
        'd': tripData['days'] as int,
        'cu': tripData['currency'] as String? ?? 'INR',
        'ca': _toEpochMs(tripData['createdAt'] as String?),
        if (tripData['destination'] != null) 'dest': tripData['destination'],
        if (tripData['status'] != null) 'st': tripData['status'],
        if (tripData['startDate'] != null)
          'sd': _toEpochMs(tripData['startDate'] as String?),
        if (tripData['endDate'] != null)
          'ed': _toEpochMs(tripData['endDate'] as String?),
        if (tripData['emergencyNotes'] != null)
          'en': tripData['emergencyNotes'],
        'al': tripData['categoryAllocations'] ?? const <String, int>{},
      },
      'tr': snapshot.travelers
          .map(
            (tr) => {
              'id': tr.entityId,
              'n': tr.data['name'] as String,
              if (tr.data['upiVpa'] != null) 'u': tr.data['upiVpa'],
              if (tr.data['phone'] != null) 'ph': tr.data['phone'],
            },
          )
          .toList(),
      'ex': selectedExpenses.map((ex) {
        final d = ex.data;
        final rawSplits = (d['splits'] as List? ?? const []);
        return {
          'id': ex.entityId,
          'ds': d['description'] as String,
          'a': d['amountPaise'] as int,
          'c': d['category'] as String,
          'p': d['paidBy'] as String,
          if (d['source'] != null && d['source'] != 'manual') 'sr': d['source'],
          if (d['confirmed'] == false) 'cf': false,
          if (d['upiTxnId'] != null) 'tx': d['upiTxnId'],
          if (d['notes'] != null) 'no': d['notes'],
          if (d['tags'] is List && (d['tags'] as List).isNotEmpty)
            'tg': d['tags'],
          if (d['originalCurrency'] != null) 'oc': d['originalCurrency'],
          if (d['originalAmountPaise'] != null)
            'oa': d['originalAmountPaise'],
          if (d['exchangeRate'] != null) 'er': d['exchangeRate'],
          if (d['isPersonal'] == true) 'ip': true,
          'ca': _toEpochMs(d['createdAt'] as String?),
          'sp': rawSplits.map((s) {
            final map = s as Map;
            return [map['travelerId'], map['sharePaise']];
          }).toList(),
        };
      }).toList(),
    };

    final jsonBytes = utf8.encode(jsonEncode(compact));
    final compressed = zlib.encode(jsonBytes);
    return base64Url.encode(compressed).replaceAll('=', '');
  }

  /// Encodes a full deep-link invite URI (`yeetrip://join?code=GOA-782&p=...`).
  static String encodeFullUri(RemoteTripSnapshot snapshot) {
    final payload = encodeCompressedPayload(snapshot);
    return Uri(
      scheme: 'yeetrip',
      host: 'join',
      queryParameters: {
        'code': snapshot.inviteCode,
        'p': payload,
      },
    ).toString();
  }

  /// Encodes a shareable `YEETRIP1:...` token for messaging apps.
  static String encodeToken(RemoteTripSnapshot snapshot) {
    return '$tokenPrefix${encodeCompressedPayload(snapshot)}';
  }

  /// Encodes a scannable QR URI, keeping URI length within [maxLength] by
  /// prioritizing trip metadata + travelers + most recent expenses if needed.
  static InviteQrEncodingResult encodeQrUri(
    RemoteTripSnapshot snapshot, {
    bool includeExpenses = true,
    int maxLength = defaultMaxQrUriLength,
    String? lanHost,
  }) {
    final cleanHost = lanHost?.trim().isNotEmpty == true ? lanHost!.trim() : null;
    final totalExpenses = snapshot.expenses.length;
    if (!includeExpenses) {
      final compactUri = Uri(
        scheme: 'yeetrip',
        host: 'join',
        queryParameters: {
          'code': snapshot.inviteCode,
          'host': ?cleanHost,
          'p': encodeCompressedPayload(snapshot, maxExpenses: 0),
        },
      ).toString();
      return InviteQrEncodingResult(
        uri: compactUri,
        includesAllExpenses: totalExpenses == 0,
        includedExpenseCount: 0,
        totalExpenseCount: totalExpenses,
      );
    }

    final fullUri = Uri(
      scheme: 'yeetrip',
      host: 'join',
      queryParameters: {
        'code': snapshot.inviteCode,
        'host': ?cleanHost,
        'p': encodeCompressedPayload(snapshot),
      },
    ).toString();
    if (fullUri.length <= maxLength) {
      return InviteQrEncodingResult(
        uri: fullUri,
        includesAllExpenses: true,
        includedExpenseCount: totalExpenses,
        totalExpenseCount: totalExpenses,
      );
    }

    // Binary search for max expenses that stay within QR scanner comfort limits.
    int low = 0;
    int high = totalExpenses;
    String bestUri = Uri(
      scheme: 'yeetrip',
      host: 'join',
      queryParameters: {
        'code': snapshot.inviteCode,
        'host': ?cleanHost,
        'p': encodeCompressedPayload(snapshot, maxExpenses: 0),
      },
    ).toString();
    int bestCount = 0;

    while (low <= high) {
      final mid = (low + high) ~/ 2;
      final candidate = Uri(
        scheme: 'yeetrip',
        host: 'join',
        queryParameters: {
          'code': snapshot.inviteCode,
          'host': ?cleanHost,
          'p': encodeCompressedPayload(snapshot, maxExpenses: mid),
        },
      ).toString();
      if (candidate.length <= maxLength) {
        bestUri = candidate;
        bestCount = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }

    // Extreme fallback: very large traveler list exceeding QR limits -> code-only link.
    if (bestUri.length > maxLength * 2) {
      return InviteQrEncodingResult(
        uri: Uri(
          scheme: 'yeetrip',
          host: 'join',
          queryParameters: {
            'code': snapshot.inviteCode,
            'host': ?cleanHost,
          },
        ).toString(),
        includesAllExpenses: false,
        includedExpenseCount: 0,
        totalExpenseCount: totalExpenses,
      );
    }

    return InviteQrEncodingResult(
      uri: bestUri,
      includesAllExpenses: bestCount >= totalExpenses,
      includedExpenseCount: bestCount,
      totalExpenseCount: totalExpenses,
    );
  }

  /// Decodes compressed payload (`p` query param or body after `YEETRIP1:`).
  static RemoteTripSnapshot? decodeCompressedPayload(String encodedPayload) {
    try {
      var padded = encodedPayload.trim();
      if (padded.toUpperCase().startsWith(tokenPrefix)) {
        padded = padded.substring(tokenPrefix.length);
      }
      final remainder = padded.length % 4;
      if (remainder != 0) {
        padded = padded.padRight(padded.length + (4 - remainder), '=');
      }

      final bytes = base64Url.decode(padded);
      final jsonStr = utf8.decode(zlib.decode(bytes));
      final map = jsonDecode(jsonStr);
      if (map is! Map) return null;

      final version = map['v'] as int?;
      if (version != currentVersion) return null;

      final rawCode = map['c'] as String?;
      final code = rawCode != null ? normalizeInviteCode(rawCode) : null;
      if (code == null) return null;

      final tMap = map['t'];
      final rawTravelers = map['tr'];
      if (tMap is! Map || rawTravelers is! List || rawTravelers.isEmpty) {
        return null;
      }

      final tripId = (tMap['id'] as String?)?.trim();
      final tripName = (tMap['n'] as String?)?.trim();
      final totalBudgetPaise = tMap['b'];
      final days = tMap['d'];
      if (tripId == null ||
          tripId.isEmpty ||
          tripName == null ||
          tripName.isEmpty ||
          totalBudgetPaise is! int ||
          totalBudgetPaise <= 0 ||
          days is! int ||
          days < 1) {
        return null;
      }

      final createdAt = _fromEpochMs(tMap['ca']) ?? DateTime.now().toUtc();
      final startDate = _fromEpochMs(tMap['sd']);
      final endDate = _fromEpochMs(tMap['ed']);

      final allocMap = <String, int>{};
      final rawAl = tMap['al'];
      if (rawAl is Map) {
        for (final entry in rawAl.entries) {
          final pct = entry.value;
          if (pct is int) {
            allocMap[entry.key.toString()] = pct;
          }
        }
      }

      final tripRecord = SyncEntityRecord(
        entityId: tripId,
        entityType: SyncEntityType.trip,
        tripId: tripId,
        version: 1,
        updatedAt: createdAt,
        data: {
          'name': tripName,
          'totalBudgetPaise': totalBudgetPaise,
          'days': days,
          'currency': (tMap['cu'] as String?) ?? 'INR',
          'createdAt': createdAt.toUtc().toIso8601String(),
          if (tMap['dest'] != null) 'destination': tMap['dest'],
          if (tMap['st'] != null) 'status': tMap['st'],
          if (startDate != null) 'startDate': startDate.toUtc().toIso8601String(),
          if (endDate != null) 'endDate': endDate.toUtc().toIso8601String(),
          if (tMap['en'] != null) 'emergencyNotes': tMap['en'],
          'categoryAllocations': allocMap,
        },
      );

      final travelers = <SyncEntityRecord>[];
      for (final rawTr in rawTravelers) {
        if (rawTr is! Map) continue;
        final trId = (rawTr['id'] as String?)?.trim();
        final trName = (rawTr['n'] as String?)?.trim();
        if (trId == null || trId.isEmpty || trName == null || trName.isEmpty) {
          continue;
        }
        travelers.add(
          SyncEntityRecord(
            entityId: trId,
            entityType: SyncEntityType.traveler,
            tripId: tripId,
            version: 1,
            updatedAt: createdAt,
            data: {
              'name': trName,
              if (rawTr['u'] != null) 'upiVpa': rawTr['u'],
              if (rawTr['ph'] != null) 'phone': rawTr['ph'],
            },
          ),
        );
      }
      if (travelers.isEmpty) return null;

      final expenses = <SyncEntityRecord>[];
      final rawExpenses = map['ex'];
      if (rawExpenses is List) {
        for (final rawEx in rawExpenses) {
          if (rawEx is! Map) continue;
          final exId = (rawEx['id'] as String?)?.trim();
          final desc = (rawEx['ds'] as String?)?.trim();
          final amountPaise = rawEx['a'];
          final cat = (rawEx['c'] as String?)?.trim();
          final paidBy = (rawEx['p'] as String?)?.trim();
          if (exId == null ||
              desc == null ||
              amountPaise is! int ||
              cat == null ||
              paidBy == null) {
            continue;
          }

          final exCreatedAt = _fromEpochMs(rawEx['ca']) ?? createdAt;
          final splits = <Map<String, dynamic>>[];
          final rawSplits = rawEx['sp'];
          if (rawSplits is List) {
            for (final sp in rawSplits) {
              if (sp is List && sp.length >= 2 && sp[1] is int) {
                splits.add({
                  'travelerId': sp[0].toString(),
                  'sharePaise': sp[1] as int,
                });
              } else if (sp is Map) {
                splits.add({
                  'travelerId': sp['travelerId'].toString(),
                  'sharePaise': sp['sharePaise'] as int,
                });
              }
            }
          }

          expenses.add(
            SyncEntityRecord(
              entityId: exId,
              entityType: SyncEntityType.expense,
              tripId: tripId,
              version: 1,
              updatedAt: exCreatedAt,
              data: {
                'description': desc,
                'amountPaise': amountPaise,
                'category': cat,
                'paidBy': paidBy,
                'source': (rawEx['sr'] as String?) ?? 'manual',
                'confirmed': rawEx['cf'] as bool? ?? true,
                if (rawEx['tx'] != null) 'upiTxnId': rawEx['tx'],
                if (rawEx['no'] != null) 'notes': rawEx['no'],
                if (rawEx['tg'] is List) 'tags': rawEx['tg'],
                if (rawEx['oc'] != null) 'originalCurrency': rawEx['oc'],
                if (rawEx['oa'] != null) 'originalAmountPaise': rawEx['oa'],
                if (rawEx['er'] != null) 'exchangeRate': rawEx['er'],
                if (rawEx['ip'] == true) 'isPersonal': true,
                'createdAt': exCreatedAt.toUtc().toIso8601String(),
                'splits': splits,
              },
            ),
          );
        }
      }

      return RemoteTripSnapshot(
        inviteCode: code,
        trip: tripRecord,
        travelers: travelers,
        expenses: expenses,
      );
    } catch (_) {
      return null;
    }
  }

  /// Extracts either a full embedded invite snapshot OR a 6-character code from
  /// pasted text, WhatsApp invite message, QR payload, or `yeetrip://join?...`.
  static ParsedInviteInput? extract(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return null;

    // 1. Look for `yeetrip://...` URI anywhere in the pasted text
    final linkMatch = _deepLinkPattern.firstMatch(trimmed);
    if (linkMatch != null) {
      final rawUri = linkMatch.group(0)!;
      final uri = Uri.tryParse(rawUri);
      if (uri != null) {
        final hostParam = uri.queryParameters['host']?.trim();
        final payloadParam = uri.queryParameters['p'];
        if (payloadParam != null && payloadParam.isNotEmpty) {
          final snapshot = decodeCompressedPayload(payloadParam);
          if (snapshot != null) {
            return ParsedInviteInput(
              inviteCode: snapshot.inviteCode,
              snapshot: snapshot,
              lanHost: (hostParam != null && hostParam.isNotEmpty)
                  ? hostParam
                  : null,
              rawTokenOrCode: rawUri,
            );
          }
        }
        final codeParam = uri.queryParameters['code'];
        if (codeParam != null) {
          final normalized = normalizeInviteCode(codeParam);
          if (normalized != null) {
            return ParsedInviteInput(
              inviteCode: normalized,
              lanHost: (hostParam != null && hostParam.isNotEmpty)
                  ? hostParam
                  : null,
              rawTokenOrCode: rawUri,
            );
          }
        }
      }
    }

    // 1b. Look for local Wi-Fi / Hotspot URL (`http://192.168.x.x:PORT/join`)
    final lanMatch = _lanHttpPattern.firstMatch(trimmed);
    if (lanMatch != null) {
      final hostPort = lanMatch.group(1)!;
      final codeHint = _codeInTextPattern.firstMatch(trimmed)?.group(1);
      final normalizedCode =
          codeHint != null ? normalizeInviteCode(codeHint) : null;
      return ParsedInviteInput(
        inviteCode: normalizedCode ?? 'WIFI-01',
        lanHost: hostPort,
        rawTokenOrCode: lanMatch.group(0)!,
      );
    }

    // 2. Look for `YEETRIP1:<base64url>` standalone token in pasted text
    final tokenMatch = _tokenPattern.firstMatch(trimmed);
    if (tokenMatch != null) {
      final rawToken = tokenMatch.group(0)!;
      final snapshot = decodeCompressedPayload(rawToken);
      if (snapshot != null) {
        return ParsedInviteInput(
          inviteCode: snapshot.inviteCode,
          snapshot: snapshot,
          rawTokenOrCode: rawToken,
        );
      }
    }

    // 3. Direct 6-char invite code (e.g. `GOA-782` or `goa782`)
    final directCode = normalizeInviteCode(trimmed);
    if (directCode != null) {
      return ParsedInviteInput(
        inviteCode: directCode,
        rawTokenOrCode: directCode,
      );
    }

    // 4. Labeled code inside pasted share text (e.g. "Use Invite Code: GOA-782")
    final textCodeMatch = _codeInTextPattern.firstMatch(trimmed);
    if (textCodeMatch != null) {
      final candidate = normalizeInviteCode(textCodeMatch.group(1) ?? '');
      if (candidate != null) {
        return ParsedInviteInput(
          inviteCode: candidate,
          rawTokenOrCode: candidate,
        );
      }
    }

    return null;
  }

  static int _toEpochMs(String? iso) {
    if (iso == null) return DateTime.now().toUtc().millisecondsSinceEpoch;
    return DateTime.tryParse(iso)?.toUtc().millisecondsSinceEpoch ??
        DateTime.now().toUtc().millisecondsSinceEpoch;
  }

  static DateTime? _fromEpochMs(dynamic value) {
    if (value is! int) return null;
    return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
  }
}
