import 'dart:math';
import '../core/i18n.dart';

enum FlightStatus { unknown, scheduled, delayed, boarding, departed, landed, cancelled, diverted }

String statusLabel(FlightStatus s) => switch (s) {
      FlightStatus.unknown => '',
      FlightStatus.scheduled => tr('La timp', 'On time'),
      FlightStatus.delayed => tr('Întârziat', 'Delayed'),
      FlightStatus.boarding => tr('Îmbarcare', 'Boarding'),
      FlightStatus.departed => tr('A decolat', 'Departed'),
      FlightStatus.landed => tr('A aterizat', 'Landed'),
      FlightStatus.cancelled => tr('Anulat', 'Cancelled'),
      FlightStatus.diverted => tr('Deviat', 'Diverted'),
    };

/// What a change notification compares: the state before and after a check.
class LiveSnapshot {
  const LiveSnapshot(this.status, this.delay, this.gate);
  LiveSnapshot.of(FlightPass p) : this(p.status, p.delayMinutes, p.gate);
  final FlightStatus status;
  final int delay;
  final String gate;
}

/// Notification (title, body) when something that matters to the traveller
/// changed: cancelled, delay (15 min or more, moved by at least 10) or gate.
(String, String)? liveChange(LiveSnapshot old, FlightPass p, {String departs = ''}) {
  if (p.status == FlightStatus.cancelled) {
    return old.status == FlightStatus.cancelled ? null : (tr('${p.flightCode} anulat', '${p.flightCode} cancelled'), '');
  }
  if (const [FlightStatus.departed, FlightStatus.landed, FlightStatus.diverted].contains(p.status)) return null;
  int shown(int d) => d >= 15 ? d : 0;
  final a = shown(old.delay), b = shown(p.delayMinutes);
  final delay = (a == 0) != (b == 0) || (a - b).abs() >= 10;
  final gate = p.gate.isNotEmpty && p.gate != old.gate;
  if (!delay && !gate) return null;
  final at = departs.isEmpty ? '' : ' · ${tr('pleacă la', 'departs')} $departs';
  final parts = [
    if (gate)
      old.gate.isEmpty
          ? tr('poarta ${p.gate}', 'gate ${p.gate}')
          : tr('poarta ${p.gate} (era ${old.gate})', 'gate ${p.gate} (was ${old.gate})'),
    if (delay) b > 0 ? tr('întârziere $b min$at', 'delayed $b min$at') : tr('din nou la timp$at', 'back on time$at'),
  ];
  return ('${p.flightCode}: ${parts.first}', parts.skip(1).map((s) => s[0].toUpperCase() + s.substring(1)).join());
}

/// One flight leg with its boarding pass. Times are local to the airport
/// (wall clock), kept as "yyyy-MM-ddTHH:mm" strings so they never shift
/// with the phone's time zone.
class FlightPass {
  FlightPass({
    String? id,
    required this.from,
    required this.to,
    required this.carrier,
    required this.flightNumber,
    required this.date,
    this.departure,
    this.arrival,
    this.passenger = '',
    this.pnr = '',
    this.seat = '',
    this.cabin = '',
    this.sequence = '',
    this.frequentFlyer = '',
    this.barcode = '',
    this.barcodeFormat = 'pdf417',
    this.gate = '',
    this.terminal = '',
    this.boarding,
    this.status = FlightStatus.unknown,
    this.delayMinutes = 0,
    this.arrivalDelayMinutes = 0,
    this.aircraft = '',
    this.callsign = '',
    this.icao24 = '',
    this.archived = false,
    this.note = '',
    DateTime? createdAt,
    this.statusCheckedAt,
  })  : id = id ?? _newId(),
        createdAt = createdAt ?? DateTime.now();

  final String id;
  String from;
  String to;
  String carrier;
  String flightNumber;

  /// Flight date, "yyyy-MM-dd" (local at departure airport).
  String date;

  /// "HH:mm" local at departure / arrival airport, when known.
  String? departure;
  String? arrival;
  String? boarding;

  String passenger;
  String pnr;
  String seat;
  String cabin;
  String sequence;
  String frequentFlyer;
  String barcode;
  String barcodeFormat;
  String gate;
  String terminal;
  FlightStatus status;
  int delayMinutes;

  /// Delay at arrival (what EU 261 compensation is based on).
  int arrivalDelayMinutes;
  String aircraft;

  /// From live status: radio callsign and transponder (Mode S) hex, to find the plane.
  String callsign;
  String icao24;
  bool archived;
  String note;
  final DateTime createdAt;
  DateTime? statusCheckedAt;

  String get flightCode => '$carrier $flightNumber';
  String get route => '$from → $to';

  DateTime get day {
    final p = date.split('-').map(int.parse).toList();
    return DateTime(p[0], p[1], p[2]);
  }

  /// Wall-clock departure at the origin airport (not converted).
  DateTime get departureWall {
    final d = day;
    final t = _hm(departure) ?? const (12, 0);
    return DateTime(d.year, d.month, d.day, t.$1, t.$2);
  }

  static (int, int)? _hm(String? s) {
    if (s == null) return null;
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(s);
    if (m == null) return null;
    return (int.parse(m.group(1)!), int.parse(m.group(2)!));
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'from': from,
        'to': to,
        'carrier': carrier,
        'flight': flightNumber,
        'date': date,
        'dep': departure,
        'arr': arrival,
        'boarding': boarding,
        'pax': passenger,
        'pnr': pnr,
        'seat': seat,
        'cabin': cabin,
        'seq': sequence,
        'ff': frequentFlyer,
        'code': barcode,
        'fmt': barcodeFormat,
        'gate': gate,
        'term': terminal,
        'status': status.name,
        'delay': delayMinutes,
        'arrDelay': arrivalDelayMinutes,
        'ac': aircraft,
        'cs': callsign,
        'icao24': icao24,
        'arch': archived,
        'note': note,
        'created': createdAt.toIso8601String(),
        'checked': statusCheckedAt?.toIso8601String(),
      };

  factory FlightPass.fromJson(Map<String, dynamic> j) => FlightPass(
        id: j['id'] as String?,
        from: j['from'] ?? '',
        to: j['to'] ?? '',
        carrier: j['carrier'] ?? '',
        flightNumber: j['flight'] ?? '',
        date: j['date'] ?? '2000-01-01',
        departure: j['dep'],
        arrival: j['arr'],
        boarding: j['boarding'],
        passenger: j['pax'] ?? '',
        pnr: j['pnr'] ?? '',
        seat: j['seat'] ?? '',
        cabin: j['cabin'] ?? '',
        sequence: j['seq'] ?? '',
        frequentFlyer: j['ff'] ?? '',
        barcode: j['code'] ?? '',
        barcodeFormat: j['fmt'] ?? 'pdf417',
        gate: j['gate'] ?? '',
        terminal: j['term'] ?? '',
        status: FlightStatus.values.firstWhere((s) => s.name == j['status'],
            orElse: () => FlightStatus.unknown),
        delayMinutes: (j['delay'] as num?)?.toInt() ?? 0,
        arrivalDelayMinutes: (j['arrDelay'] as num?)?.toInt() ?? 0,
        aircraft: j['ac'] ?? '',
        callsign: j['cs'] ?? '',
        icao24: j['icao24'] ?? '',
        archived: j['arch'] == true,
        note: j['note'] ?? '',
        createdAt: DateTime.tryParse(j['created'] ?? ''),
        statusCheckedAt: DateTime.tryParse(j['checked'] ?? ''),
      );

  /// Takes over what a newly imported copy of this pass has printed on it.
  void mergePrinted(FlightPass n) {
    String keep(String a, String b) => b.isEmpty ? a : b;
    to = keep(to, n.to);
    passenger = keep(passenger, n.passenger);
    pnr = keep(pnr, n.pnr);
    seat = keep(seat, n.seat);
    cabin = keep(cabin, n.cabin);
    sequence = keep(sequence, n.sequence);
    frequentFlyer = keep(frequentFlyer, n.frequentFlyer);
    gate = keep(gate, n.gate);
    terminal = keep(terminal, n.terminal);
    note = keep(note, n.note);
    if (n.barcode.isNotEmpty) {
      barcode = n.barcode;
      barcodeFormat = n.barcodeFormat;
    }
    departure = n.departure ?? departure;
    arrival = n.arrival ?? arrival;
    boarding = n.boarding ?? boarding;
  }

  /// Forgets live data, after the flight itself was changed by hand.
  void clearLive() {
    status = FlightStatus.unknown;
    delayMinutes = 0;
    arrivalDelayMinutes = 0;
    aircraft = '';
    callsign = '';
    icao24 = '';
    statusCheckedAt = null;
  }

  /// Live fields only, as found by the background check.
  Map<String, dynamic> liveJson() => {
        'key': liveKey,
        'dep': departure,
        'arr': arrival,
        'gate': gate,
        'term': terminal,
        'status': status.name,
        'delay': delayMinutes,
        'arrDelay': arrivalDelayMinutes,
        'ac': aircraft,
        'cs': callsign,
        'icao24': icao24,
        'checked': statusCheckedAt?.toIso8601String(),
      };

  /// The flight the live data belongs to (it can be edited meanwhile).
  String get liveKey => '$carrier$flightNumber|$date|$from';

  void applyLive(Map<String, dynamic> j) {
    if (j['key'] != liveKey) return;
    departure = j['dep'] ?? departure;
    arrival = j['arr'] ?? arrival;
    gate = j['gate'] ?? gate;
    terminal = j['term'] ?? terminal;
    status = FlightStatus.values.firstWhere((s) => s.name == j['status'], orElse: () => status);
    delayMinutes = (j['delay'] as num?)?.toInt() ?? delayMinutes;
    arrivalDelayMinutes = (j['arrDelay'] as num?)?.toInt() ?? arrivalDelayMinutes;
    aircraft = j['ac'] ?? aircraft;
    callsign = j['cs'] ?? callsign;
    icao24 = j['icao24'] ?? icao24;
    statusCheckedAt = DateTime.tryParse(j['checked'] ?? '') ?? statusCheckedAt;
  }

  /// Same physical flight for the same passenger (to avoid duplicates).
  bool sameAs(FlightPass o) =>
      o.carrier == carrier &&
      o.flightNumber == flightNumber &&
      o.date == date &&
      o.from == from &&
      o.passenger.toLowerCase() == passenger.toLowerCase();
}

final _rnd = Random();
String _newId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${_rnd.nextInt(1 << 20).toRadixString(36)}';

String two(int n) => n.toString().padLeft(2, '0');
String ymd(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';
String hm(DateTime d) => '${two(d.hour)}:${two(d.minute)}';
