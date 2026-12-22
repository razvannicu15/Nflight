import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nflight/core/airports.dart';
import 'package:nflight/core/i18n.dart';
import 'package:nflight/models/pass.dart';
import 'package:nflight/services/background.dart';
import 'package:nflight/services/store.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;

FlightPass pass({String? dep = '18:00'}) => FlightPass(
    from: 'CLJ', to: 'LTN', carrier: 'W6', flightNumber: '3141', date: '2026-12-25', departure: dep, pnr: 'ABC');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await Airports.load();
    setLanguage('ro');
  });

  DateTime at(int d, int h, [int m = 0]) => Airports.toInstant('CLJ', DateTime(2026, 12, d, h, m));

  test('nothing is scheduled without a flight, or after it left', () {
    expect(Background.nextCheck(at(22, 12), []), isNull);
    expect(Background.nextCheck(at(25, 18, 10), [pass()..status = FlightStatus.departed]), isNull);
    expect(Background.nextCheck(at(25, 12), [pass()..status = FlightStatus.cancelled]), isNull);
    expect(Background.nextCheck(at(25, 21), [pass()]), isNull);
  });

  test('first check 12 h before, then 2 h, then 30 min', () {
    bool same(DateTime? a, DateTime b) => a != null && a.isAtSameMomentAs(b);
    expect(same(Background.nextCheck(at(22, 12), [pass()]), at(25, 6)), isTrue);
    expect(same(Background.nextCheck(at(25, 6), [pass()], lastRun: at(25, 6)), at(25, 8)), isTrue);
    expect(same(Background.nextCheck(at(25, 13), [pass()], lastRun: at(25, 13)), at(25, 14)), isTrue);
    expect(same(Background.nextCheck(at(25, 15), [pass()], lastRun: at(25, 15)), at(25, 15, 30)), isTrue);
  });

  test('number of checks per flight stays small', () {
    var n = 0;
    DateTime now = at(24, 12);
    DateTime? last;
    while (true) {
      final next = Background.nextCheck(now, [pass()], lastRun: last);
      if (next == null) break;
      now = last = next;
      n++;
    }
    expect(n, inInclusiveRange(10, 18));
  });

  test('only useful changes are announced', () {
    const old = LiveSnapshot(FlightStatus.scheduled, 0, '');
    expect(liveChange(old, pass()..status = FlightStatus.boarding), isNull);
    expect(liveChange(old, pass()..delayMinutes = 9), isNull);
    expect(liveChange(old, pass()..gate = 'A4')!.$1, 'W6 3141: poarta A4');
    expect(liveChange(const LiveSnapshot(FlightStatus.scheduled, 0, 'B2'), pass()..gate = 'A4')!.$1,
        'W6 3141: poarta A4 (era B2)');
    expect(liveChange(old, pass()..delayMinutes = 40, departs: '18:40')!.$1,
        'W6 3141: întârziere 40 min · pleacă la 18:40');
    expect(liveChange(const LiveSnapshot(FlightStatus.delayed, 40, ''), pass()..delayMinutes = 45), isNull);
    expect(liveChange(old, pass()..status = FlightStatus.cancelled)!.$1, 'W6 3141 anulat');
    expect(liveChange(const LiveSnapshot(FlightStatus.cancelled, 0, ''), pass()..status = FlightStatus.cancelled), isNull);
  });

  test('the background check leaves the main file alone and the app takes its findings once', () async {
    final dir = await Directory.systemTemp.createTemp('nflight');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);

    final app = Store();
    await app.load();
    final p = app.upsert(pass());
    app.upsert(pass()..passenger = 'Ana');
    await app.save();
    final file = File('${dir.path}/nflight.json');
    final before = await file.readAsString();

    final bg = Store();
    await bg.load(background: true);
    final q = bg.byId(p.id)!..gate = 'A4';
    await bg.save();
    await bg.writeLive([q], DateTime.now());
    expect(await file.readAsString(), before);

    await app.mergeLive();
    expect(app.byId(p.id)!.gate, 'A4');

    // A later manual edit is not overwritten by the same findings.
    app.byId(p.id)!.gate = 'C1';
    await app.save();
    await app.mergeLive();
    expect(app.byId(p.id)!.gate, 'C1');
    final again = Store();
    await again.load();
    expect(again.byId(p.id)!.gate, 'C1');
    await dir.delete(recursive: true);
  });
}
