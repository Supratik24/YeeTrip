import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_logger.dart';
import '../constants/currencies.dart';

/// Exchange-rate quote with provenance metadata (live/cached vs static offline fallback).
class FxRateQuote {
  final double rate;
  final bool isLive;
  final DateTime? updatedAt;

  const FxRateQuote({
    required this.rate,
    required this.isLive,
    this.updatedAt,
  });
}

/// Fetches and caches live currency exchange rates in [SharedPreferences],
/// falling back gracefully to [TripCurrency.suggestedRate] when offline.
class FxRateService {
  static const _ratesKey = 'yeetrip_fx_rates_usd_v1';
  static const _updatedAtKey = 'yeetrip_fx_rates_at_v1';
  static const Duration cacheTtl = Duration(hours: 12);

  final HttpClient? _httpClient;

  FxRateService([this._httpClient]);

  Future<FxRateQuote> getRate({
    required String fromCurrency,
    required String toCurrency,
    bool forceRefresh = false,
  }) async {
    final from = fromCurrency.trim().toUpperCase();
    final to = toCurrency.trim().toUpperCase();
    if (from == to) {
      return const FxRateQuote(rate: 1.0, isLive: true);
    }

    final cached = await _loadCached();
    final now = DateTime.now().toUtc();
    if (!forceRefresh &&
        cached != null &&
        now.difference(cached.updatedAt) < cacheTtl) {
      final rate = _computeCrossRate(cached.ratesFromUsd, from, to);
      if (rate != null) {
        return FxRateQuote(
          rate: rate,
          isLive: true,
          updatedAt: cached.updatedAt,
        );
      }
    }

    try {
      final fetched = await _fetchUsdBaseRates();
      if (fetched != null && fetched.isNotEmpty) {
        await _saveCached(fetched, now);
        final rate = _computeCrossRate(fetched, from, to);
        if (rate != null) {
          return FxRateQuote(rate: rate, isLive: true, updatedAt: now);
        }
      }
    } catch (e, st) {
      AppLogger.logError('Live FX fetch failed; using fallback rate', e, st);
    }

    if (cached != null) {
      final stale = _computeCrossRate(cached.ratesFromUsd, from, to);
      if (stale != null) {
        return FxRateQuote(
          rate: stale,
          isLive: true,
          updatedAt: cached.updatedAt,
        );
      }
    }

    return FxRateQuote(
      rate: TripCurrency.suggestedRate(from, to),
      isLive: false,
    );
  }

  static double? _computeCrossRate(
    Map<String, double> usdRates,
    String from,
    String to,
  ) {
    final fromPerUsd = from == 'USD' ? 1.0 : usdRates[from];
    final toPerUsd = to == 'USD' ? 1.0 : usdRates[to];
    if (fromPerUsd == null ||
        toPerUsd == null ||
        fromPerUsd <= 0 ||
        toPerUsd <= 0) {
      return null;
    }
    return double.parse((toPerUsd / fromPerUsd).toStringAsFixed(4));
  }

  Future<Map<String, double>?> _fetchUsdBaseRates() async {
    final client = _httpClient ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 6);
    try {
      final uri = Uri.parse('https://open.er-api.com/v6/latest/USD');
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 6));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        await res.drain<void>();
        return null;
      }
      final body = await utf8.decodeStream(res);
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final rawRates = decoded['rates'];
      if (rawRates is! Map) return null;
      final result = <String, double>{};
      for (final entry in rawRates.entries) {
        final v = entry.value;
        if (v is num && v > 0) {
          result[entry.key.toString().toUpperCase()] = v.toDouble();
        }
      }
      return result;
    } finally {
      if (_httpClient == null) {
        client.close();
      }
    }
  }

  Future<({Map<String, double> ratesFromUsd, DateTime updatedAt})?>
      _loadCached() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_ratesKey);
      final tsRaw = prefs.getString(_updatedAtKey);
      if (raw == null || tsRaw == null) return null;
      final ts = DateTime.tryParse(tsRaw);
      final decoded = jsonDecode(raw);
      if (ts == null || decoded is! Map) return null;
      final map = <String, double>{};
      for (final entry in decoded.entries) {
        final v = entry.value;
        if (v is num && v > 0) {
          map[entry.key.toString().toUpperCase()] = v.toDouble();
        }
      }
      return (ratesFromUsd: map, updatedAt: ts);
    } catch (e, st) {
      AppLogger.logError('Failed to read cached FX rates', e, st);
      return null;
    }
  }

  Future<void> _saveCached(
    Map<String, double> rates,
    DateTime updatedAt,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_ratesKey, jsonEncode(rates));
      await prefs.setString(_updatedAtKey, updatedAt.toUtc().toIso8601String());
    } catch (e, st) {
      AppLogger.logError('Failed to cache FX rates', e, st);
    }
  }
}

/// Riverpod provider for cached/live currency conversion.
final fxRateServiceProvider = Provider<FxRateService>((ref) => FxRateService());
