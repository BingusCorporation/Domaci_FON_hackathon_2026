import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show HapticFeedback, rootBundle;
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

class LiveRunner {
  final String uid, name;
  final int? bib;
  final double distanceM;
  LiveRunner(this.uid, this.name, this.bib, this.distanceM);
  factory LiveRunner.fromDoc(String id, Map<String, dynamic> m) =>
      LiveRunner(id, '${m['name'] ?? 'Runner'}', m['bib'] as int?, ((m['distanceM'] ?? 0) as num).toDouble());
}

/// Live ranking among everybody running with the app
class Positions {
  final int place, total;
  final LiveRunner? front, back; // nearest runner ahead / behind
  final List<LiveRunner> friends;
  Positions(this.place, this.total, this.front, this.back, this.friends);
}

class FriendException implements Exception {
  final String message;
  FriendException(this.message);
}

class Friendship {
  final String id, from, to, fromName, toName, fromId, toId, status;
  Friendship(this.id, this.from, this.to, this.fromName, this.toName, this.fromId, this.toId, this.status);
  factory Friendship.fromDoc(String id, Map<String, dynamic> m) => Friendship(id, m['from'], m['to'],
      '${m['fromName'] ?? ''}', '${m['toName'] ?? ''}', '${m['fromId'] ?? ''}', '${m['toId'] ?? ''}', '${m['status']}');
  bool get accepted => status == 'accepted';
  bool incomingFor(String me) => to == me && !accepted;
  bool outgoingFor(String me) => from == me && !accepted;
  String otherUid(String me) => from == me ? to : from;
  String otherName(String me) => from == me ? toName : fromName;
  String otherId(String me) => from == me ? toId : fromId;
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
  static String get uid => _auth.currentUser!.uid;

  static Future<void> signUp(String e, String pw) async {
    await _auth.createUserWithEmailAndPassword(email: e, password: pw);
    try {
      await ensureAccount(); // assigns the unique 5-digit ID
    } catch (err) {
      debugPrint('ensureAccount failed (will retry on home): $err');
    }
  }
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

  // ── Unique 5-digit friend ID (00010, 00011, … ; 00000–00009 reserved) ──
  static Future<String> ensureAccount() async {
    final u = _auth.currentUser!;
    final acc = _fs.collection('accounts').doc(u.uid);
    final counter = _fs.collection('counters').doc('userId');
    return _fs.runTransaction((tx) async {
      final a = await tx.get(acc);
      if (a.exists) return a.data()!['friendId'] as String;
      final c = await tx.get(counter);
      final next = c.exists ? (c.data()!['next'] as int) : 10;
      final id = next.toString().padLeft(5, '0');
      tx.set(counter, {'next': next + 1});
      tx.set(acc, {'friendId': id, 'email': u.email, 'createdAt': FieldValue.serverTimestamp()});
      tx.set(_fs.collection('friendIds').doc(id), {'uid': u.uid});
      return id;
    });
  }

  static Stream<Map<String, dynamic>?> accountStream() {
    final u = _auth.currentUser;
    if (u == null) return Stream.value(null);
    return _fs.collection('accounts').doc(u.uid).snapshots().map((d) => d.data());
  }

  // ── Friends (invite → accept) ──
  static Stream<List<Friendship>> friendshipsStream() {
    final u = _auth.currentUser;
    if (u == null) return Stream.value([]);
    return _fs
        .collection('friendships')
        .where('members', arrayContains: u.uid)
        .snapshots()
        .map((q) => q.docs.map((d) => Friendship.fromDoc(d.id, d.data())).toList());
  }

  static Stream<List<String>> friendUidsStream() {
    final me = _auth.currentUser?.uid ?? '';
    return friendshipsStream().map((l) => l.where((f) => f.accepted).map((f) => f.otherUid(me)).toList());
  }

  static Future<void> sendFriendRequest(String idText) async {
    final me = _auth.currentUser!;
    final id = idText.trim();
    if (!RegExp(r'^\d{5}$').hasMatch(id)) throw FriendException('Enter a 5-digit ID (for example 00010).');
    final myId = await ensureAccount();
    if (id == myId) throw FriendException("That's your own ID 🙂");
    final target = await _fs.collection('friendIds').doc(id).get();
    if (!target.exists) throw FriendException('No user with ID $id.');
    final toUid = target.data()!['uid'] as String;
    final col = _fs.collection('friendships');
    final fwd = await col.doc('${me.uid}_$toUid').get();
    final rev = await col.doc('${toUid}_${me.uid}').get();
    if (fwd.exists || rev.exists) {
      final accepted = (fwd.data() ?? rev.data())!['status'] == 'accepted';
      throw FriendException(accepted
          ? 'You are already friends.'
          : rev.exists
              ? 'They already invited you – accept it below.'
              : 'Invite already sent.');
    }
    Future<String> nameOf(String uid, String idStr) async =>
        '${(await _fs.collection('users').doc(uid).get()).data()?['name'] ?? 'Runner #$idStr'}';
    await col.doc('${me.uid}_$toUid').set({
      'from': me.uid,
      'to': toUid,
      'members': [me.uid, toUid],
      'fromId': myId,
      'toId': id,
      'fromName': await nameOf(me.uid, myId),
      'toName': await nameOf(toUid, id),
      'status': 'pending',
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  static Future<void> acceptFriend(String id) =>
      _fs.collection('friendships').doc(id).update({'status': 'accepted'});

  /// decline, cancel an invite, or remove a friend
  static Future<void> removeFriendship(String id) => _fs.collection('friendships').doc(id).delete();

  // ── Live positions: every runner publishes, everyone compares ──
  static Future<void> publishLive(String raceId,
      {required String name, int? bib, required double distanceM, required int elapsed, required int steps}) async {
    final u = _auth.currentUser;
    if (u == null) return;
    await _fs.collection('races').doc(raceId).collection('live').doc(u.uid).set({
      'name': name,
      'bib': bib,
      'distanceM': distanceM,
      'elapsed': elapsed,
      'steps': steps,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Cheap queries (count + 2 neighbours + friends) instead of listening to every runner.
  static Future<Positions> pollPositions(String raceId, double myDist, List<String> friendUids) async {
    final c = _fs.collection('races').doc(raceId).collection('live');
    final aheadF = c.where('distanceM', isGreaterThan: myDist).count().get();
    final totalF = c.count().get();
    final frontF = c.where('distanceM', isGreaterThan: myDist).orderBy('distanceM').limit(1).get();
    final backF = c.where('distanceM', isLessThan: myDist).orderBy('distanceM', descending: true).limit(1).get();
    final friendsF = _liveDocs(c, friendUids);
    final ahead = (await aheadF).count ?? 0;
    final total = (await totalF).count ?? 0;
    final fr = await frontF;
    final bk = await backF;
    LiveRunner? one(QuerySnapshot<Map<String, dynamic>> q) =>
        q.docs.isEmpty ? null : LiveRunner.fromDoc(q.docs.first.id, q.docs.first.data());
    final place = ahead + 1;
    return Positions(place, max(total, place), one(fr), one(bk), await friendsF);
  }

  static Future<List<LiveRunner>> _liveDocs(CollectionReference<Map<String, dynamic>> c, List<String> uids) async {
    final out = <LiveRunner>[];
    final ids = uids.take(60).toList();
    for (var i = 0; i < ids.length; i += 30) {
      final q = await c.where(FieldPath.documentId, whereIn: ids.sublist(i, min(i + 30, ids.length))).get();
      out.addAll(q.docs.map((d) => LiveRunner.fromDoc(d.id, d.data())));
    }
    return out;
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

  /// ADMIN (testing): makes the race look like it never happened –
  /// race back to "waiting", live positions deleted, every runner's pacer stats cleared.
  static Future<void> resetRace() async {
    final raceRef = _fs.collection('meta').doc('race');
    final cur = await raceRef.get();
    final ts = (cur.data()?['startedAt'] as Timestamp?)?.millisecondsSinceEpoch;
    await raceRef.set({'state': 'idle', 'resetAt': FieldValue.serverTimestamp()}); // drops startedAt
    await Future.delayed(const Duration(seconds: 2)); // let the phones stop tracking first
    if (ts != null) {
      final live = await _fs.collection('races').doc('$ts').collection('live').get();
      await _commitInChunks(live.docs.map((d) => d.reference).toList(), delete: true);
    }
    final users = await _fs.collection('users').where('distanceM', isGreaterThan: 0).get();
    await _commitInChunks(users.docs.map((d) => d.reference).toList(), data: {
      'steps': FieldValue.delete(),
      'distanceM': FieldValue.delete(),
      'appSeconds': FieldValue.delete(),
    });
  }

  static Future<void> _commitInChunks(List<DocumentReference<Map<String, dynamic>>> refs,
      {bool delete = false, Map<String, dynamic>? data}) async {
    for (var i = 0; i < refs.length; i += 400) {
      final b = _fs.batch();
      for (final r in refs.skip(i).take(400)) {
        if (delete) {
          b.delete(r);
        } else {
          b.update(r, data!);
        }
      }
      await b.commit();
    }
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
  final List<LatLng> route = [];
  RaceInfo race = const RaceInfo('idle', null);
  Positions? positions; // live ranking among everyone running with the app
  final List<String> feed = [];

  int _offsetMs = 0, _joinElapsed = 0, _ticks = 0, _nextMsgAt = 0, _lastMsgAt = -1000;
  int? _handledRace;
  String? _raceId;
  bool _polling = false;
  List<String> _friendUids = [];
  final _rnd = Random();
  Position? _last;
  int? _baseline;
  Timer? _timer;
  StreamSubscription<Position>? _gps;
  StreamSubscription<StepCount>? _stepSub;
  StreamSubscription<RaceInfo>? _raceSub;
  StreamSubscription<List<String>>? _friendSub;

  bool get running => state == RunState.running;
  double get _speed => distanceM / max(1, elapsed - _joinElapsed); // m/s since joining

  /// "120 m (~25 s)" – time estimate uses your own average speed
  String gapText(double meters) {
    final m = meters.abs();
    final sp = _speed;
    return sp > 0.5 ? '${m.round()} m (~${(m / sp).round()} s)' : '${m.round()} m';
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

  // ── Race sync: the admin's start button starts everyone ──
  Future<void> attachRace() async {
    await _raceSub?.cancel();
    await _friendSub?.cancel();
    try {
      _offsetMs = await Backend.clockOffsetMs();
    } catch (e) {
      debugPrint('Clock sync failed: $e');
    }
    _friendSub = Backend.friendUidsStream().listen((l) => _friendUids = l, onError: (e) => debugPrint('Friends: $e'));
    _raceSub = Backend.raceStream().listen(_onRace, onError: (e) => debugPrint('Race stream: $e'));
  }

  Future<void> detachRace() async {
    await _raceSub?.cancel();
    await _friendSub?.cancel();
    _raceSub = _friendSub = null;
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
      stop().then((_) {
        if (race.state == 'idle') _resetLocal();
      });
    } else if (r.state == 'idle') {
      _resetLocal();
    }
    notifyListeners();
  }

  /// race was reset by the admin → forget everything from it
  void _resetLocal() {
    elapsed = 0;
    steps = 0;
    distanceM = 0;
    route.clear();
    feed.clear();
    positions = null;
    error = null;
    notifyListeners();
  }

  Future<void> start() async {
    if (state != RunState.idle) return; // prevents double taps
    state = RunState.starting;
    error = null;
    notifyListeners();
    try {
      if (race.state != 'running' || race.startedAt == null) throw 'The race has not started yet.';
      _handledRace = race.startedAt!.millisecondsSinceEpoch;
      _raceId = '$_handledRace';
      profile = await Backend.myProfile();
      if (profile == null) throw 'Register first (Register tab) to take part in the race.';

      final loc = await Permission.location.request(); // ask FIRST, before any GPS check
      if (!loc.isGranted) {
        if (loc.isPermanentlyDenied) await openAppSettings();
        throw 'Location permission is required to track your run.';
      }
      await Permission.activityRecognition.request(); // optional: steps only
      await Permission.notification.request(); // optional: service notification
      if (!await Geolocator.isLocationServiceEnabled()) {
        await Geolocator.openLocationSettings();
        throw 'GPS is off. Turn on Location, then press Join race.';
      }

      steps = 0;
      distanceM = 0;
      elapsed = _raceElapsed();
      _joinElapsed = elapsed;
      _last = null;
      _baseline = null;
      _ticks = 0;
      _nextMsgAt = elapsed + 30;
      _lastMsgAt = -1000;
      feed.clear();
      route.clear();
      positions = null;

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
        debugPrint('Foreground service error: $e');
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
      _publish(); // appear in everyone's ranking immediately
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
    _ticks++;
    elapsed = _raceElapsed();
    if (_ticks % 5 == 0) _publish(); // my position → everyone
    if (_ticks % 10 == 2) _poll(); // everyone's position → me
    if (_ticks % 15 == 0 && profile != null) {
      Backend.updateProgress(steps, distanceM, elapsed).catchError((_) {});
    }
    notifyListeners();
  }

  Future<void> _publish() async {
    final id = _raceId;
    if (id == null || profile == null) return;
    try {
      await Backend.publishLive(id,
          name: '${profile!['name'] ?? 'Runner'}',
          bib: profile!['bib'] as int?,
          distanceM: distanceM,
          elapsed: elapsed,
          steps: steps);
    } catch (e) {
      debugPrint('publishLive: $e');
    }
  }

  Future<void> _poll() async {
    final id = _raceId;
    if (_polling || id == null) return;
    _polling = true;
    try {
      final p = await Backend.pollPositions(id, distanceM, _friendUids);
      positions = p;
      if (elapsed >= _nextMsgAt) {
        _randomMessage(p);
        _nextMsgAt = elapsed + 40 + _rnd.nextInt(50); // next one in 40–90 s
      } else if (elapsed - _lastMsgAt > 30) {
        _notify('📍 Place ${p.place} of ${p.total}');
      }
      notifyListeners();
    } catch (e) {
      debugPrint('pollPositions: $e');
    } finally {
      _polling = false;
    }
  }

  void _randomMessage(Positions p) {
    final opts = <String>[];
    final f = p.front, b = p.back;
    if (f != null) opts.add('⬆️ ${f.name} is ${gapText(max(0.0, f.distanceM - distanceM))} ahead of you');
    if (b != null) opts.add('⬇️ ${b.name} is ${gapText(max(0.0, distanceM - b.distanceM))} behind you');
    for (final r in p.friends) {
      final d = r.distanceM - distanceM;
      opts.add(d >= 0
          ? '👯 ${r.name} is ${gapText(d)} ahead of you'
          : '👯 You are ${gapText(d)} ahead of ${r.name}');
    }
    if (opts.isEmpty) return;
    final msg = opts[_rnd.nextInt(opts.length)];
    feed.insert(0, msg);
    if (feed.length > 8) feed.removeRange(8, feed.length);
    _lastMsgAt = elapsed;
    HapticFeedback.mediumImpact();
    _notify(msg);
  }

  Future<void> _notify(String text) async {
    try {
      await FlutterForegroundTask.updateService(notificationTitle: 'Race in progress 🏃', notificationText: text);
    } catch (_) {}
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
    state = RunState.idle;
    notifyListeners();
    if (profile != null && race.state != 'idle') {
      try {
        await Backend.updateProgress(steps, distanceM, elapsed);
      } catch (_) {}
      await _publish(); // final position stays in the ranking
    }
  }

  @override
  void dispose() {
    _cleanup();
    _raceSub?.cancel();
    _friendSub?.cancel();
    super.dispose();
  }
}