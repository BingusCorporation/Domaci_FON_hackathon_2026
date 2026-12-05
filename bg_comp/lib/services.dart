import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path/path.dart' as p;
import 'package:pedometer/pedometer.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sqflite/sqflite.dart';

// ───────────── Permissions ─────────────
class Perms {
  static Future<bool> requestAll() async {
    final r = await [
      Permission.location,
      Permission.activityRecognition,
      Permission.camera,
      Permission.notification,
    ].request();
    return r[Permission.location]!.isGranted;
  }
}

// ───────────── Secure storage (Android Keystore) ─────────────
class Secure {
  static final _s = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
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
          await d.execute(
              'CREATE TABLE participants(uid TEXT PRIMARY KEY, name TEXT, bib TEXT, phase TEXT)');
          await d.execute(
              'CREATE TABLE scans(id INTEGER PRIMARY KEY AUTOINCREMENT, bib TEXT, raw TEXT, ts INTEGER)');
        },
      );

  static Future<void> saveParticipant(Map<String, Object?> m) async =>
      (await db).insert('participants', m, conflictAlgorithm: ConflictAlgorithm.replace);

  static Future<void> saveScan(String bib, String raw) async => (await db).insert(
      'scans', {'bib': bib, 'raw': raw, 'ts': DateTime.now().millisecondsSinceEpoch});

  static Future<List<Map<String, Object?>>> scans() async =>
      (await db).query('scans', orderBy: 'ts DESC');
}

// ───────────── Firestore / Auth ─────────────
class Backend {
  static final _auth = FirebaseAuth.instance;
  static final _fs = FirebaseFirestore.instance;

  static Future<void> signIn(String e, String pw) =>
      _auth.signInWithEmailAndPassword(email: e, password: pw);
  static Future<void> signUp(String e, String pw) =>
      _auth.createUserWithEmailAndPassword(email: e, password: pw);
  static Future<void> signOut() async {
    await _auth.signOut();
    await Secure.clear();
  }

  /// phase = 'before' or 'after' the race
  static Future<void> register(String name, String bib, String phase) async {
    final u = _auth.currentUser!;
    await _fs.collection('users').doc(u.uid).set({
      'name': name,
      'bib': bib,
      'email': u.email,
      'phase': phase,
      'registeredAt': FieldValue.serverTimestamp(),
      'steps': 0,
      'distanceM': 0.0,
    }, SetOptions(merge: true));
    await Secure.saveBib(bib);
    await LocalDb.saveParticipant({'uid': u.uid, 'name': name, 'bib': bib, 'phase': phase});
  }

  static Future<void> updateProgress(int steps, double distM) async {
    final u = _auth.currentUser;
    if (u == null) return;
    await _fs.collection('users').doc(u.uid).set(
        {'steps': steps, 'distanceM': distM}, SetOptions(merge: true));
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> leaderboard() =>
      _fs.collection('users').orderBy('distanceM', descending: true).limit(20).snapshots();
}

// ───────────── OCR ─────────────
class Ocr {
  /// Returns the most likely bib number found in the image, or null.
  static Future<(String?, String)> readBib(String path) async {
    final rec = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final res = await rec.processImage(InputImage.fromFilePath(path));
      final matches = RegExp(r'\b\d{1,6}\b').allMatches(res.text).map((m) => m.group(0)!).toList();
      if (matches.isEmpty) return (null, res.text);
      matches.sort((a, b) => b.length.compareTo(a.length)); // longest number wins
      return (matches.first, res.text);
    } finally {
      rec.close();
    }
  }
}

// ───────────── Tracking (GPS + steps + foreground service) ─────────────
@pragma('vm:entry-point')
void startCallback() => FlutterForegroundTask.setTaskHandler(_Handler());

// Minimal handler: its job is to keep the process alive via the notification.
class _Handler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}
  @override
  void onRepeatEvent(DateTime timestamp) {}
  @override
  Future<void> onDestroy(DateTime timestamp) async {}
}

class TrackingService extends ChangeNotifier {
  bool running = false;
  int steps = 0;
  double distanceM = 0;
  Position? last;
  int? _baseline;
  DateTime _lastSync = DateTime.fromMillisecondsSinceEpoch(0);
  StreamSubscription<Position>? _gps;
  StreamSubscription<StepCount>? _stepSub;

  static void initForegroundTask() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'race_tracking',
        channelName: 'Race tracking',
        channelImportance: NotificationChannelImportance.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
      ),
    );
  }

  Future<void> start() async {
    if (running) return;
    if (!await Perms.requestAll()) return;
    steps = 0;
    distanceM = 0;
    _baseline = null;

    await FlutterForegroundTask.startService(
      serviceId: 256,
      notificationTitle: 'Race in progress 🏃',
      notificationText: 'Tracking your distance and steps',
      callback: startCallback,
    );

    _gps = Geolocator.getPositionStream(
      locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 5,
      ),
    ).listen((pos) {
      if (last != null) {
        distanceM += Geolocator.distanceBetween(
            last!.latitude, last!.longitude, pos.latitude, pos.longitude);
      }
      last = pos;
      _maybeSync();
      notifyListeners();
    });

    _stepSub = Pedometer.stepCountStream.listen((e) {
      _baseline ??= e.steps; // sensor reports steps since boot
      steps = e.steps - _baseline!;
      notifyListeners();
    }, onError: (e) => debugPrint('Pedometer error: $e'));

    running = true;
    notifyListeners();
  }

Future<void> _maybeSync() async {
  if (DateTime.now().difference(_lastSync).inSeconds < 15) return;
  _lastSync = DateTime.now();
  try {
    await Backend.updateProgress(steps, distanceM);
  } catch (e) {
    debugPrint('Sync failed: $e');
  }
}

  Future<void> stop() async {
    await _gps?.cancel();
    await _stepSub?.cancel();
    await FlutterForegroundTask.stopService();
    await Backend.updateProgress(steps, distanceM);
    running = false;
    notifyListeners();
  }
}