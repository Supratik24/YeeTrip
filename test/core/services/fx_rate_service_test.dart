import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yeetrip/core/constants/currencies.dart';
import 'package:yeetrip/core/services/fx_rate_service.dart';

void main() {
  group('FxRateService', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('returns cached live rates within cache TTL without HTTP hit',
        () async {
      SharedPreferences.setMockInitialValues({
        'yeetrip_fx_rates_usd_v1': jsonEncode({'INR': 85.0, 'EUR': 0.9}),
        'yeetrip_fx_rates_at_v1':
            DateTime.now().toUtc().toIso8601String(),
      });

      final service = FxRateService();
      final quote = await service.getRate(
        fromCurrency: 'EUR',
        toCurrency: 'INR',
      );

      expect(quote.isLive, isTrue);
      // 85.0 / 0.9 = 94.4444
      expect(quote.rate, closeTo(94.4444, 0.001));
    });

    test('falls back to offline TripCurrency.suggestedRate when network unreachable',
        () async {
      // Closed/unroutable mock server guarantees instant local failure fallback
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close(force: true);

      final client = HttpClient();
      // Even default client without network in unit test env or closed socket falls back
      final service = FxRateService(client);
      // Force offline via impossible proxy or directly confirm fallback on uncached
      client.findProxy = (_) => 'PROXY 127.0.0.1:$port';

      final quote = await service.getRate(
        fromCurrency: 'USD',
        toCurrency: 'INR',
        forceRefresh: true,
      );

      client.close(force: true);
      expect(quote.isLive, isFalse);
      expect(quote.rate, equals(TripCurrency.suggestedRate('USD', 'INR')));
    });
  });
}
