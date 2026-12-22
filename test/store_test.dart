import 'package:flutter_test/flutter_test.dart';
import 'package:nflight/core/airports.dart';
import 'package:nflight/models/pass.dart';
import 'package:nflight/services/board_api.dart';
import 'package:nflight/services/importer.dart';
import 'package:nflight/services/store.dart';
import 'package:nflight/core/i18n.dart';
import 'package:nflight/ui/widgets.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;

FlightPass pass({String? dep, DateTime? day, String from = 'CLJ', String to = 'LTN', String gate = ''}) => FlightPass(
    from: from, to: to, carrier: 'W6', flightNumber: '3141', date: ymd(day ?? DateTime(2026, 12, 22)),
    departure: dep, passenger: 'Ion Pop', gate: gate);

BoardFlight row(String sched, String? rev) => BoardFlight(
    number: 'W6 1', airline: '', otherIata: 'LTN', otherName: 'London', scheduled: sched, revised: rev);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await Airports.load();
  });

  test('importing the same pass again keeps id, note and live status', () {
    final s = Store();
    final a = pass(dep: '06:40')
      ..note = 'bagaj'
      ..status = FlightStatus.delayed
      ..archived = true;
    s.upsert(a);
    final r = s.upsert(pass(gate: 'A4'));
    expect(s.passes.length, 1);
    expect(r.id, a.id);
    expect(r.note, 'bagaj');
    expect(r.status, FlightStatus.delayed);
    expect(r.archived, isTrue);
    expect(r.departure, '06:40');
    expect(r.gate, 'A4');
  });

  test('a flight with unknown time stays upcoming the whole day', () {
    final end = Store.endOf(pass());
    expect(end.isAfter(Airports.toInstant('CLJ', DateTime(2026, 12, 22, 23, 59))), isTrue);
  });

  test('a long flight is not over while still in the air', () {
    final p = pass(dep: '10:00', from: 'OTP', to: 'JFK');
    expect(Store.endOf(p).difference(Store.departureOf(p)).inHours, greaterThanOrEqualTo(12));
  });

  test('board delay around midnight', () {
    expect(row('23:50', '00:20').delayed, isTrue);
    expect(row('00:10', '23:55').delayed, isFalse);
    expect(row('10:00', '10:05').delayed, isFalse);
  });

  test('a non-standard code is kept for manual entry', () {
    final r = Importer.fromCodes([ScannedCode('ABC-123', 'qr')]);
    expect(r.passes, isEmpty);
    expect(r.unknown?.text, 'ABC-123');
  });

  test('countdown uses calendar days', () {
    setLanguage('ro');
    final now = DateTime(2026, 12, 22, 11, 14);
    expect(countdown(DateTime(2026, 12, 25, 6, 40), now: now), 'în 3 zile');
    expect(countdown(DateTime(2026, 12, 24, 6, 40), now: now), 'în 2 zile');
    expect(countdown(DateTime(2026, 12, 23, 18), now: now), 'mâine');
    expect(countdown(DateTime(2027, 1, 11, 6), now: now), 'în 20 de zile');
    expect(countdown(DateTime(2026, 12, 22, 12), now: now, timed: false), 'azi');
  });
}
