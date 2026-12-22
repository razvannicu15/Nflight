import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../core/airports.dart';
import '../models/pass.dart';
import 'board_api.dart';
import 'notifier.dart';
import 'quota.dart';
import 'status_api.dart';
import 'store.dart';

/// Checks gate and delay while the app is closed, only around a flight.
///
/// One WorkManager job at a time, set for the moment of the next check; each run
/// sets the following one. With no flight close by, nothing is scheduled.
class Background {
  static const _task = 'flight-check';

  /// Leave the last calls of the month for when the user opens the app.
  static const _keepCalls = 30;

  static Future<void> init() async {
    try {
      await Workmanager().initialize(backgroundMain);
    } catch (_) {}
  }

  /// Sets the next check from the current passes (called by the open app).
  static Future<void> plan() => _schedule(ExistingWorkPolicy.replace);

  static Future<void> _schedule(ExistingWorkPolicy policy, {DateTime? lastRun}) async {
    try {
      final now = DateTime.now();
      final at = store.notifyChanges ? nextCheck(now, store.upcoming, lastRun: lastRun) : null;
      if (at == null) {
        // From inside the job there is nothing to cancel: it simply is the last one.
        if (policy == ExistingWorkPolicy.replace) await Workmanager().cancelByUniqueName(_task);
        return;
      }
      await Workmanager().registerOneOffTask(
        _task,
        _task,
        initialDelay: at.difference(now),
        existingWorkPolicy: policy,
        constraints: Constraints(networkType: NetworkType.connected),
      );
    } catch (_) {}
  }

  /// From 12 h before departure: every 2 h, then every 30 min in the last 4 h.
  static (DateTime, DateTime, Duration)? _window(FlightPass p, DateTime now) {
    if (const [FlightStatus.cancelled, FlightStatus.departed, FlightStatus.landed, FlightStatus.diverted]
        .contains(p.status)) {
      return null;
    }
    final dep = Store.departureOf(p).add(Duration(minutes: p.delayMinutes));
    final start = dep.subtract(const Duration(hours: 12));
    // Unknown departure time: the whole day, sparsely, until the time is found.
    final end = dep.add(Duration(hours: p.departure == null ? 12 : 2));
    if (now.isAfter(end)) return null;
    final close = p.departure != null && !now.isBefore(dep.subtract(const Duration(hours: 4)));
    return (start, end, close ? const Duration(minutes: 30) : const Duration(hours: 2));
  }

  static DateTime? nextCheck(DateTime now, Iterable<FlightPass> flights, {DateTime? lastRun}) {
    DateTime? best;
    final soonest = now.add(const Duration(minutes: 15));
    for (final p in flights) {
      final w = _window(p, now);
      if (w == null) continue;
      final (start, end, gap) = w;
      var last = p.statusCheckedAt;
      if (lastRun != null && (last == null || lastRun.isAfter(last))) last = lastRun;
      var at = last == null ? soonest : last.add(gap);
      // Do not sleep past the moment the checks get denser.
      final dense = start.add(const Duration(hours: 8));
      if (p.departure != null && now.isBefore(dense) && at.isAfter(dense)) at = dense;
      if (at.isBefore(start)) at = start;
      if (at.isBefore(soonest)) at = soonest;
      if (at.isAfter(end)) continue;
      if (best == null || at.isBefore(best)) best = at;
    }
    return best;
  }

  static Future<void> _run() async {
    await Future.wait([store.load(background: true), Airports.load()]);
    await Notifier.init();
    final now = DateTime.now();
    if (!store.notifyChanges) return;
    final due = store.upcoming.where((p) {
      final w = _window(p, now);
      return w != null && !now.isBefore(w.$1.subtract(const Duration(minutes: 5)));
    }).toList();
    try {
      if (due.isNotEmpty) {
        final before = {for (final p in due) p.id: LiveSnapshot.of(p)};
        final left = Quota.get(Quota.aerodatabox)?.remaining;
        for (final p in due) {
          final last = p.statusCheckedAt;
          if (last != null && now.difference(last).inMinutes < 10) continue; // the app just did it
          if (left == null || left > _keepCalls) await StatusApi.refresh(p);
        }
        await BoardApi.fillGates();
        for (final p in due) {
          await Notifier.showChange(before[p.id]!, p);
        }
        await store.writeLive(due, now);
      }
    } finally {
      await _schedule(ExistingWorkPolicy.append, lastRun: now);
    }
  }
}

@pragma('vm:entry-point')
void backgroundMain() {
  Workmanager().executeTask((task, input) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      DartPluginRegistrant.ensureInitialized();
      await Background._run();
    } catch (_) {}
    return true; // the next check is already set; no system retry on top of it
  });
}
