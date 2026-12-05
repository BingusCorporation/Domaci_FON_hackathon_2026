import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path/path.dart' as p;
import 'package:pedometer/pedometer.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sqflite/sqflite.dart';

/// Must match the email in firestore.rules. Only this account sees the Seed button.
const kAdminEmail = 'ikazmaj08@gmail.com';
const kMarathonM = 42195.0;

String fmtTime(int s) {
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  String t(int v) => v.toString().padLeft(2, '0');
  return '${t(h)}:${t(m)}:${t(sec)}';
}

// ───────────── Name matching (diacritics + Cyrillic tolerant) ─────────────
const _map = {
  'đ': 'dj', 'č': 'c', 'ć': 'c', 'š': 's', 'ž': 'z', 'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a',
  'ã': 'a', 'å': 'a', 'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e', 'ě': 'e', 'í': 'i', 'ì': 'i',
  'ï': 'i', 'î': 'i', 'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o', 'ø': 'o', 'ő': 'o',
  'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u', 'ű': 'u', 'ñ': 'n', 'ç': 'c', 'ß': 'ss', 'ł': 'l',
  'ř': 'r', 'ý': 'y', 'ğ': 'g', 'ş': 's', 'ı': 'i',
  'а': 'a', 'б': 'b', 'в': 'v', 'г': 'g', 'д': 'd', 'ђ': 'dj', 'е': 'e', 'ж': 'z', 'з': 'z',
  'и': 'i', 'ј': 'j', 'к': 'k', 'л': 'l', 'љ': 'lj', 'м': 'm', 'н': 'n', 'њ': 'nj', 'о': 'o',
  'п': 'p', 'р': 'r', 'с': 's', 'т': 't', 'ћ': 'c', 'у': 'u', 'ф': 'f', 'х': 'h', 'ц': 'c',
  'ч': 'c', 'џ': 'dz', 'ш': 's', 'щ': 's', 'ы': 'y', 'э': 'e', 'ю': 'yu', 'я': 'ya', 'ё': 'e',
  'й': 'j', 'ь': '', 'ъ': '',
};

List<String> nameTokens(String s) {
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    b.write(_map[ch] ?? ch);
  }
  return b.toString().split(RegExp(r'[^a-z0-9]+')).where((t) => t.isNotEmpty).toList();
}

/// True when every word of the shorter name appears in the longer one
/// (handles word order, missing diacritics, Cyrillic). One-word names must match exactly.
bool namesMatch(String typed, String official) {
  final a = nameTokens(typed), b = nameTokens(official);
  if (b.isEmpty) return true; // official list has no name for this bib
  final small = a.length <= b.length ? a : b;
  final big = a.length <= b.length ? b : a;
  if (small.isEmpty) return false;
  if (small.length < 2 && big.length > 1) return false;
  return small.every(big.contains);
}

// ───────────── Models ─────────────
class RaceResult {
  final int bib;
  final String name, nat, gender, status;
  final int? yob, place, overallPlace, chipSeconds;
  final String? gunTime, chipTime;
  RaceResult.fromMap(Map<String, dynamic> m)
      : bib = m['bib'],
        name = m['name'] ?? '',
        nat = m['nat'] ?? '',
        gender = m['gender'] ?? '',
        status = m['status'] ?? '',
        yob = m['yob'],
        place = m['place'],
        overallPlace = m['overallPlace'],
        chipSeconds = m['chipSeconds'],
        gunTime = m['gunTime'],
        chipTime = m['chipTime'];
  bool get finished => status == 'FIN';
}

class RaceInfo {
  final String state; // idle | running | finished
  final DateTime? startedAt; // server time of the start
  const RaceInfo(this.state, this.startedAt);
}

class PacerEntry {
  final int bib, secs;
  final String name, gender;
  PacerEntry(this.bib, this.name, this.secs, this.gender);
}

class Pacer {
  final List<PacerEntry> finishers; // sorted fastest → slowest
  Pacer(this.finishers);
  factory Pacer.fromDoc(Map<String, dynamic> d, {int? excludeBib}) {
    final b = d['b'] as List, n = d['n'] as List, s = d['s'] as List, g = d['g'] as List;
    final l = <PacerEntry>[];
    for (var i = 0; i < b.length; i++) {
      if (b[i] == excludeBib) continue;
      l.add(PacerEntry(b[i], n[i], s[i], g[i]));
    }
    return Pacer(l);
  }
  /// number of finishers whose (constant-pace) position is ahead of [distM] after [t] seconds
  int aheadOf(double distM, int t) {
    final thr = kMarathonM * t / distM; // rival ahead  <=>  rivalSecs < thr
    var lo = 0, hi = finishers.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (finishers[mid].secs < thr) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }
}

// ───────────── Permissions ─────────────
class Perms {
  /// Asks one by one so Android shows each system dialog.
  static Future<bool> requestAll() async {
    final loc = await Permission.location.request();
    await Permission.activityRecognition.request();
    await Permission.notification.request();
    await Permission.camera.request();
    return loc.isGranted;
  }
}

// ───────────── Secure storage (Android Keystore) ─────────────
class Secure {
  static const _s = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
  static Future<void> saveBib(String bib) => _s.write(key: 'bib', value: bib);
  static Future<String?> bib() => _s.read(key: 'bib');
  static Future<void> clear() => _s.deleteAll();
}

// ───────────── Local DB (SQLite) ─────────────
class LocalDb {
  static Database? _db;
  static Future<Database> get db async => _db ??= await openDatabase(
        p.join(await getDatabasesPath(), 'marathon.db'),
        version: 1,
        onCreate: (d, _) async {
          await d.execute('CREATE TABLE participants(uid TEXT PRIMARY KEY, name TEXT, bib TEXT, phase TEXT)');
          await d.execute('CREATE TABLE scans(id INTEGER PRIMARY KEY AUTOINCREMENT, bib TEXT, raw TEXT, ts INTEGER)');
        },
      );
  static Future<void> saveParticipant(Map<String, Object?> m) async =>
      (await db).insert('participants', m, conflictAlgorithm: ConflictAlgorithm.replace);
  static Future<void> saveScan(String bib, String raw) async => (await db)
      .insert('scans', {'bib': bib, 'raw': raw, 'ts': DateTime.now().millisecondsSinceEpoch});
}

// ───────────── Firestore / Auth ─────────────
class RegisterException implements Exception {
  final String message;
  RegisterException(this.message);
  @override
  String toString() => message;
}

class Backend {
  static final _auth = FirebaseAuth.instance;
  static final _fs = FirebaseFirestore.instance;

  static bool get isAdmin => _auth.currentUser?.email == kAdminEmail;

  static Future<void> signIn(String e, String pw) => _auth.signInWithEmailAndPassword(email: e, password: pw);
  static Future<void> signUp(String e, String pw) => _auth.createUserWithEmailAndPassword(email: e, password: pw);
  static Future<void> signOut() async {
    await _auth.signOut();
    await Secure.clear();
  }

  /// Phase 'before': name + surname is enough (status PENDING). Later the runner enters the bib
  /// and it is verified against the official results. With a bib (any phase) → verified at once.
  static Future<RaceResult?> register(String name, String bibText, String phase) async {
    final u = _auth.currentUser!;
    name = name.trim();
    if (nameTokens(name).length < 2) throw RegisterException('Enter your first name and surname.');
    final existing = await myProfile();

    if (bibText.trim().isEmpty) {
      if (phase != 'before') throw RegisterException('After the race the race number is required.');
      if (existing?['verified'] == true) {
        throw RegisterException('You are already verified as #${existing!['bib']}.');
      }
      await _fs.collection('users').doc(u.uid).set({
        'name': name,
        'email': u.email,
        'phase': 'before',
        'verified': false,
        'status': 'PENDING',
        'registeredAt': FieldValue.serverTimestamp(),
        'bib': FieldValue.delete(),
        'gender': FieldValue.delete(),
        'place': FieldValue.delete(),
        'overallPlace': FieldValue.delete(),
        'chipTime': FieldValue.delete(),
        'gunTime': FieldValue.delete(),
        'chipSeconds': FieldValue.delete(),
      }, SetOptions(merge: true));
      return null;
    }

    final bib = int.tryParse(bibText.trim());
    if (bib == null) throw RegisterException('Enter a valid race number.');
    final snap = await _fs.collection('results').doc('$bib').get();
    if (!snap.exists) {
      throw RegisterException('Race number $bib is not in the official results (yet).');
    }
    final r = RaceResult.fromMap(snap.data()!);
    if (!namesMatch(name, r.name)) {
      throw RegisterException('That name does not match race number $bib. Use the name you registered with.');
    }
    final taken = await _fs.collection('users').where('bib', isEqualTo: bib).limit(1).get();
    if (taken.docs.isNotEmpty && taken.docs.first.id != u.uid) {
      throw RegisterException('Race number $bib is already claimed by another user.');
    }
    await _fs.collection('users').doc(u.uid).set({
      'name': r.name.isEmpty ? name : r.name,
      'bib': bib,
      'email': u.email,
      'phase': phase,
      'verified': true,
      'gender': r.gender,
      'nat': r.nat,
      'status': r.status,
      'place': r.place ?? FieldValue.delete(),
      'overallPlace': r.overallPlace ?? FieldValue.delete(),
      'chipTime': r.chipTime ?? FieldValue.delete(),
      'gunTime': r.gunTime ?? FieldValue.delete(),
      'chipSeconds': r.chipSeconds ?? FieldValue.delete(),
      'registeredAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    await Secure.saveBib('$bib');
    await LocalDb.saveParticipant({'uid': u.uid, 'name': r.name, 'bib': '$bib', 'phase': phase});
    return r;
  }

  static Future<Map<String, dynamic>?> myProfile() async {
    final u = _auth.currentUser;
    if (u == null) return null;
    return (await _fs.collection('users').doc(u.uid).get()).data();
  }

  // ── Race control (admin starts the race for everyone) ──
  static Stream<RaceInfo> raceStream() => _fs.collection('meta').doc('race').snapshots().map((d) {
        final m = d.data();
        if (m == null) return const RaceInfo('idle', null);
        return RaceInfo('${m['state'] ?? 'idle'}', (m['startedAt'] as Timestamp?)?.toDate());
      });

  static Future<void> startRace() => _fs.collection('meta').doc('race').set({
        'state': 'running',
        'startedAt': FieldValue.serverTimestamp(),
        'startedBy': _auth.currentUser?.email,
      });

  static Future<void> endRace() => _fs
      .collection('meta')
      .doc('race')
      .set({'state': 'finished', 'endedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));

  /// serverTime - deviceTime in ms, so every phone counts from the same moment even with a wrong clock.
  static Future<int> clockOffsetMs() async {
    final u = _auth.currentUser;
    if (u == null) return 0;
    final ref = _fs.collection('clocks').doc(u.uid);
    final t0 = DateTime.now().millisecondsSinceEpoch;
    await ref.set({'t': FieldValue.serverTimestamp()});
    final t1 = DateTime.now().millisecondsSinceEpoch;
    final snap = await ref.get(const GetOptions(source: Source.server));
    final server = (snap.data()!['t'] as Timestamp).millisecondsSinceEpoch;
    return server - ((t0 + t1) ~/ 2);
  }

  /// Live view of the signed-in user's document (null = not registered yet)
  static Stream<Map<String, dynamic>?> profileStream() {
    final u = _auth.currentUser;
    if (u == null) return Stream.value(null);
    return _fs.collection('users').doc(u.uid).snapshots().map((d) => d.data());
  }

  static Future<Pacer?> loadPacer({int? excludeBib}) async {
    final d = await _fs.collection('meta').doc('pacer').get();
    return d.exists ? Pacer.fromDoc(d.data()!, excludeBib: excludeBib) : null;
  }

  /// App-measured stats (pacer only — never used for ranking)
  static Future<void> updateProgress(int steps, double distM, int seconds) async {
    final u = _auth.currentUser;
    if (u == null) return;
    await _fs.collection('users').doc(u.uid).set(
        {'steps': steps, 'distanceM': distM, 'appSeconds': seconds}, SetOptions(merge: true));
  }

  /// Only users with an official chipSeconds appear, sorted by OFFICIAL time.
  static Stream<QuerySnapshot<Map<String, dynamic>>> leaderboard() =>
      _fs.collection('users').orderBy('chipSeconds').limit(200).snapshots();

  /// Admin only: uploads assets/results.json to Firestore + the compact pacer document.
  static Future<void> seed(void Function(String) log) async {
    final raw = (jsonDecode(await rootBundle.loadString('assets/results.json')) as List).cast<Map<String, dynamic>>();
    for (var i = 0; i < raw.length; i += 400) {
      final batch = _fs.batch();
      for (final r in raw.skip(i).take(400)) {
        batch.set(_fs.collection('results').doc('${r['bib']}'), r);
      }
      await batch.commit();
      log('Uploaded ${min(i + 400, raw.length)} / ${raw.length}');
    }
    final fin = raw.where((r) => r['status'] == 'FIN').toList()
      ..sort((a, b) => (a['chipSeconds'] as int).compareTo(b['chipSeconds'] as int));
    await _fs.collection('meta').doc('pacer').set({
      'b': fin.map((r) => r['bib']).toList(),
      'n': fin.map((r) => r['name']).toList(),
      's': fin.map((r) => r['chipSeconds']).toList(),
      'g': fin.map((r) => r['gender']).toList(),
      'count': fin.length,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    log('Done ✅ ${raw.length} results + pacer (${fin.length} finishers)');
  }
}

// ───────────── OCR ─────────────
class Ocr {
  static Future<(String?, String)> readBib(String path) async {
    final rec = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final res = await rec.processImage(InputImage.fromFilePath(path));
      final m = RegExp(r'\b\d{1,4}\b').allMatches(res.text).map((m) => m.group(0)!).toList();
      if (m.isEmpty) return (null, res.text);
      m.sort((a, b) => b.length.compareTo(a.length));
      return (m.first, res.text);
    } finally {
      rec.close();
    }
  }
}

// ───────────── Tracking (GPS + steps + foreground service + rivals) ─────────────
@pragma('vm:entry-point')
void startCallback() => FlutterForegroundTask.setTaskHandler(_Handler());

class _Handler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}
  @override
  void onRepeatEvent(DateTime timestamp) {}
  @override
  Future<void> onDestroy(DateTime timestamp) async {}
}

enum RunState { idle, starting, running }

class TrackingService extends ChangeNotifier {
  RunState state = RunState.idle;
  String? error;
  int elapsed = 0, steps = 0;
  double distanceM = 0;
  Map<String, dynamic>? profile;
  Pacer? pacer;

  // rivals (official-time runners, assumed constant pace)
  int aheadCount = 0;
  PacerEntry? nextAhead, nextBehind;
  double gapAhead = 0, gapBehind = 0;
  final List<String> feed = [];
  final List<LatLng> route = [];
  int? _prevAhead;

  Position? _last;
  int? _baseline;
  RaceInfo race = const RaceInfo('idle', null);
  int _offsetMs = 0;
  int? _handledRace; // startedAt (ms) of the race this device already joined or left
  StreamSubscription<RaceInfo>? _raceSub;
  Timer? _timer;
  StreamSubscription<Position>? _gps;
  StreamSubscription<StepCount>? _stepSub;

  bool get running => state == RunState.running;
  bool get rivalsOn => profile?['phase'] == 'before' && pacer != null;

  // ── Race sync: the admin's start button starts everyone ──
  Future<void> attachRace() async {
    await _raceSub?.cancel();
    try {
      _offsetMs = await Backend.clockOffsetMs();
    } catch (e) {
      debugPrint('Clock sync failed: $e'); // falls back to the phone clock
    }
    _raceSub = Backend.raceStream().listen(_onRace, onError: (e) => debugPrint('Race stream: $e'));
  }

  Future<void> detachRace() async {
    await _raceSub?.cancel();
    _raceSub = null;
    if (running) await stop();
  }

  int _raceElapsed() {
    final s = race.startedAt;
    if (s == null) return 0;
    return max(0, ((DateTime.now().millisecondsSinceEpoch + _offsetMs - s.millisecondsSinceEpoch) / 1000).floor());
  }

  void _onRace(RaceInfo r) {
    if (r.state == 'running' && r.startedAt == null) return; // server time not confirmed yet
    race = r;
    final id = r.startedAt?.millisecondsSinceEpoch;
    if (r.state == 'running' && state == RunState.idle && id != null && _handledRace != id) {
      _handledRace = id;
      start(); // auto-join (also for people who open the app late)
    } else if (r.state != 'running' && running) {
      stop();
    }
    notifyListeners();
  }

  static void initForegroundTask() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'race_tracking',
        channelName: 'Race tracking',
        channelImportance: NotificationChannelImportance.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(eventAction: ForegroundTaskEventAction.nothing()),
    );
  }

  Future<void> start() async {
    if (state != RunState.idle) return; // prevents double taps
    state = RunState.starting;
    error = null;
    notifyListeners();
    try {
      if (race.state != 'running') throw 'The race has not started yet.';
      _handledRace = race.startedAt?.millisecondsSinceEpoch;
      profile = await Backend.myProfile();
      if (profile == null) throw 'Register first (Register tab) to take part in the race.';
      pacer = null;
      final loc = await Permission.location.request(); // ask FIRST, before any GPS check
      if (!loc.isGranted) {
        if (loc.isPermanentlyDenied) await openAppSettings();
        throw 'Location permission is required to track your run.';
      }
      await Permission.activityRecognition.request(); // optional: steps only
      await Permission.notification.request(); // optional: service notification
      if (!await Geolocator.isLocationServiceEnabled()) {
        await Geolocator.openLocationSettings();
        throw 'GPS is off. Turn on Location, then press Start again.';
      }

      steps = 0;
      distanceM = 0;
      elapsed = _raceElapsed();
      _last = null;
      _baseline = null;
      _prevAhead = null;
      feed.clear();
      route.clear();
      aheadCount = 0;
      nextAhead = nextBehind = null;

      try {
        if (profile?['phase'] == 'before') {
          pacer = await Backend.loadPacer(excludeBib: profile?['bib']);
        }
      } catch (e) {
        debugPrint('Profile/pacer load failed: $e'); // not fatal
      }

      try {
        final alreadyRunning = await FlutterForegroundTask.isRunningService;
        final res = alreadyRunning
            ? await FlutterForegroundTask.restartService()
            : await FlutterForegroundTask.startService(
                serviceId: 256,
                notificationTitle: 'Race in progress 🏃',
                notificationText: 'Tracking your distance and steps',
                callback: startCallback,
              );
        if (res is ServiceRequestFailure) debugPrint('Foreground service failed: ${res.error}');
      } catch (e) {
        debugPrint('Foreground service error: $e'); // tracking still works while app is open
      }

      _gps = Geolocator.getPositionStream(
        locationSettings: AndroidSettings(
          accuracy: LocationAccuracy.best,
          distanceFilter: 3,
          intervalDuration: const Duration(seconds: 2),
        ),
      ).listen(_onPosition, onError: (e) {
        error = 'GPS error: $e';
        notifyListeners();
      });

      _stepSub = Pedometer.stepCountStream.listen((e) {
        _baseline ??= e.steps; // sensor reports steps since boot
        steps = e.steps - _baseline!;
      }, onError: (e) => debugPrint('Pedometer: $e'));

      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
      state = RunState.running;
    } catch (e) {
      error = e.toString();
      await _cleanup();
      state = RunState.idle;
    }
    notifyListeners();
  }

  void _onPosition(Position p) {
    if (p.accuracy > 30) return; // ignore poor fixes
    final l = _last;
    if (l != null) {
      final d = Geolocator.distanceBetween(l.latitude, l.longitude, p.latitude, p.longitude);
      final dt = p.timestamp.difference(l.timestamp).inMilliseconds / 1000.0;
      if (dt > 0 && d / dt > 12) return; // >43 km/h = GPS jump
      distanceM += d;
    }
    _last = p;
    route.add(LatLng(p.latitude, p.longitude));
  }

  void _tick() {
    elapsed = _raceElapsed();
    if (elapsed % 5 == 0) _updateRivals();
    if (elapsed > 0 && elapsed % 15 == 0 && profile != null) {
      Backend.updateProgress(steps, distanceM, elapsed).catchError((_) {});
    }
    notifyListeners();
  }

  void _updateRivals() {
    final pc = pacer;
    if (!rivalsOn || pc == null || distanceM < 100) return;
    final list = pc.finishers;
    final n = pc.aheadOf(distanceM, elapsed);
    final prev = _prevAhead;
    if (prev != null && n != prev) {
      if (n > prev) {
        for (final e in list.sublist(prev, min(n, prev + 3))) {
          feed.insert(0, '🏃 ${e.name} (#${e.bib}) passed you');
        }
      } else {
        for (final e in list.sublist(max(n, prev - 3), prev)) {
          feed.insert(0, '💪 You overtook ${e.name} (#${e.bib})');
        }
      }
      if (feed.length > 6) feed.removeRange(6, feed.length);
    }
    _prevAhead = n;
    aheadCount = n;
    nextAhead = n > 0 ? list[n - 1] : null;
    nextBehind = n < list.length ? list[n] : null;
    gapAhead = nextAhead == null ? 0 : kMarathonM * elapsed / nextAhead!.secs - distanceM;
    gapBehind = nextBehind == null ? 0 : distanceM - kMarathonM * elapsed / nextBehind!.secs;
  }

  Future<void> _cleanup() async {
    _timer?.cancel();
    await _gps?.cancel();
    await _stepSub?.cancel();
    _gps = _stepSub = null;
    try {
      await FlutterForegroundTask.stopService();
    } catch (_) {}
  }

  Future<void> stop() async {
    if (state != RunState.running) return;
    elapsed = _raceElapsed();
    await _cleanup();
    if (profile != null) {
      try {
        await Backend.updateProgress(steps, distanceM, elapsed);
      } catch (_) {}
    }
    state = RunState.idle;
    notifyListeners();
  }

  @override
  void dispose() {
    _cleanup();
    super.dispose();
  }
}