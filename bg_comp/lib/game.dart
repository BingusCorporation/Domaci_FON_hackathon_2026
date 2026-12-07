import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'screens.dart' show DiagonalBackground;
import 'services.dart';

// ════════════════════════ Settings ════════════════════════
/// Time you must wait between two quiz attempts (set to Duration.zero for testing).
const kQuizCooldown = Duration(minutes: 5);
const kQuizLength = 10;
const kChallengeTip = 'Only the knowledgeable give challenges 🧠';

// ════════════════════════ Paint colours ════════════════════════
class PaintColor {
  final int id; // 1..10  (0 = empty pixel)
  final String name;
  final Color color;
  final int price; // quiz points
  const PaintColor(this.id, this.name, this.color, this.price);
}

const kPaints = <PaintColor>[
  PaintColor(1, 'Blue', Color(0xFF1E88E5), 0),
  PaintColor(2, 'White', Color(0xFFFFFFFF), 0),
  PaintColor(3, 'Green', Color(0xFF2E9E5B), 0),
  PaintColor(4, 'Red', Color(0xFFE53935), 2),
  PaintColor(5, 'Yellow', Color(0xFFFDD835), 2),
  PaintColor(6, 'Orange', Color(0xFFFB8C00), 3),
  PaintColor(7, 'Black', Color(0xFF212121), 3),
  PaintColor(8, 'Purple', Color(0xFF8E24AA), 4),
  PaintColor(9, 'Pink', Color(0xFFEC407A), 4),
  PaintColor(10, 'Gold', Color(0xFFD4AF37), 6),
];
const kStarterIds = {1, 2, 3};

// ════════════════════════ Avatar encoding ════════════════════════
// 32×32 = 1024 pixels, one letter per pixel (a = empty, b..k = paint 1..10).
// If run-length encoding is shorter it is used instead:  "r" + (letter + count)…
// Stored as   "p<1024 letters>"  or  "r<runs>"  → at most 1025 characters, usually far less.
const _al = 'abcdefghijk';
const kAvatarSide = 32;

String encodeAvatar(List<int> px) {
  final raw = px.map((v) => _al[v]).join();
  final rle = StringBuffer();
  var i = 0;
  while (i < px.length) {
    var j = i;
    while (j < px.length && px[j] == px[i]) {
      j++;
    }
    rle..write(_al[px[i]])..write(j - i);
    i = j;
  }
  final r = rle.toString();
  return r.length < raw.length ? 'r$r' : 'p$raw';
}

List<int>? decodeAvatar(String s) {
  if (s.length < 2) return null;
  final body = s.substring(1);
  final out = <int>[];
  if (s[0] == 'p') {
    for (final ch in body.split('')) {
      final k = _al.indexOf(ch);
      out.add(k < 0 ? 0 : k);
    }
  } else if (s[0] == 'r') {
    var i = 0;
    while (i < body.length) {
      final c = _al.indexOf(body[i]);
      i++;
      var n = 0;
      while (i < body.length && body.codeUnitAt(i) >= 48 && body.codeUnitAt(i) <= 57) {
        n = n * 10 + (body.codeUnitAt(i) - 48);
        i++;
      }
      for (var k = 0; k < n && out.length < 1024; k++) {
        out.add(c < 0 ? 0 : c);
      }
    }
  } else {
    return null;
  }
  while (out.length < 1024) {
    out.add(0);
  }
  return out.sublist(0, 1024);
}

// ════════════════════════ Models ════════════════════════
class GameException implements Exception {
  final String message;
  GameException(this.message);
  @override
  String toString() => message;
}

class Wallet {
  final int points, challengePoints;
  final Set<int> owned;
  final DateTime? lastQuizAt;
  Wallet(this.points, this.challengePoints, this.owned, this.lastQuizAt);
  factory Wallet.fromMap(Map<String, dynamic>? m) {
    m ??= {};
    return Wallet(
      (m['points'] ?? 0) as int,
      (m['challengePoints'] ?? 0) as int,
      {...kStarterIds, ...((m['paints'] ?? const <dynamic>[]) as List).cast<int>()},
      (m['lastQuizAt'] as Timestamp?)?.toDate(),
    );
  }
  Duration get cooldownLeft {
    final t = lastQuizAt;
    if (t == null) return Duration.zero;
    final left = kQuizCooldown - DateTime.now().difference(t);
    return left.isNegative ? Duration.zero : left;
  }
}

class QuizResult {
  final int score, total;
  final bool challengePoint;
  QuizResult(this.score, this.total, this.challengePoint);
}

class Challenge {
  final String id, fromUid, fromName, toUid, toName, text, status;
  final DateTime? at;
  Challenge(this.id, this.fromUid, this.fromName, this.toUid, this.toName, this.text, this.status, this.at);
  factory Challenge.fromDoc(String id, Map<String, dynamic> m) => Challenge(
        id,
        m['fromUid'],
        '${m['fromName'] ?? 'A runner'}',
        m['toUid'],
        '${m['toName'] ?? 'A runner'}',
        '${m['text'] ?? ''}',
        '${m['status'] ?? 'pending'}',
        (m['createdAt'] as Timestamp?)?.toDate(),
      );
}

// ════════════════════════ Firestore ════════════════════════
class GameStore {
  static final _fs = FirebaseFirestore.instance;
  static final _auth = FirebaseAuth.instance;
  static String get uid => _auth.currentUser!.uid;
  static DocumentReference<Map<String, dynamic>> get _wallet => _fs.collection('wallets').doc(uid);

  static Stream<Wallet> walletStream() => _wallet.snapshots().map((d) => Wallet.fromMap(d.data()));
  static Future<Wallet> wallet() async => Wallet.fromMap((await _wallet.get()).data());

  /// +1 point per correct answer, +1 challenge point for a perfect score
  static Future<QuizResult> recordQuiz(int correct, int total) {
    return _fs.runTransaction((tx) async {
      final w = Wallet.fromMap((await tx.get(_wallet)).data());
      if (w.cooldownLeft > Duration.zero) throw GameException('Quiz is on cooldown.');
      final perfect = correct >= total;
      tx.set(
          _wallet,
          {
            'points': w.points + correct,
            'challengePoints': w.challengePoints + (perfect ? 1 : 0),
            'lastQuizAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true));
      return QuizResult(correct, total, perfect);
    });
  }

  static Future<void> buyPaint(PaintColor c) {
    return _fs.runTransaction((tx) async {
      final w = Wallet.fromMap((await tx.get(_wallet)).data());
      if (w.owned.contains(c.id)) throw GameException('You already own ${c.name}.');
      if (w.points < c.price) throw GameException('Not enough points for ${c.name}.');
      tx.set(
          _wallet,
          {
            'points': w.points - c.price,
            'paints': FieldValue.arrayUnion([c.id]),
          },
          SetOptions(merge: true));
    });
  }

  // ── avatar ──
  static Future<void> saveAvatar(List<int> px) =>
      _fs.collection('avatars').doc(uid).set({'data': encodeAvatar(px), 'updatedAt': FieldValue.serverTimestamp()});

  static Future<void> clearAvatar() => _fs.collection('avatars').doc(uid).delete();

  static Future<List<int>?> loadAvatar(String uid) async {
    try {
      final d = await _fs.collection('avatars').doc(uid).get();
      final s = d.data()?['data'] as String?;
      return s == null ? null : decodeAvatar(s);
    } catch (_) {
      return null;
    }
  }

  // ── challenges (cost: 1 challenge point, delivered to ALL friends) ──
  static Future<int> sendChallenge(String text) async {
    final me = uid;
    final friends = (await Backend.friendshipsStream().first).where((f) => f.accepted).toList();
    if (friends.isEmpty) throw GameException('Add at least one friend first (Friends tab).');
    final myName = '${(await _fs.collection('users').doc(me).get()).data()?['name'] ?? 'A runner'}';
    await _fs.runTransaction((tx) async {
      final w = Wallet.fromMap((await tx.get(_wallet)).data());
      if (w.challengePoints < 1) {
        throw GameException('You need a challenge point – get 10/10 in the quiz!');
      }
      tx.set(_wallet, {'challengePoints': w.challengePoints - 1}, SetOptions(merge: true));
      for (final f in friends) {
        final toUid = f.otherUid(me);
        final fname = f.otherName(me);
        tx.set(_fs.collection('challenges').doc(), {
          'fromUid': me,
          'fromName': myName,
          'toUid': toUid,
          'toName': fname.isEmpty ? 'Runner #${f.otherId(me)}' : fname,
          'members': [me, toUid],
          'text': text,
          'status': 'pending',
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
    });
    return friends.length;
  }

  static Stream<List<Challenge>> challengesStream() => _fs
          .collection('challenges')
          .where('members', arrayContains: uid)
          .snapshots()
          .map((q) {
        final l = q.docs.map((d) => Challenge.fromDoc(d.id, d.data())).toList();
        l.sort((a, b) => (b.at ?? DateTime.now()).compareTo(a.at ?? DateTime.now()));
        return l;
      });

  static Future<void> respond(String id, bool accept) =>
      _fs.collection('challenges').doc(id).update({'status': accept ? 'accepted' : 'declined'});
}

// ════════════════════════ Avatar widgets ════════════════════════
class AvatarCache {
  static final _mem = <String, Future<List<int>?>>{};
  static final version = ValueNotifier<int>(0);
  static Future<List<int>?> get(String uid) => _mem.putIfAbsent(uid, () => GameStore.loadAvatar(uid));
  static void invalidate(String uid) {
    _mem.remove(uid);
    version.value++;
  }
}

class _PixelPainter extends CustomPainter {
  final List<int> px;
  final bool grid;
  const _PixelPainter(this.px, this.grid);
  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / kAvatarSide;
    final p = Paint()..isAntiAlias = false;
    for (var y = 0; y < kAvatarSide; y++) {
      for (var x = 0; x < kAvatarSide; x++) {
        final id = px[y * kAvatarSide + x];
        p.color = id == 0
            ? ((x + y).isEven ? const Color(0xFFEEF4F4) : const Color(0xFFE2EBEB))
            : kPaints[id - 1].color;
        canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell + 0.6, cell + 0.6), p);
      }
    }
    if (grid && cell > 6) {
      final g = Paint()
        ..color = const Color(0x22000000)
        ..strokeWidth = 0.5;
      for (var i = 0; i <= kAvatarSide; i++) {
        canvas.drawLine(Offset(i * cell, 0), Offset(i * cell, size.height), g);
        canvas.drawLine(Offset(0, i * cell), Offset(size.width, i * cell), g);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PixelPainter old) => true;
}

/// Pixel-art avatar of any user; falls back to the default emoji.
class AvatarView extends StatelessWidget {
  final String uid, fallback;
  final double size;
  const AvatarView({super.key, required this.uid, required this.fallback, this.size = 40});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: AvatarCache.version,
        builder: (_, __, ___) => FutureBuilder<List<int>?>(
          future: AvatarCache.get(uid),
          builder: (c, s) {
            final px = s.data;
            return SizedBox(
              width: size,
              height: size,
              child: px == null
                  ? Center(child: Text(fallback, style: TextStyle(fontSize: size * 0.75)))
                  : RepaintBoundary(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(size * 0.16),
                        child: CustomPaint(painter: _PixelPainter(px, false)),
                      ),
                    ),
            );
          },
        ),
      );
}

// ════════════════════════ Shared bits ════════════════════════
PreferredSizeWidget _gameBar(String title, {List<Widget> actions = const []}) => AppBar(
      title: Text(title,
          style: GoogleFonts.barlowCondensed(
              fontSize: 26,
              fontWeight: FontWeight.w900,
              fontStyle: FontStyle.italic,
              letterSpacing: 2,
              color: Colors.white)),
      flexibleSpace: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(colors: [Color(0xFF066B4D), Color(0xFF087F5B), Color(0xFF087FA3)]),
        ),
      ),
      backgroundColor: Colors.transparent,
      foregroundColor: Colors.white,
      actions: actions,
    );

void _snack(BuildContext c, String m) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

// ════════════════════════ Quiz data ════════════════════════
/// a[0] is the correct answer (options are shuffled before showing)
class Q {
  final String q;
  final List<String> a;
  const Q(this.q, this.a);
}

const quizPool = <Q>[
  Q('In which year was the first modern Belgrade Marathon held?', ['1988', '1990', '1982', '1995']),
  Q('On which date did the first modern Belgrade Marathon take place?',
      ['8 May 1988', '1 January 1990', '17 April 1999', '23 March 1982']),
  Q('In which month is the Belgrade Marathon usually held?', ['April', 'October', 'July', 'December']),
  Q('The Belgrade Marathon revived a race first run in 1910. Between which places did that race go?',
      ['Obrenovac to Belgrade', 'Smederevo to Belgrade', 'Pančevo to Novi Sad', 'Kalemegdan to Avala']),
  Q('The 1910 "Great Walking Race" ended in which Belgrade park?',
      ['Košutnjak', 'Kalemegdan', 'Ada Ciganlija', 'Tašmajdan']),
  Q('Who won the 1910 race that inspired the marathon? (He was a bookstore owner.)',
      ['Aleksandar Popović', 'Rifat Zilkić', 'Dragan Isailović', 'Brana Radović']),
  Q('How many people took part in the 1910 Obrenovac–Belgrade race?', ['97', '45', '150', '210']),
  Q('Who, together with athletics trainer Brana Radović, launched the first modern Belgrade Marathon? (He was a Radio Studio B journalist.)',
      ['Đoka Vještica', 'Dejan Nikolić', 'Rifat Zilkić', 'Fred Lebow']),
  Q('Who won the very first modern Belgrade Marathon in 1988?',
      ['Rifat Zilkić', 'Dragan Isailović', 'Joseph Nzau', 'Albert Rop']),
  Q("Who won the men's race at the 2016 Belgrade Marathon?",
      ['Albert Rop (Kenya)', 'Stephen Katam (Kenya)', 'Silas Sang (Kenya)', 'Isaac Kiprop (Kenya)']),
  Q('Which edition of the Belgrade Marathon was held in 2016?', ['29th', '25th', '31st', '33rd']),
  Q('Which edition of the Belgrade Marathon was held in 2026?', ['39th', '29th', '35th', '42nd']),
  Q('What made the 1999 Belgrade Marathon unique?',
      ['It was held as a group run during the NATO bombing', 'It was run entirely at night', 'Only women were allowed to enter', 'It was run backwards']),
  Q('Which slogan did the 1999 wartime marathon run under?',
      ['Stop the War – Run the World', 'Run Belgrade Run', 'Faster, Higher, Stronger', 'Peace Through Sport']),
  Q('Since 1990 the Belgrade Marathon has had which standard length?', ['42.195 km', '40 km', '46.7 km', '23 km']),
  Q('In which year was the Belgrade Marathon cancelled because of the COVID-19 pandemic?',
      ['2020', '2019', '2021', '2022']),
  Q('In 2021 the Belgrade Marathon was held in which month?', ['June', 'April', 'October', 'December']),
  Q('Which race around the Belgrade Fortress has been organised by the same team since 1996?',
      ['Belgrade Race Through History', 'Danube Dash', 'Kalemegdan Cup', 'Sava Sprint']),
  Q("Belgrade's unique children's marathon has traditionally been run in which place?",
      ['The Belgrade Zoo', 'Ada Ciganlija', 'Tašmajdan Park', 'Sava Centar']),
  Q('Besides the full marathon, which races are part of the Belgrade Marathon event?',
      ['Half marathon and 10K', 'A 100 km ultra', 'A triathlon', 'A cycling stage']),
  Q('In 1989 the race started and finished in front of which building?',
      ['The Federal Parliament', 'Belgrade Fortress', 'The National Theatre', 'Ušće Tower']),
  Q('In which year did Belgrade declare the marathon an event of special importance for the city?',
      ['2003', '1988', '1999', '2015']),
  Q("Which country has produced the most men's winners in Belgrade Marathon history (as of 2025)?",
      ['Kenya', 'Ethiopia', 'Serbia', 'Tanzania']),
  Q("Until 2026 the men's course record was 2:10:54. In which year was it set?",
      ['2006', '2012', '1998', '2019']),
  Q('The founder of which famous marathon visited Belgrade in 1989?',
      ['New York Marathon', 'Boston Marathon', 'London Marathon', 'Berlin Marathon']),
  Q('In 2024, roughly how many people ran in all races of the Belgrade Marathon combined?',
      ['13,000', '3,000', '50,000', '500']),
  Q('The marathon race was first run at the modern Olympic Games in which city (1896)?',
      ['Athens', 'Paris', 'London', 'Rome']),
  Q('The marathon legend says a soldier ran from Marathon to Athens to announce victory over which empire?',
      ['Persia', 'Rome', 'Ottoman', 'Egypt']),
  Q('How long is a marathon?', ['42.195 km', '40 km', '42.5 km', '45.195 km']),
  Q('Which two rivers meet in Belgrade?',
      ['Sava and Danube', 'Drina and Morava', 'Tisa and Danube', 'Sava and Kolubara']),
  Q('In race results, DNF stands for…',
      ['Did Not Finish', 'Did Not Fall', 'Dropped Near Finish', 'Delayed, Not Finished']),
  Q('Official "chip time" is measured from…',
      ['When you cross the start mat', 'The starting gun', 'When you leave home', 'The first water station']),
];

class _Item {
  final String q;
  final List<String> options;
  final int correct;
  _Item(this.q, this.options, this.correct);
}

List<_Item> _draw() {
  final pool = [...quizPool]..shuffle();
  return pool.take(kQuizLength).map((x) {
    final opts = [...x.a];
    final right = opts.first;
    opts.shuffle();
    return _Item(x.q, opts, opts.indexOf(right));
  }).toList();
}

// ════════════════════════ Game hub tab ════════════════════════
class GameTab extends StatelessWidget {
  const GameTab({super.key});

  Widget _card(
      {required String emoji,
      required String title,
      required String subtitle,
      required VoidCallback onTap,
      Widget? trailing,
      bool dim = false}) {
    return Opacity(
      opacity: dim ? 0.55 : 1,
      child: Card(
        child: ListTile(
          leading: Text(emoji, style: const TextStyle(fontSize: 30)),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text(subtitle),
          trailing: trailing ?? const Icon(Icons.chevron_right),
          onTap: onTap,
        ),
      ),
    );
  }

  void _go(BuildContext c, Widget w) => Navigator.push(c, MaterialPageRoute(builder: (_) => w));

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Wallet>(
      stream: GameStore.walletStream(),
      builder: (context, snap) {
        if (snap.hasError) return Center(child: Text('Error: ${snap.error}'));
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final w = snap.data!;
        final cd = w.cooldownLeft;
        return ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                InkWell(
                  onTap: () => _go(context, const AvatarEditorScreen()),
                  child: AvatarView(uid: GameStore.uid, fallback: '🏃', size: 64),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('YOUR STASH', style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 4),
                    Wrap(spacing: 8, runSpacing: 4, children: [
                      Chip(label: Text('⭐ ${w.points} points')),
                      Chip(label: Text('🏆 ${w.challengePoints} challenge')),
                    ]),
                  ]),
                ),
              ]),
            ),
          ),
          _card(
            emoji: '🧠',
            title: 'Belgrade Marathon Quiz',
            subtitle: cd > Duration.zero
                ? 'Next try in ${cd.inMinutes + 1} min'
                : '$kQuizLength questions · 1 point each · 10/10 = challenge point',
            dim: cd > Duration.zero,
            onTap: () {
              if (cd > Duration.zero) {
                _snack(context, 'Next quiz in ${cd.inMinutes + 1} min – study the results meanwhile 😉');
              } else {
                _go(context, const QuizScreen());
              }
            },
          ),
          _card(
            emoji: '🎨',
            title: 'Paint shop',
            subtitle: 'Spend points on new colours',
            onTap: () => _go(context, const ShopScreen()),
          ),
          _card(
            emoji: '👾',
            title: 'Avatar editor',
            subtitle: 'Draw your own 32×32 pixel avatar',
            onTap: () => _go(context, const AvatarEditorScreen()),
          ),
          Tooltip(
            message: kChallengeTip,
            child: _card(
              emoji: '🏁',
              title: 'Create a challenge',
              subtitle: w.challengePoints > 0
                  ? 'Costs 1 🏆 · goes to all your friends'
                  : 'Needs 1 🏆 – score 10/10 in the quiz',
              dim: w.challengePoints < 1,
              onTap: () {
                if (w.challengePoints > 0) {
                  _go(context, const CreateChallengeScreen());
                } else {
                  _snack(context, kChallengeTip);
                }
              },
            ),
          ),
          StreamBuilder<List<Challenge>>(
            stream: GameStore.challengesStream(),
            builder: (c, cs) {
              final n = (cs.data ?? []).where((x) => x.toUid == GameStore.uid && x.status == 'pending').length;
              return _card(
                emoji: '📨',
                title: 'Challenges',
                subtitle: n > 0 ? '$n waiting for your answer' : 'Received and sent',
                trailing: Badge(label: Text('$n'), isLabelVisible: n > 0, child: const Icon(Icons.chevron_right)),
                onTap: () => _go(context, const ChallengesScreen()),
              );
            },
          ),
        ]);
      },
    );
  }
}

// ════════════════════════ Quiz screen ════════════════════════
class QuizScreen extends StatefulWidget {
  const QuizScreen({super.key});
  @override
  State<QuizScreen> createState() => _QuizScreenState();
}

class _QuizScreenState extends State<QuizScreen> {
  late final List<_Item> _items = _draw();
  int _i = 0, _score = 0;
  int? _picked;
  QuizResult? _result;
  String? _error;
  bool _saving = false;

  void _pick(int k) {
    if (_picked != null) return;
    setState(() {
      _picked = k;
      if (k == _items[_i].correct) _score++;
    });
  }

  Future<void> _next() async {
    if (_i < _items.length - 1) {
      setState(() {
        _i++;
        _picked = null;
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final r = await GameStore.recordQuiz(_score, _items.length);
      if (mounted) setState(() => _result = r);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _option(_Item it, int k) {
    Color bg = Colors.white;
    Widget? icon;
    if (_picked != null) {
      if (k == it.correct) {
        bg = const Color(0xFFD7F5E3);
        icon = const Icon(Icons.check_circle, color: Color(0xFF2E9E5B));
      } else if (k == _picked) {
        bg = const Color(0xFFFFD9D9);
        icon = const Icon(Icons.cancel, color: Color(0xFFE53935));
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _pick(k),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Expanded(child: Text(it.options[k], style: const TextStyle(fontSize: 16))),
              if (icon != null) icon,
            ]),
          ),
        ),
      ),
    );
  }

  Widget _question() {
    final it = _items[_i];
    final last = _i == _items.length - 1;
    return ListView(padding: const EdgeInsets.all(16), children: [
      LinearProgressIndicator(
          value: (_i + 1) / _items.length, minHeight: 8, borderRadius: BorderRadius.circular(8)),
      const SizedBox(height: 8),
      Text('Question ${_i + 1} of ${_items.length}   ·   Score $_score'),
      const SizedBox(height: 8),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(it.q, style: Theme.of(context).textTheme.titleLarge),
        ),
      ),
      const SizedBox(height: 4),
      for (var k = 0; k < it.options.length; k++) _option(it, k),
      if (_picked != null)
        FilledButton(
          onPressed: _saving ? null : _next,
          child: Text(_saving
              ? 'SAVING…'
              : last
                  ? (_error == null ? 'FINISH' : 'RETRY SAVING')
                  : 'NEXT'),
        ),
      if (_error != null)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: Colors.red))),
    ]);
  }

  Widget _summary() {
    final r = _result!;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(children: [
            Text('${r.score} / ${r.total}', style: Theme.of(context).textTheme.displayLarge),
            const SizedBox(height: 8),
            Text('+${r.score} ⭐ points', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            Text(
              r.challengePoint
                  ? '🏆 Perfect score! You earned a challenge point.'
                  : 'Get all ${r.total} right to earn a 🏆 challenge point.',
              textAlign: TextAlign.center,
            ),
          ]),
        ),
      ),
      const SizedBox(height: 8),
      FilledButton(onPressed: () => Navigator.pop(context), child: const Text('BACK TO GAME')),
    ]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: _gameBar('MARATHON QUIZ'),
        body: DiagonalBackground(child: _result != null ? _summary() : _question()),
      );
}

// ════════════════════════ Paint shop ════════════════════════
class ShopScreen extends StatelessWidget {
  const ShopScreen({super.key});

  Future<void> _buy(BuildContext c, PaintColor p) async {
    try {
      await GameStore.buyPaint(p);
      if (c.mounted) _snack(c, '${p.name} unlocked 🎨');
    } catch (e) {
      if (c.mounted) _snack(c, '$e');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: _gameBar('PAINT SHOP'),
        body: DiagonalBackground(
          child: StreamBuilder<Wallet>(
            stream: GameStore.walletStream(),
            builder: (context, snap) {
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final w = snap.data!;
              return ListView(padding: const EdgeInsets.all(16), children: [
                Center(child: Text('⭐ ${w.points} points', style: Theme.of(context).textTheme.headlineMedium)),
                const SizedBox(height: 8),
                for (final p in kPaints)
                  Card(
                    child: ListTile(
                      leading: Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: p.color,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0x33000000)),
                        ),
                      ),
                      title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(w.owned.contains(p.id)
                          ? (p.price == 0 ? 'Starter colour' : 'Owned')
                          : '${p.price} points'),
                      trailing: w.owned.contains(p.id)
                          ? const Icon(Icons.check_circle, color: Color(0xFF2E9E5B))
                          : FilledButton.tonal(
                              onPressed: w.points >= p.price ? () => _buy(context, p) : null,
                              child: const Text('BUY')),
                    ),
                  ),
              ]);
            },
          ),
        ),
      );
}

// ════════════════════════ Avatar editor ════════════════════════
class AvatarEditorScreen extends StatefulWidget {
  const AvatarEditorScreen({super.key});
  @override
  State<AvatarEditorScreen> createState() => _AvatarEditorScreenState();
}

class _AvatarEditorScreenState extends State<AvatarEditorScreen> {
  List<int> _px = List.filled(kAvatarSide * kAvatarSide, 0);
  Set<int> _owned = {...kStarterIds};
  final List<List<int>> _undo = [];
  int _color = 1; // 0 = eraser
  bool _fill = false, _grid = true, _ready = false, _saving = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final w = await GameStore.wallet();
      final a = await GameStore.loadAvatar(GameStore.uid);
      if (!mounted) return;
      setState(() {
        _owned = w.owned;
        if (a != null) _px = a;
      });
    } finally {
      if (mounted) setState(() => _ready = true);
    }
  }

  void _snapshot() {
    if (_undo.isNotEmpty && listEquals(_undo.last, _px)) return;
    _undo.add(List.of(_px));
    if (_undo.length > 30) _undo.removeAt(0);
  }

  void _apply(Offset p, double side) {
    final cell = side / kAvatarSide;
    final x = (p.dx / cell).floor(), y = (p.dy / cell).floor();
    if (x < 0 || y < 0 || x >= kAvatarSide || y >= kAvatarSide) return;
    if (_fill) {
      _flood(x, y);
    } else if (_px[y * kAvatarSide + x] != _color) {
      setState(() => _px[y * kAvatarSide + x] = _color);
    }
  }

  void _flood(int sx, int sy) {
    final target = _px[sy * kAvatarSide + sx];
    if (target == _color) return;
    final next = List.of(_px);
    final stack = <int>[sy * kAvatarSide + sx];
    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      if (next[i] != target) continue;
      next[i] = _color;
      final x = i % kAvatarSide, y = i ~/ kAvatarSide;
      if (x > 0) stack.add(i - 1);
      if (x < kAvatarSide - 1) stack.add(i + 1);
      if (y > 0) stack.add(i - kAvatarSide);
      if (y < kAvatarSide - 1) stack.add(i + kAvatarSide);
    }
    setState(() => _px = next);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await GameStore.saveAvatar(_px);
      AvatarCache.invalidate(GameStore.uid);
      if (mounted) {
        _snack(context, 'Avatar saved ✅');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) _snack(context, 'Could not save: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _swatch(int id) {
    final selected = _color == id;
    final owned = id == 0 || _owned.contains(id);
    final p = id == 0 ? null : kPaints[id - 1];
    return GestureDetector(
      onTap: () {
        if (owned) {
          setState(() {
            _color = id;
          });
        } else {
          _snack(context, '${p!.name} costs ${p.price} points – buy it in the Paint shop 🎨');
        }
      },
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: p?.color ?? const Color(0xFFEEF4F4),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? const Color(0xFF087F5B) : const Color(0x44000000), width: selected ? 3 : 1),
        ),
        child: id == 0
            ? const Icon(Icons.auto_fix_normal, size: 20)
            : (owned ? null : const Icon(Icons.lock, size: 18, color: Color(0xCC000000))),
      ),
    );
  }

  Widget _canvas(double side) => Container(
        width: side,
        height: side,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 8)],
        ),
        child: GestureDetector(
          onTapDown: (d) {
            _snapshot();
            _apply(d.localPosition, side);
          },
          onPanStart: (d) {
            _snapshot();
            _apply(d.localPosition, side);
          },
          onPanUpdate: (d) => _apply(d.localPosition, side),
          child: CustomPaint(painter: _PixelPainter(_px, _grid)),
        ),
      );

  Widget _palette() => Wrap(spacing: 6, runSpacing: 6, alignment: WrapAlignment.center, children: [
        _swatch(0),
        for (final p in kPaints) _swatch(p.id),
      ]);

  Widget _tools() => Wrap(alignment: WrapAlignment.center, children: [
        IconButton.filledTonal(
          tooltip: 'Pencil',
          isSelected: !_fill,
          icon: const Icon(Icons.edit),
          onPressed: () => setState(() => _fill = false),
        ),
        IconButton.filledTonal(
          tooltip: 'Fill bucket',
          isSelected: _fill,
          icon: const Icon(Icons.format_color_fill),
          onPressed: () => setState(() => _fill = true),
        ),
        IconButton(
          tooltip: 'Undo',
          icon: const Icon(Icons.undo),
          onPressed: _undo.isEmpty ? null : () => setState(() => _px = _undo.removeLast()),
        ),
        IconButton(
          tooltip: 'Clear',
          icon: const Icon(Icons.delete_outline),
          onPressed: () {
            _snapshot();
            setState(() => _px = List.filled(kAvatarSide * kAvatarSide, 0));
          },
        ),
        IconButton(
          tooltip: 'Grid',
          icon: Icon(_grid ? Icons.grid_on : Icons.grid_off),
          onPressed: () => setState(() => _grid = !_grid),
        ),
      ]);

  Widget _saveBar() => Row(children: [
        TextButton(
          onPressed: _saving
              ? null
              : () async {
                  await GameStore.clearAvatar();
                  AvatarCache.invalidate(GameStore.uid);
                  if (mounted) {
                    _snack(context, 'Back to the default emoji');
                    Navigator.pop(context);
                  }
                },
          child: const Text('Use emoji'),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'SAVING…' : 'SAVE AVATAR')),
        ),
      ]);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _gameBar('MY AVATAR'),
      body: DiagonalBackground(
        maxWidth: 1100,
        child: !_ready
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(builder: (context, cons) {
                // landscape: canvas on the left, colours / tools / save on the right
                if (cons.maxWidth > cons.maxHeight * 1.15) {
                  final side = min(cons.maxHeight - 24, cons.maxWidth * 0.5).clamp(140.0, 520.0).toDouble();
                  return Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _canvas(side),
                      const SizedBox(width: 16),
                      Expanded(
                        child: SingleChildScrollView(
                          child: Column(children: [
                            _palette(),
                            const SizedBox(height: 8),
                            _tools(),
                            const SizedBox(height: 12),
                            _saveBar(),
                          ]),
                        ),
                      ),
                    ]),
                  );
                }
                final side = min(cons.maxWidth - 24, cons.maxHeight - 250).clamp(160.0, 420.0).toDouble();
                return Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(children: [
                    Center(child: _canvas(side)),
                    const SizedBox(height: 10),
                    _palette(),
                    const SizedBox(height: 6),
                    _tools(),
                    const Spacer(),
                    _saveBar(),
                  ]),
                );
              }),
      ),
    );
  }
}

// ════════════════════════ Challenges ════════════════════════
class CreateChallengeScreen extends StatefulWidget {
  const CreateChallengeScreen({super.key});
  @override
  State<CreateChallengeScreen> createState() => _CreateChallengeScreenState();
}

class _CreateChallengeScreenState extends State<CreateChallengeScreen> {
  final _text = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _send() async {
    final t = _text.text.trim();
    if (t.length < 3) {
      setState(() => _error = 'Write your challenge first.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final n = await GameStore.sendChallenge(t);
      if (!mounted) return;
      _snack(context, 'Challenge sent to $n friend${n == 1 ? '' : 's'} 🏆');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const examples = [
      'The last one to finish buys dinner 🍝',
      'Loser carries the winner\'s bag 🎒',
      'First to beat 4:00 gets a coffee ☕',
    ];
    return Scaffold(
      appBar: _gameBar('NEW CHALLENGE', actions: const [
        Tooltip(
          message: kChallengeTip,
          triggerMode: TooltipTriggerMode.tap,
          showDuration: Duration(seconds: 3),
          child: Padding(padding: EdgeInsets.all(12), child: Icon(Icons.psychology, color: Colors.white)),
        ),
      ]),
      body: DiagonalBackground(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          const Text('Your challenge goes to ALL your friends. Each of them can accept or decline.'),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            maxLength: 140,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Your challenge'),
          ),
          Wrap(spacing: 8, children: [
            for (final e in examples) ActionChip(label: Text(e), onPressed: () => setState(() => _text.text = e)),
          ]),
          if (_error != null)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: Colors.red))),
          const SizedBox(height: 12),
          FilledButton(onPressed: _busy ? null : _send, child: Text(_busy ? 'SENDING…' : 'SEND TO FRIENDS (-1 🏆)')),
        ]),
      ),
    );
  }
}

class ChallengesScreen extends StatelessWidget {
  const ChallengesScreen({super.key});

  Widget _status(String s) => Chip(
        label: Text(s.toUpperCase()),
        backgroundColor: s == 'accepted'
            ? const Color(0xFFD7F5E3)
            : s == 'declined'
                ? const Color(0xFFFFD9D9)
                : const Color(0xFFFFF3CD),
      );

  @override
  Widget build(BuildContext context) {
    final me = GameStore.uid;
    return Scaffold(
      appBar: _gameBar('CHALLENGES'),
      body: DiagonalBackground(
        child: StreamBuilder<List<Challenge>>(
          stream: GameStore.challengesStream(),
          builder: (context, snap) {
            if (snap.hasError) return Center(child: Text('Error: ${snap.error}'));
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final all = snap.data!;
            final received = all.where((c) => c.toUid == me).toList();
            final sent = all.where((c) => c.fromUid == me).toList();
            return ListView(padding: const EdgeInsets.all(16), children: [
              Text('For you (${received.length})', style: Theme.of(context).textTheme.titleLarge),
              if (received.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('No challenges yet.')),
              for (final c in received)
                Card(
                  child: ListTile(
                    leading: AvatarView(uid: c.fromUid, fallback: '🏁', size: 40),
                    title: Text(c.text),
                    subtitle: Text('from ${c.fromName}'),
                    trailing: c.status == 'pending'
                        ? Row(mainAxisSize: MainAxisSize.min, children: [
                            IconButton(
                                icon: const Icon(Icons.check_circle, color: Color(0xFF2E9E5B)),
                                onPressed: () => GameStore.respond(c.id, true)),
                            IconButton(
                                icon: const Icon(Icons.cancel, color: Color(0xFFE53935)),
                                onPressed: () => GameStore.respond(c.id, false)),
                          ])
                        : _status(c.status),
                  ),
                ),
              const SizedBox(height: 16),
              Text('Sent by you (${sent.length})', style: Theme.of(context).textTheme.titleLarge),
              if (sent.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Nothing sent yet.')),
              for (final c in sent)
                Card(
                  child: ListTile(
                    leading: AvatarView(uid: c.toUid, fallback: '🏃', size: 40),
                    title: Text(c.text),
                    subtitle: Text('to ${c.toName}'),
                    trailing: _status(c.status),
                  ),
                ),
            ]);
          },
        ),
      ),
    );
  }
}