import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../core/airports.dart';
import '../core/i18n.dart';
import '../models/pass.dart';
import 'quota.dart';

/// All app data: passes + settings, kept in one JSON file on the phone.
class Store extends ChangeNotifier {
  final List<FlightPass> passes = [];

  ThemeMode themeMode = ThemeMode.system;

  /// 'system' | 'ro' | 'en'
  String language = 'system';

  /// Airport tab: saved airports (chips) and the one shown.
  List<String> boardAirports = ['CLJ'];

  /// Free-allowance status per data source (see quota.dart).
  final Map<String, QuotaInfo> quotas = {};
  String boardAirport = 'CLJ';
  String apiKey = '';
  bool remind24h = true;
  bool remind3h = true;
  bool remindBoarding = true;
  bool autoArchive = true;

  /// Tell about gate changes and delays, also with the app closed.
  bool notifyChanges = true;

  File? _file;

  /// The background check never writes the main file (the open app owns it);
  /// what it finds goes to a side file that the app takes over.
  bool _background = false;
  DateTime? _liveMergedAt;
  String _savedLang = '';
  File get _liveFile => File('${_file!.path}.live');

  Future<void> load({bool background = false}) async {
    _background = background;
    final dir = await getApplicationDocumentsDirectory();
    _file = File('${dir.path}/nflight.json');
    final good = File('${_file!.path}.good');
    if (!await _file!.exists() && !await good.exists()) {
      setLanguage(language);
      return;
    }
    try {
      _read(await _file!.readAsString());
      if (!background) await _file!.copy(good.path); // last file known to be readable
    } catch (_) {
      // Damaged file: set it aside and go back to the last good one.
      try {
        if (!background && await _file!.exists()) await _file!.copy('${_file!.path}.bak');
        _read(await good.readAsString());
      } catch (_) {}
    }
    await _applyLive();
    // The system language is not reliable in the background: use the app's last one.
    setLanguage(background && language == 'system' && _savedLang.isNotEmpty ? _savedLang : language);
  }

  /// Takes over what the background check found since last time.
  Future<void> mergeLive() async {
    if (_file != null && await _applyLive()) await save();
  }

  Future<bool> _applyLive() async {
    try {
      if (!await _liveFile.exists()) return false;
      final j = jsonDecode(await _liveFile.readAsString()) as Map<String, dynamic>;
      final since = _liveMergedAt;
      var newest = since;
      for (final e in (j['passes'] as Map).entries) {
        final m = Map<String, dynamic>.from(e.value as Map);
        final at = DateTime.parse(m['at']);
        if (since != null && !at.isAfter(since)) continue;
        if (newest == null || at.isAfter(newest)) newest = at;
        final p = byId(e.key.toString());
        final checked = p?.statusCheckedAt;
        if (p != null && (checked == null || !checked.isAfter(at.add(const Duration(minutes: 1))))) p.applyLive(m);
      }
      for (final e in (j['quotas'] as Map).entries) {
        final q = QuotaInfo.fromJson(Map<String, dynamic>.from(e.value as Map));
        final mine = quotas[e.key];
        if (mine == null || q.updated.isAfter(mine.updated)) quotas[e.key.toString()] = q;
      }
      if (newest == since) return false;
      _liveMergedAt = newest;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Background check: stores the live data of [flights] and their companions.
  Future<void> writeLive(List<FlightPass> flights, DateTime at) async {
    var old = <String, dynamic>{};
    try {
      old = Map<String, dynamic>.from(jsonDecode(await _liveFile.readAsString())['passes'] as Map);
    } catch (_) {}
    old.removeWhere((id, v) => byId(id) == null || at.difference(DateTime.parse(v['at'])).inDays > 7);
    for (final f in flights) {
      for (final p in [f, ...companions(f)]) {
        old[p.id] = {...p.liveJson(), 'at': at.toIso8601String()};
      }
    }
    final tmp = File('${_liveFile.path}.tmp');
    await tmp.writeAsString(
        jsonEncode({'passes': old, 'quotas': {for (final e in quotas.entries) e.key: e.value.toJson()}}),
        flush: true);
    await tmp.rename(_liveFile.path);
  }

  void _read(String text) {
      final j = jsonDecode(text) as Map<String, dynamic>;
      passes
        ..clear()
        ..addAll(((j['passes'] as List?) ?? [])
            .map((e) => FlightPass.fromJson(Map<String, dynamic>.from(e as Map))));
      final s = Map<String, dynamic>.from((j['settings'] as Map?) ?? {});
      themeMode = ThemeMode.values.firstWhere((m) => m.name == s['theme'],
          orElse: () => ThemeMode.system);
      apiKey = s['apiKey'] ?? '';
      language = s['lang'] ?? 'system';
      quotas
        ..clear()
        ..addAll({
          for (final e in Map<String, dynamic>.from((s['quotas'] as Map?) ?? {}).entries)
            e.key: QuotaInfo.fromJson(Map<String, dynamic>.from(e.value as Map)),
        });
      boardAirports = ((s['boardAirports'] as List?) ?? ['CLJ']).map((e) => e.toString()).toList();
      boardAirport = s['boardAirport'] ?? (boardAirports.isEmpty ? 'CLJ' : boardAirports.first);
      remind24h = s['r24'] ?? true;
      remind3h = s['r3'] ?? true;
      remindBoarding = s['rb'] ?? true;
      autoArchive = s['autoArchive'] ?? true;
      notifyChanges = s['changes'] ?? true;
      _savedLang = s['langNow'] ?? '';
      _liveMergedAt = DateTime.tryParse(s['liveAt'] ?? '');
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'passes': passes.map((p) => p.toJson()).toList(),
        'settings': {
          'theme': themeMode.name,
          'apiKey': apiKey,
          'lang': language,
          'boardAirports': boardAirports,
          'quotas': {for (final e in quotas.entries) e.key: e.value.toJson()},
          'boardAirport': boardAirport,
          'r24': remind24h,
          'r3': remind3h,
          'rb': remindBoarding,
          'autoArchive': autoArchive,
          'changes': notifyChanges,
          'langNow': currentLang,
          'liveAt': _liveMergedAt?.toIso8601String(),
        },
      };

  Future<void> _writes = Future.value();

  Future<void> save() {
    if (_background) return Future.value();
    setLanguage(language);
    notifyListeners();
    // One write at a time: two at once would share the .tmp file and could damage it.
    return _writes = _writes.then((_) => _write());
  }

  Future<void> _write() async {
    final f = _file;
    if (f == null) return;
    try {
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(toJson()), flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }

  /// Adds or replaces (same flight + passenger). Returns the stored pass.
  FlightPass upsert(FlightPass p) {
    final i = passes.indexWhere((x) => x.id == p.id || x.sameAs(p));
    if (i >= 0) {
      final old = passes[i];
      if (!identical(old, p)) {
        // Same pass imported again: refresh what is printed on it, keep the rest
        // (id, note, archive, live status), so reminders and open pages stay valid.
        old.mergePrinted(p);
        p = old;
      }
    } else {
      passes.add(p);
    }
    save();
    return p;
  }

  void remove(FlightPass p) {
    passes.removeWhere((x) => x.id == p.id);
    save();
  }

  FlightPass? byId(String id) {
    for (final p in passes) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Absolute departure instant (airport time zone applied).
  static DateTime departureOf(FlightPass p) => Airports.toInstant(p.from, p.departureWall);

  /// Done about three hours after landing. With no departure time known the
  /// flight could leave any time that day, so the whole day counts as upcoming.
  static bool isPast(FlightPass p) => endOf(p).isBefore(DateTime.now());

  static DateTime endOf(FlightPass p) {
    final flying = Duration(minutes: (Airports.distanceKm(p.from, p.to) / 800 * 60).round() + 30);
    final start = p.departure == null
        ? Airports.toInstant(p.from, DateTime(p.day.year, p.day.month, p.day.day, 23, 59))
        : departureOf(p).add(Duration(minutes: p.delayMinutes));
    return start.add(flying).add(const Duration(hours: 3));
  }

  List<FlightPass> get upcoming {
    final l = passes.where((p) => !p.archived && !(autoArchive && isPast(p))).toList()
      ..sort((a, b) => departureOf(a).compareTo(departureOf(b)));
    return _onePerFlight(l);
  }

  List<FlightPass> get history {
    final l = passes.where((p) => p.archived || (autoArchive && isPast(p))).toList()
      ..sort((a, b) => departureOf(b).compareTo(departureOf(a)));
    return _onePerFlight(l);
  }

  /// Family on one booking shows as one flight (first pass added leads).
  static List<FlightPass> _onePerFlight(List<FlightPass> l) {
    final seen = <String>{};
    final byAge = [...l]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final keep = <String>{};
    for (final p in byAge) {
      final k = '${p.carrier}${p.flightNumber}${p.date}${p.from}${p.pnr}';
      if (p.pnr.isEmpty || seen.add(k)) keep.add(p.id);
    }
    return l.where((p) => keep.contains(p.id)).toList();
  }

  FlightPass? get next {
    final u = upcoming;
    return u.isEmpty ? null : u.first;
  }

  /// Passes on the same booking reference and day (family / group).
  List<FlightPass> companions(FlightPass p) => passes
      .where((x) => x.id != p.id && x.pnr.isNotEmpty && x.pnr == p.pnr && x.date == p.date &&
          x.flightNumber == p.flightNumber)
      .toList();

  String exportJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  int importJson(String text) {
    final j = jsonDecode(text) as Map<String, dynamic>;
    var n = 0;
    for (final e in (j['passes'] as List? ?? [])) {
      final p = FlightPass.fromJson(Map<String, dynamic>.from(e as Map));
      if (!passes.any((x) => x.id == p.id || x.sameAs(p))) {
        passes.add(p);
        n++;
      }
    }
    save();
    return n;
  }
}

final store = Store();
