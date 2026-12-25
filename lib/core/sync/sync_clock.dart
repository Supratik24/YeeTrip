/// Hybrid-logical clock used to stamp sync mutations.
///
/// Guarantees:
/// * Timestamps from this device never go backwards, even if the wall clock is
///   changed by the user or NTP.
/// * After observing a remote record, every later local edit is stamped
///   *after* it, so "I saw your change and then edited" always wins over the
///   change it saw, even when this phone's clock is behind.
/// * Remote timestamps that are implausibly far in the future (a phone with a
///   wrong clock) are not adopted, so one bad clock cannot poison the group.
class SyncClock {
  SyncClock({DateTime Function()? wallClock})
    : _wallClock = wallClock ?? (() => DateTime.now().toUtc());

  static final SyncClock instance = SyncClock();

  /// Max tolerated clock skew between devices.
  static const Duration maxDrift = Duration(minutes: 5);

  final DateTime Function() _wallClock;
  DateTime _last = DateTime.fromMicrosecondsSinceEpoch(0, isUtc: true);

  DateTime get wallNow => _wallClock();

  /// Returns a strictly increasing UTC timestamp for a new local mutation.
  DateTime now() {
    final wall = _wallClock();
    _last = wall.isAfter(_last)
        ? wall
        : _last.add(const Duration(microseconds: 1));
    return _last;
  }

  /// Folds a timestamp observed on a remote record into the local clock.
  void observe(DateTime remote) {
    final utc = remote.toUtc();
    if (utc.isAfter(_wallClock().add(maxDrift))) return;
    if (utc.isAfter(_last)) _last = utc;
  }

  /// Caps [t] to `wallNow + maxDrift` for comparisons, limiting the advantage
  /// of a device whose clock runs ahead.
  DateTime clampForCompare(DateTime t) {
    final ceiling = _wallClock().add(maxDrift);
    final utc = t.toUtc();
    return utc.isAfter(ceiling) ? ceiling : utc;
  }
}
