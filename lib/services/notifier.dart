import 'dart:ui' show Color;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../core/airlines.dart';
import '../core/airports.dart';
import '../models/pass.dart';
import 'store.dart';
import '../core/i18n.dart';

/// Departure reminders and the "your pass is ready" notification.
class Notifier {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static void Function(String passId)? onOpen;
  static String? launchPassId;

  static AndroidNotificationDetails get _channel => AndroidNotificationDetails(
    'flights',
    tr('Zboruri', 'Flights'),
    channelDescription: tr('Mementouri înainte de plecare și biletul de îmbarcare',
        'Reminders before departure and your boarding pass'),
    importance: Importance.high,
    priority: Priority.high,
    color: const Color(0xFF2B5CE6),
    category: AndroidNotificationCategory.reminder,
  );

  static Future<void> init() async {
    tzdata.initializeTimeZones();
    try {
      await _init();
    } catch (_) {} // the app must start even if notifications cannot
  }

  static Future<void> _init() async {
    await _plugin.initialize(
      const InitializationSettings(
          android: AndroidInitializationSettings('ic_stat_flight')),
      onDidReceiveNotificationResponse: (r) {
        final id = r.payload;
        if (id != null && id.isNotEmpty) onOpen?.call(id);
      },
    );
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true) {
      launchPassId = launch!.notificationResponse?.payload;
    }
  }

  static Future<bool> requestPermission() async {
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      return await android?.requestNotificationsPermission() ?? true;
    } catch (_) {
      return false;
    }
  }

  /// Stable notification ids per pass: base + 0..3.
  static int _base(FlightPass p) => (p.id.hashCode & 0x0FFFFFFF) * 4;

  // Reminders are a convenience: a failure here must never block deleting, importing or
  // refreshing a pass, so every call below swallows plugin errors.
  static Future<void> cancel(FlightPass p) async {
    for (var i = 0; i < 4; i++) {
      try {
        await _plugin.cancel(_base(p) + i);
      } catch (_) {}
    }
  }

  static Future<void> rescheduleAll() async {
    try {
      await _plugin.cancelAll();
    } catch (_) {}
    for (final p in store.upcoming) {
      await schedule(p);
    }
  }

  static Future<void> schedule(FlightPass p) async {
    try {
      await _schedule(p);
    } catch (_) {}
  }

  static Future<void> _schedule(FlightPass p) async {
    // Only the reminders (0..2): a change notification (3) stays until read.
    for (var i = 0; i < 3; i++) {
      await _plugin.cancel(_base(p) + i);
    }
    if (p.archived || p.status == FlightStatus.cancelled) return;
    final dep = Store.departureOf(p).add(Duration(minutes: p.delayMinutes));
    final city = '${Airports.city(p.from)} → ${Airports.city(p.to)}';
    final airline = Airlines.name(p.carrier);
    final where = [
      if (p.terminal.isNotEmpty) 'Terminal ${p.terminal}',
      if (p.gate.isNotEmpty) '${tr('Poarta', 'Gate')} ${p.gate}',
      if (p.seat.isNotEmpty) '${tr('Loc', 'Seat')} ${p.seat}',
    ].join(' · ');
    final time = p.departure == null ? '' : ' ${tr('la', 'at')} ${hmOf(p)}';

    // Without a departure time only the day-before reminder makes sense (at noon).
    final timed = p.departure != null;
    final items = <(int, Duration, String, String)>[
      if (store.remind24h)
        (0, const Duration(hours: 24), tr('Mâine zbori: ${p.flightCode}', 'Flying tomorrow: ${p.flightCode}'),
            '$city$time · $airline'),
      if (store.remind3h && timed)
        (1, const Duration(hours: 3), tr('${p.flightCode} pleacă în 3 ore', '${p.flightCode} departs in 3 hours'),
            [city, if (where.isNotEmpty) where].join(' · ')),
      if (store.remindBoarding && timed)
        (2, const Duration(minutes: 45), tr('Îmbarcare ${p.flightCode}', 'Boarding ${p.flightCode}'),
            '${tr('Atinge ca să deschizi biletul', 'Tap to open your pass')}${where.isEmpty ? '' : ' · $where'}'),
    ];
    for (final it in items) {
      final at = dep.subtract(it.$2);
      if (at.isBefore(DateTime.now())) continue;
      await _plugin.zonedSchedule(
        _base(p) + it.$1,
        it.$3,
        it.$4,
        tz.TZDateTime.from(at, tz.UTC),
        NotificationDetails(android: _channel),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        payload: p.id,
      );
    }
  }

  /// Tells about a new gate, delay or cancellation, if there is one.
  static Future<void> showChange(LiveSnapshot before, FlightPass p) async {
    final c = liveChange(before, p, departs: hmOf(p));
    if (c == null) return;
    final city = '${Airports.city(p.from)} → ${Airports.city(p.to)}';
    await showNow(p, c.$1, [if (c.$2.isNotEmpty) c.$2, city].join(' · '));
  }

  static Future<void> showNow(FlightPass p, String title, String body) async {
    try {
      await _plugin.show(_base(p) + 3, title, body, NotificationDetails(android: _channel), payload: p.id);
    } catch (_) {}
  }

  static String hmOf(FlightPass p) {
    if (p.departure == null) return '';
    if (p.delayMinutes <= 0) return p.departure!;
    return hm(p.departureWall.add(Duration(minutes: p.delayMinutes)));
  }
}
