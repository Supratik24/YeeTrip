import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yeetrip/core/sync/local_share_server.dart';
import 'package:yeetrip/core/sync/remote_sync_repository.dart';
import 'package:yeetrip/core/sync/sync_models.dart';

RemoteTripSnapshot _sampleSnapshot({String inviteCode = 'GOA-782'}) {
  final now = DateTime.utc(2026, 12, 8, 10, 0);
  return RemoteTripSnapshot(
    inviteCode: inviteCode,
    trip: SyncEntityRecord(
      entityId: 'trip-1',
      entityType: SyncEntityType.trip,
      tripId: 'trip-1',
      version: 1,
      updatedAt: now,
      data: {
        'name': 'Goa Getaway',
        'totalBudgetPaise': 5000000,
        'days': 4,
        'currency': 'INR',
        'createdAt': now.toIso8601String(),
        'categoryAllocations': const {'Food': 40, 'Stay': 60},
      },
    ),
    travelers: [
      SyncEntityRecord(
        entityId: 'tr-1',
        entityType: SyncEntityType.traveler,
        tripId: 'trip-1',
        version: 1,
        updatedAt: now,
        data: const {'name': 'Aarav'},
      ),
    ],
    expenses: const [],
  );
}

Future<(int statusCode, String body)> _rawHttp(
  String method,
  Uri uri, {
  List<int>? bodyBytes,
  bool chunked = false,
}) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, uri);
    if (bodyBytes != null) {
      req.headers.contentType = ContentType.json;
      if (chunked) {
        req.headers.chunkedTransferEncoding = true;
      } else {
        req.contentLength = bodyBytes.length;
      }
      req.add(bodyBytes);
    }
    final res = await req.close();
    final body = await utf8.decodeStream(res);
    return (res.statusCode, body);
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('LocalShareServer security and lifecycle', () {
    test('generates fresh 24-char URL-safe secret each start and includes it in hostAddress', () async {
      final server = LocalShareServer(
        localIpFinder: () async => '127.0.0.1',
      );
      addTearDown(server.stop);

      final url1 = await server.start(_sampleSnapshot());
      final secret1 = server.secret;
      expect(secret1, isNotNull);
      expect(secret1!.length, 24);
      expect(RegExp(r'^[A-Za-z0-9\-_]{24}$').hasMatch(secret1), isTrue);
      expect(server.hostAddress, '127.0.0.1:${server.port}/$secret1');
      expect(url1, 'http://127.0.0.1:${server.port}/$secret1/join');

      await server.stop();
      expect(server.secret, isNull);
      expect(server.hostAddress, isNull);

      final url2 = await server.start(_sampleSnapshot());
      final secret2 = server.secret;
      expect(secret2, isNotNull);
      expect(secret2, isNot(equals(secret1)));
      expect(url2, 'http://127.0.0.1:${server.port}/$secret2/join');
    });

    test('returns 403 Forbidden for any request without the valid secret', () async {
      final server = LocalShareServer(
        localIpFinder: () async => '127.0.0.1',
      );
      addTearDown(server.stop);

      await server.start(_sampleSnapshot());
      final base = 'http://127.0.0.1:${server.port}';
      final validSecret = server.secret!;

      // Unauthenticated paths
      expect((await _rawHttp('GET', Uri.parse('$base/'))).$1, HttpStatus.forbidden);
      expect((await _rawHttp('GET', Uri.parse('$base/trip'))).$1, HttpStatus.forbidden);
      expect((await _rawHttp('GET', Uri.parse('$base/sync/pull'))).$1, HttpStatus.forbidden);
      expect((await _rawHttp('GET', Uri.parse('$base/join'))).$1, HttpStatus.forbidden);
      expect(
        (await _rawHttp(
          'POST',
          Uri.parse('$base/sync/push'),
          bodyBytes: utf8.encode('{"tripId":"trip-1","items":[]}'),
        ))
            .$1,
        HttpStatus.forbidden,
      );

      // Wrong-secret paths (different length and same length)
      final tampered =
          '${validSecret.substring(0, validSecret.length - 1)}${validSecret.endsWith('a') ? 'b' : 'a'}';
      expect(
        (await _rawHttp('GET', Uri.parse('$base/wrong-secret/trip'))).$1,
        HttpStatus.forbidden,
      );
      expect(
        (await _rawHttp('GET', Uri.parse('$base/$tampered/trip'))).$1,
        HttpStatus.forbidden,
      );
      await expectLater(
        () => LocalShareServer.fetchFromHost('127.0.0.1:${server.port}'),
        throwsA(isA<Exception>()),
      );
    });

    test('serves authenticated requests and preserves secret across fetch, pull, push, and join HTML', () async {
      var pushedCount = 0;
      final server = LocalShareServer(
        localIpFinder: () async => '127.0.0.1',
      );
      addTearDown(server.stop);

      await server.start(
        _sampleSnapshot(),
        onPushItems: (tripId, items) async {
          pushedCount += items.length;
          return SyncReport(
            success: true,
            message: 'Accepted ${items.length}',
            itemsPushed: items.length,
            timestamp: DateTime.now().toUtc(),
          );
        },
      );

      final hostWithSecret = server.hostAddress!;
      final joinUrl = server.clickableJoinUrl!;

      // fetchFromHost works both with host:port/secret and full .../join URL
      final fetched = await LocalShareServer.fetchFromHost(hostWithSecret);
      expect(fetched.inviteCode, 'GOA-782');
      final fetchedFromJoinUrl = await LocalShareServer.fetchFromHost(joinUrl);
      expect(fetchedFromJoinUrl.trip.tripId, 'trip-1');

      // pullFromHost works with secret
      final pulled = await LocalShareServer.pullFromHost(hostWithSecret);
      expect(pulled?.trip.data['name'], 'Goa Getaway');

      // pushToHost preserves secret (both bare hostAddress and clickableJoinUrl)
      final item = SyncQueueItem(
        id: 'q-1',
        tripId: 'trip-1',
        entityType: SyncEntityType.expense,
        entityId: 'ex-1',
        operation: SyncOperationType.create,
        version: 1,
        updatedAt: DateTime.utc(2026, 12, 8, 10, 5),
        payload: const {'description': 'Lunch'},
        createdAt: DateTime.utc(2026, 12, 8, 10, 5),
      );
      final pushReport = await LocalShareServer.pushToHost(
        joinUrl,
        tripId: 'trip-1',
        items: [item],
      );
      expect(pushReport.success, isTrue);
      expect(pushReport.itemsPushed, 1);
      expect(pushedCount, 1);

      // HTML join page deep link and fallback text include secret
      final (htmlStatus, htmlBody) = await _rawHttp('GET', Uri.parse(joinUrl));
      expect(htmlStatus, HttpStatus.ok);
      expect(htmlBody, contains(Uri.encodeComponent(hostWithSecret)));
      expect(htmlBody, contains(joinUrl));
    });

    test('rejects request bodies over 2 MB with 413 Request Entity Too Large', () async {
      final server = LocalShareServer(
        localIpFinder: () async => '127.0.0.1',
      );
      addTearDown(server.stop);

      await server.start(_sampleSnapshot());
      final pushUri = Uri.parse('http://${server.hostAddress}/sync/push');

      final oversizedBytes = List<int>.filled(
        LocalShareServer.maxRequestBodyBytes + 1,
        0x20, // UTF-8 space
      );

      final (statusKnownLen, _) = await _rawHttp(
        'POST',
        pushUri,
        bodyBytes: oversizedBytes,
        chunked: false,
      );
      expect(statusKnownLen, HttpStatus.requestEntityTooLarge);

      final (statusChunked, _) = await _rawHttp(
        'POST',
        pushUri,
        bodyBytes: oversizedBytes,
        chunked: true,
      );
      expect(statusChunked, HttpStatus.requestEntityTooLarge);
    });

    test('auto-stops after inactivity timeout and defaults to 30 minutes', () async {
      expect(LocalShareServer.defaultInactivityTimeout, const Duration(minutes: 30));

      final server = LocalShareServer(
        inactivityTimeout: const Duration(milliseconds: 150),
        localIpFinder: () async => '127.0.0.1',
      );
      addTearDown(server.stop);

      await server.start(_sampleSnapshot());
      final hostWithSecret = server.hostAddress!;
      expect(server.isRunning, isTrue);

      // Authenticated request resets the timer
      await Future<void>.delayed(const Duration(milliseconds: 80));
      final fetched = await LocalShareServer.fetchFromHost(hostWithSecret);
      expect(fetched.inviteCode, 'GOA-782');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(server.isRunning, isTrue);

      // Once idle for longer than timeout, server stops automatically
      await Future<void>.delayed(const Duration(milliseconds: 220));
      expect(server.isRunning, isFalse);
      expect(server.hostAddress, isNull);
    });
  });
}
