import 'dart:async' show Timer;
import 'dart:math' show max;
import 'dart:ui' show ImageFilter;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart'
    show Geolocator, LocationAccuracy, LocationPermission, LocationSettings;
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart' hide Path; // latlong2 has its own Path<T> that clashes with Flutter's
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import 'feedback.dart';
import 'game.dart';
import 'services.dart';

const _avatars = ['🦊', '🐢', '🐇', '🦁', '🐺', '🦄', '🐼', '🐯'];
String avatarFor(Object? bib) =>
    _avatars[(int.tryParse('$bib') ?? 0) % _avatars.length];

// ───────────── Auth ─────────────
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _email = TextEditingController();
  final _pw = TextEditingController();
  bool _signup = false;
  String? _err;

  Future<void> _submit() async {
    try {
      _signup
          ? await Backend.signUp(_email.text.trim(), _pw.text)
          : await Backend.signIn(_email.text.trim(), _pw.text);
    } catch (e) {
      setState(() => _err = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 2.5, sigmaY: 2.5),
                child: Image.asset('assets/bgmaraton.jpeg', fit: BoxFit.cover),
              ),
            ),
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color.fromRGBO(2, 64, 54, 0.20),
                      Color.fromRGBO(4, 48, 77, 0.42),
                    ],
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Column(
                      children: [
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 18),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 13),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: const [
                              BoxShadow(
                                  color: Color(0x44002F3A),
                                  blurRadius: 16,
                                  offset: Offset(0, 7)),
                            ],
                          ),
                          child: Row(
                            children: [
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _bubble(const Color(0xFF087F5B), 9),
                                  const SizedBox(height: 7),
                                  _bubble(const Color(0xFF147FC1), 6),
                                ],
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    ShaderMask(
                                      blendMode: BlendMode.srcIn,
                                      shaderCallback: (bounds) =>
                                          const LinearGradient(
                                        begin: Alignment.centerLeft,
                                        end: Alignment.centerRight,
                                        colors: [
                                          Color(0xFF087F5B),
                                          Color(0xFF147FC1)
                                        ],
                                      ).createShader(bounds),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          'MARATHONER',
                                          style: GoogleFonts.barlowCondensed(
                                            color: Colors.white,
                                            fontSize: 46,
                                            fontWeight: FontWeight.w900,
                                            fontStyle: FontStyle.italic,
                                            letterSpacing: 2.4,
                                            height: 0.95,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                            width: 18,
                                            height: 3,
                                            color: const Color(0xFF087F5B)),
                                        const SizedBox(width: 8),
                                        Text(
                                          'RUN FOR GLORY',
                                          style: GoogleFonts.barlowCondensed(
                                            color: const Color(0xFF0B5F5A),
                                            fontSize: 16,
                                            fontWeight: FontWeight.w800,
                                            fontStyle: FontStyle.italic,
                                            letterSpacing: 4,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                            width: 18,
                                            height: 3,
                                            color: const Color(0xFF147FC1)),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _bubble(const Color(0xFF147FC1), 6),
                                  const SizedBox(height: 7),
                                  _bubble(const Color(0xFF087F5B), 9),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Card(
                          color: Colors.white,
                          elevation: 8,
                          shadowColor: const Color(0x55002F3A),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(24)),
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                TextField(
                                    controller: _email,
                                    decoration: const InputDecoration(
                                        labelText: 'Email')),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: _pw,
                                  obscureText: true,
                                  decoration: const InputDecoration(
                                      labelText: 'Password'),
                                ),
                                if (_err != null)
                                  Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Text(_err!,
                                        style:
                                            const TextStyle(color: Colors.red)),
                                  ),
                                const SizedBox(height: 16),
                                FilledButton(
                                  onPressed: _submit,
                                  child: Text(
                                      _signup ? 'CREATE ACCOUNT' : 'LOG IN'),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      setState(() => _signup = !_signup),
                                  child: Text(_signup
                                      ? 'Have an account? Log in'
                                      : 'New here? Sign up'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  Widget _bubble(Color color, double size) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          shape: BoxShape.circle,
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
      );
}

// ───────────── Racing top bar ─────────────
class RaceAppBar extends StatelessWidget implements PreferredSizeWidget {
  final List<Widget> actions;
  const RaceAppBar({super.key, this.actions = const []});

  @override
  Size get preferredSize => const Size.fromHeight(68);

  @override
  Widget build(BuildContext context) {
    final live = context.select<TrackingService, bool>((t) => t.race.state == 'running');
    final top = MediaQuery.of(context).padding.top;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [Color(0xFF066B4D), Color(0xFF087F5B), Color(0xFF087FA3), Color(0xFF0A6C94)],
        ),
        boxShadow: [BoxShadow(color: Color(0x55002F3A), blurRadius: 12, offset: Offset(0, 4))],
      ),
      child: Stack(children: [
        const Positioned.fill(child: CustomPaint(painter: _SpeedStripes())),
        Positioned.fill(
          child: Padding(
            padding: EdgeInsets.fromLTRB(14, top, 6, 7),
            child: Row(children: [
              Transform.rotate(
                angle: -0.12,
                child: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(11),
                    boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 6, offset: Offset(0, 2))],
                  ),
                  child: const Icon(Icons.directions_run, color: Color(0xFF087F5B), size: 26),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'MARATHONER',
                    style: GoogleFonts.barlowCondensed(
                      color: Colors.white,
                      fontSize: 29,
                      fontWeight: FontWeight.w900,
                      fontStyle: FontStyle.italic,
                      letterSpacing: 2,
                      shadows: const [
                        Shadow(color: Color(0x66000000), blurRadius: 6, offset: Offset(0, 2))
                      ],
                    ),
                  ),
                ),
              ),
              if (live)
                Container(
                  margin: const EdgeInsets.only(left: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: const Color(0xFFE5383B), borderRadius: BorderRadius.circular(6)),
                  child: Text('● LIVE',
                      style: GoogleFonts.barlowCondensed(
                          color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 1.5)),
                ),
              const Spacer(),
              ...actions,
            ]),
          ),
        ),
        const Positioned(left: 0, right: 0, bottom: 0, height: 7, child: CustomPaint(painter: _CheckerStrip())),
      ]),
    );
  }
}

class _BarButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _BarButton({required this.icon, required this.tooltip, required this.onTap});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 6),
        child: Tooltip(
          message: tooltip,
          child: Material(
            color: const Color(0x2EFFFFFF),
            shape: const CircleBorder(side: BorderSide(color: Color(0x44FFFFFF))),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: Padding(padding: const EdgeInsets.all(9), child: Icon(icon, color: Colors.white, size: 20)),
            ),
          ),
        ),
      );
}

/// slanted "speed lines" on the bar
class _SpeedStripes extends CustomPainter {
  const _SpeedStripes();
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0x14FFFFFF);
    for (var i = 0; i < 4; i++) {
      final x = size.width * (0.38 + i * 0.17);
      canvas.drawPath(
          Path()
            ..moveTo(x, 0)
            ..lineTo(x + 26, 0)
            ..lineTo(x - 22, size.height)
            ..lineTo(x - 48, size.height)
            ..close(),
          paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

/// finish-line checker strip along the bottom edge of the bar
class _CheckerStrip extends CustomPainter {
  const _CheckerStrip();
  @override
  void paint(Canvas canvas, Size size) {
    const q = 7.0;
    final white = Paint()..color = const Color(0xF2FFFFFF);
    final dark = Paint()..color = const Color(0xFF063B33);
    var i = 0;
    for (var x = 0.0; x < size.width; x += q, i++) {
      canvas.drawRect(Rect.fromLTWH(x, 0, q, size.height), i.isEven ? white : dark);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

/// Light green ⟷ light blue diagonal bands for the app background
class DiagonalBackground extends StatelessWidget {
  final Widget child;
  /// content is centred and limited to this width (null = full width)
  final double? maxWidth;
  const DiagonalBackground({super.key, required this.child, this.maxWidth = 760});
  @override
  Widget build(BuildContext context) => SizedBox.expand(
        child: CustomPaint(
          painter: const _DiagonalBands(),
          child: maxWidth == null
              ? child
              : Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth!), child: child),
                ),
        ),
      );
}

class _DiagonalBands extends CustomPainter {
  const _DiagonalBands();
  @override
  void paint(Canvas canvas, Size size) {
    const band = 110.0; // size of one band step in px (45° direction)
    final rect = Offset.zero & size;
    final shader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment(2 * band / size.width - 1, 2 * band / size.height - 1),
      colors: const [Color(0xFFD6F1E3), Color(0xFFD6F1E3), Color(0xFFD2EAF7), Color(0xFFD2EAF7)],
      stops: const [0.0, 0.3, 0.7, 1.0],
      tileMode: TileMode.mirror, // green → blue → green → blue …
    ).createShader(rect);
    canvas.drawRect(rect, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

// ───────────── Home ─────────────
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _i = 0;

  late final TrackingService _tracking;

  Future<void> _confirmReset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Reset the race?'),
        content: const Text('This makes the race look like it never happened:\n\n'
            '• race goes back to "waiting for start"\n'
            '• all live positions are deleted\n'
            "• every runner's pacer stats are cleared\n\n"
            'Official results, friends, points and avatars are NOT touched.\n\n'
            'Are you sure?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('YES, RESET'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await Backend.resetRace();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Race reset ✅')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Reset failed: $e')));
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _tracking = context.read<TrackingService>();
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  @override
  void dispose() {
    _tracking.detachRace();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      await Backend
          .ensureAccount(); // makes sure everyone has a unique friend ID
    } catch (e) {
      debugPrint('ensureAccount: $e');
    }
    await _askPermissions(); // permissions first, so an auto-start never clashes with the dialog
    if (mounted) _tracking.attachRace();
  }

  Future<void> _askPermissions() async {
    if (await Permission.location.isGranted) return;
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Permissions'),
        content: const Text('To pace your run the app needs:\n\n'
            '📍 Location – GPS distance and route map\n'
            '👟 Physical activity – step counter\n'
            '🔔 Notifications – keeps tracking alive in the background\n'
            '📷 Camera – scan your race number'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('Continue'))
        ],
      ),
    );
    await Perms.requestAll();
  }

  late final Stream<Map<String, dynamic>?> _profile = Backend.profileStream();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Map<String, dynamic>?>(
      stream: _profile,
      builder: (context, snap) {
        final loading = snap.connectionState == ConnectionState.waiting;
        final profile = snap.data;
        final pages = [
          const RaceTab(),
          loading
              ? const Center(child: CircularProgressIndicator())
              : AccountTab(profile: profile),
          const FriendsTab(),
          const GameTab(),
          const BoardTab(),
        ];
        final wide = MediaQuery.of(context).size.width >= 600; // landscape phones, tablets
        final dests = <(IconData, String)>[
          (Icons.directions_run, 'Pacer'),
          (profile == null ? Icons.how_to_reg : Icons.account_circle, profile == null ? 'Register' : 'Account'),
          (Icons.group, 'Friends'),
          (Icons.sports_esports, 'Game'),
          (Icons.emoji_events, 'Podium'),
        ];
        final body = DiagonalBackground(maxWidth: _i == 0 ? null : 760, child: pages[_i]);
        final rail = LayoutBuilder(
          builder: (context, c) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: c.maxHeight),
              child: IntrinsicHeight(
                child: NavigationRail(
                  backgroundColor: const Color(0xFFF2F8F4),
                  indicatorColor: const Color(0xFFD9F0E7),
                  selectedIndex: _i,
                  onDestinationSelected: (v) => setState(() => _i = v),
                  labelType: NavigationRailLabelType.all,
                  destinations: [for (final d in dests) NavigationRailDestination(icon: Icon(d.$1), label: Text(d.$2))],
                ),
              ),
            ),
          ),
        );
        return Scaffold(
          appBar: RaceAppBar(actions: [
            if (Backend.isAdmin)
              _BarButton(
                icon: Icons.cloud_upload,
                tooltip: 'Upload official results',
                onTap: () => showDialog(context: context, builder: (_) => const _SeedDialog()),
              ),
            if (Backend.isAdmin)
              _BarButton(
                icon: Icons.restart_alt,
                tooltip: 'Reset race (testing)',
                onTap: _confirmReset,
              ),
            _BarButton(
              icon: Icons.feedback_outlined,
              tooltip: 'Send feedback',
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const FeedbackScreen())),
            ),
            _BarButton(icon: Icons.logout, tooltip: 'Log out', onTap: Backend.signOut),
          ]),
          body: wide ? Row(children: [rail, const VerticalDivider(width: 1), Expanded(child: body)]) : body,
          bottomNavigationBar: wide
              ? null
              : NavigationBar(
                  selectedIndex: _i,
                  onDestinationSelected: (v) => setState(() => _i = v),
                  destinations: [for (final d in dests) NavigationDestination(icon: Icon(d.$1), label: d.$2)],
                ),
        );
      },
    );
  }
}

class _SeedDialog extends StatefulWidget {
  const _SeedDialog();
  @override
  State<_SeedDialog> createState() => _SeedDialogState();
}

class _SeedDialogState extends State<_SeedDialog> {
  String _log = 'Uploading official results…';
  bool _done = false;
  @override
  void initState() {
    super.initState();
    Backend.seed((m) {
      if (mounted) setState(() => _log = m);
    })
        .then((_) => mounted ? setState(() => _done = true) : null)
        .catchError((e) {
      if (mounted)
        setState(() {
          _log = 'Failed: $e\n(Check firestore.rules + admin email)';
          _done = true;
        });
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Seed Firestore'),
        content: Text(_log),
        actions: [
          if (_done)
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'))
        ],
      );
}

// ───────────── Pacer tab ─────────────
class RaceTab extends StatelessWidget {
  const RaceTab({super.key});
  @override
  Widget build(BuildContext context) {
    final t = context.watch<TrackingService>();
    final km = t.distanceM / 1000;
    final pace =
        km > 0.05 ? fmtTime((t.elapsed / km).round()).substring(3) : '--:--';
    final head = <Widget>[
      Center(child: Text(fmtTime(t.elapsed), style: Theme.of(context).textTheme.displayLarge)),
      const SizedBox(height: 8),
      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        _Stat('${km.toStringAsFixed(2)}', 'km'),
        _Stat(pace, 'min/km'),
        _Stat('${t.steps}', 'steps'),
      ]),
      const SizedBox(height: 12),
      _PositionCard(t),
      const SizedBox(height: 12),
    ];
    final tail = <Widget>[
      if (t.error != null)
        Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(t.error!, style: const TextStyle(color: Colors.red))),
      _RaceStatus(t),
      const SizedBox(height: 8),
      if (Backend.isAdmin)
        FilledButton.icon(
          icon: Icon(t.race.state == 'running' ? Icons.stop : Icons.flag),
          label: Text(t.race.state == 'running' ? 'End race for everyone' : 'Start race for everyone'),
          onPressed: () => t.race.state == 'running' ? Backend.endRace() : Backend.startRace(),
        ),
      if (t.race.state == 'running' && t.state == RunState.idle)
        FilledButton.tonalIcon(
          icon: const Icon(Icons.directions_run),
          label: const Text('Join race'),
          onPressed: t.start,
        ),
      if (t.state == RunState.starting) const Center(child: CircularProgressIndicator()),
      if (t.running)
        OutlinedButton.icon(icon: const Icon(Icons.stop), label: const Text('Finish my run'), onPressed: t.stop),
      const SizedBox(height: 8),
      const Text('This time is just your pacer. Podium places use the official results.',
          textAlign: TextAlign.center, style: TextStyle(fontSize: 12)),
      if (t.running && t.profile == null)
        const Padding(
            padding: EdgeInsets.only(top: 16),
            child: Text('Register your race number to see rivals and save your stats.', textAlign: TextAlign.center)),
    ];
    return LayoutBuilder(builder: (context, cons) {
      if (cons.maxWidth < 700) {
        // portrait / narrow: a single scrolling column
        return ListView(padding: const EdgeInsets.all(16), children: [
          ...head,
          RunMap(t.route),
          const SizedBox(height: 12),
          ...tail,
        ]);
      }
      // landscape / wide: info on the left, a big map on the right
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 5, child: ListView(padding: const EdgeInsets.all(16), children: [...head, ...tail])),
        Expanded(
          flex: 6,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 16, 16, 16),
            child: RunMap(t.route, height: max(220.0, cons.maxHeight - 32)),
          ),
        ),
      ]);
    });
  }
}

class _RaceStatus extends StatelessWidget {
  final TrackingService t;
  const _RaceStatus(this.t);
  @override
  Widget build(BuildContext context) {
    final txt = switch (t.race.state) {
      'running' => '🟢 Race is live',
      'finished' => '🏁 Race finished',
      _ => '🟡 Waiting for the organizer to start the race…',
    };
    return Center(
        child: Text(txt, style: Theme.of(context).textTheme.titleMedium));
  }
}

class _Stat extends StatelessWidget {
  final String v, l;
  const _Stat(this.v, this.l);
  @override
  Widget build(BuildContext c) => Column(children: [
        Text(v, style: Theme.of(c).textTheme.headlineMedium),
        Text(l, style: Theme.of(c).textTheme.bodySmall),
      ]);
}

class _PositionCard extends StatelessWidget {
  final TrackingService t;
  const _PositionCard(this.t);

  Widget _runner(String label, LiveRunner r, bool ahead) {
    final d = ahead
        ? max(0.0, r.distanceM - t.distanceM)
        : max(0.0, t.distanceM - r.distanceM);
    return ListTile(
      dense: true,
      leading: AvatarView(
          uid: r.uid, fallback: avatarFor(r.bib ?? r.uid.hashCode), size: 34),
      title: Text('$label ${r.name}'),
      subtitle: Text('${t.gapText(d)} ${ahead ? 'ahead' : 'behind'}'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = t.positions;
    final hint = t.race.state == 'idle'
        ? 'Your live position appears when the race starts.'
        : t.race.state == 'finished'
            ? 'Race finished.'
            : t.running
                ? 'Waiting for other runners…'
                : 'Tap "Join race" to see your position.';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              p == null
                  ? '📍 Your position'
                  : '📍 #${p.place} of ${p.total} runners',
              style: Theme.of(context).textTheme.titleLarge),
          Text(p == null ? hint : 'among everyone running with the app',
              style: Theme.of(context).textTheme.bodySmall),
          if (p != null && p.front != null)
            _runner('Next ahead:', p.front!, true),
          if (p != null && p.back != null)
            _runner('Behind you:', p.back!, false),
          if (p != null && p.friends.isNotEmpty) ...[
            const Divider(),
            for (final r in p.friends)
              ListTile(
                dense: true,
                leading: const Text('👯', style: TextStyle(fontSize: 22)),
                title: Text(r.name),
                subtitle: Text(r.distanceM >= t.distanceM
                    ? '${t.gapText(r.distanceM - t.distanceM)} ahead'
                    : '${t.gapText(t.distanceM - r.distanceM)} behind'),
              ),
          ],
          if (t.feed.isNotEmpty) ...[
            const Divider(),
            for (final f in t.feed)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(f))
          ],
        ]),
      ),
    );
  }
}

// ───────────── Friends tab ─────────────
class FriendsTab extends StatefulWidget {
  const FriendsTab({super.key});
  @override
  State<FriendsTab> createState() => _FriendsTabState();
}

class _FriendsTabState extends State<FriendsTab> {
  final _id = TextEditingController();
  late final Stream<List<Friendship>> _friends = Backend.friendshipsStream();
  late final Stream<Map<String, dynamic>?> _acc = Backend.accountStream();
  String? _msg;
  bool _ok = false, _busy = false;

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      await Backend.sendFriendRequest(_id.text);
      _id.clear();
      setState(() {
        _msg = 'Invite sent ✅';
        _ok = true;
      });
    } on FriendException catch (e) {
      setState(() {
        _msg = e.message;
        _ok = false;
      });
    } catch (e) {
      setState(() {
        _msg = 'Something went wrong: $e';
        _ok = false;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _live(TrackingService t, String uid) {
    final m = t.positions?.friends.where((f) => f.uid == uid);
    if (m == null || m.isEmpty) return null;
    final d = m.first.distanceM - t.distanceM;
    return d >= 0 ? '🏃 ${t.gapText(d)} ahead' : '🏃 ${t.gapText(d)} behind';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<TrackingService>();
    return StreamBuilder<List<Friendship>>(
      stream: _friends,
      builder: (context, snap) {
        final me = Backend.uid;
        final all = snap.data ?? [];
        final incoming = all.where((f) => f.incomingFor(me)).toList();
        final outgoing = all.where((f) => f.outgoingFor(me)).toList();
        final friends = all.where((f) => f.accepted).toList();
        String nm(Friendship f) => f.otherName(me).isEmpty
            ? 'Runner #${f.otherId(me)}'
            : f.otherName(me);
        return ListView(padding: const EdgeInsets.all(16), children: [
          StreamBuilder<Map<String, dynamic>?>(
            stream: _acc,
            builder: (c, a) {
              final id = a.data?['friendId'] as String?;
              return Card(
                child: ListTile(
                  title: const Text('Your friend ID'),
                  subtitle: Text(id ?? 'Creating…',
                      style: Theme.of(context).textTheme.headlineMedium),
                  trailing: IconButton(
                    icon: const Icon(Icons.copy),
                    onPressed: id == null
                        ? null
                        : () {
                            Clipboard.setData(ClipboardData(text: id));
                            ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('ID copied')));
                          },
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
                child: TextField(
                    controller: _id,
                    keyboardType: TextInputType.number,
                    maxLength: 5,
                    decoration: const InputDecoration(
                        labelText: "Friend's ID (5 digits)", counterText: ''))),
            const SizedBox(width: 8),
            FilledButton(
                onPressed: _busy ? null : _send,
                child: Text(_busy ? '…' : 'Invite')),
          ]),
          if (_msg != null)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_msg!,
                    style: TextStyle(color: _ok ? Colors.green : Colors.red))),
          if (incoming.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('Invites for you',
                style: Theme.of(context).textTheme.titleMedium),
            for (final f in incoming)
              ListTile(
                title: Text(nm(f)),
                subtitle: Text('#${f.otherId(me)} wants to be your friend'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      icon: const Icon(Icons.check_circle, color: Colors.green),
                      onPressed: () => Backend.acceptFriend(f.id)),
                  IconButton(
                      icon: const Icon(Icons.cancel, color: Colors.red),
                      onPressed: () => Backend.removeFriendship(f.id)),
                ]),
              ),
          ],
          const SizedBox(height: 16),
          Text('Friends (${friends.length})',
              style: Theme.of(context).textTheme.titleMedium),
          if (friends.isEmpty)
            const Padding(
                padding: EdgeInsets.all(8),
                child: Text('No friends yet – share your ID!')),
          for (final f in friends)
            ListTile(
              leading: AvatarView(
                  uid: f.otherUid(me), fallback: avatarFor(f.otherId(me)), size: 40),
              title: Text(nm(f)),
              subtitle: Text(_live(t, f.otherUid(me)) ?? '#${f.otherId(me)}'),
              trailing: IconButton(
                  icon: const Icon(Icons.person_remove),
                  onPressed: () => Backend.removeFriendship(f.id)),
            ),
          if (outgoing.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('Waiting for answer',
                style: Theme.of(context).textTheme.titleMedium),
            for (final f in outgoing)
              ListTile(
                title: Text(nm(f)),
                subtitle: Text('#${f.otherId(me)} · invite pending'),
                trailing: IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Backend.removeFriendship(f.id)),
              ),
          ],
        ]);
      },
    );
  }
}

// ───────────── Run map (flutter_map + OpenStreetMap) ─────────────
class RunMap extends StatefulWidget {
  final List<LatLng> route;
  final double height;
  const RunMap(this.route, {super.key, this.height = 260});
  @override
  State<RunMap> createState() => _RunMapState();
}

class _RunMapState extends State<RunMap> {
  final _c = MapController();
  bool _ready = false;
  LatLng? _here; // where the phone is right now (even before the race)
  Timer? _retry;
  int _tries = 0;

  @override
  void initState() {
    super.initState();
    _locate();
    // permissions may be granted a moment later → retry a few times
    _retry = Timer.periodic(const Duration(seconds: 3), (t) {
      if (_here != null || ++_tries > 10) {
        t.cancel();
        return;
      }
      _locate();
    });
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  Future<void> _locate() async {
    try {
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) return;
      if (!await Geolocator.isLocationServiceEnabled()) return;
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) _setHere(LatLng(last.latitude, last.longitude));
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 10)),
      );
      _setHere(LatLng(p.latitude, p.longitude));
    } catch (_) {}
  }

  void _setHere(LatLng l) {
    if (!mounted) return;
    setState(() => _here = l);
    if (_ready && widget.route.isEmpty) _c.move(l, 16);
  }

  @override
  void didUpdateWidget(RunMap old) {
    super.didUpdateWidget(old);
    if (_ready && widget.route.isNotEmpty) _c.move(widget.route.last, _c.camera.zoom);
  }

  void _recenter() {
    final f = widget.route.isNotEmpty ? widget.route.last : _here;
    if (f != null && _ready) _c.move(f, 16);
    _locate();
  }

  @override
  Widget build(BuildContext context) {
    final last = widget.route.isEmpty ? null : widget.route.last;
    final focus = last ?? _here;
    return SizedBox(
      height: widget.height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(children: [
          FlutterMap(
            mapController: _c,
            options: MapOptions(
              initialCenter: focus ?? const LatLng(44.8125, 20.4612), // Belgrade only until we know where you are
              initialZoom: focus == null ? 12 : 16,
              onMapReady: () {
                _ready = true;
                final f = widget.route.isNotEmpty ? widget.route.last : _here;
                if (f != null) _c.move(f, 16);
              },
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'Domacki.hack',
              ),
              if (widget.route.length > 1)
                PolylineLayer(polylines: [
                  Polyline(points: widget.route, strokeWidth: 5, color: Colors.deepOrange),
                ]),
              MarkerLayer(markers: [
                if (last != null)
                  Marker(
                      point: last,
                      width: 40,
                      height: 40,
                      child: const Icon(Icons.directions_run, color: Colors.blue, size: 32))
                else if (_here != null)
                  Marker(
                    point: _here!,
                    width: 22,
                    height: 22,
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E88E5),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 6)],
                      ),
                    ),
                  ),
              ]),
              const RichAttributionWidget(
                  attributions: [TextSourceAttribution('© OpenStreetMap contributors')]),
            ],
          ),
          Positioned(
            right: 8,
            top: 8,
            child: Material(
              color: Colors.white,
              elevation: 2,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: _recenter,
                child: const Padding(
                  padding: EdgeInsets.all(8),
                  child: Icon(Icons.my_location, size: 22, color: Color(0xFF087F5B)),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

// ───────────── Register / Account tab ─────────────
bool _isVerified(Map<String, dynamic> p) =>
    p['verified'] == true || (p['verified'] == null && p['bib'] != null);

class AccountTab extends StatefulWidget {
  final Map<String, dynamic>? profile;
  const AccountTab({super.key, required this.profile});
  @override
  State<AccountTab> createState() => _AccountTabState();
}

class _AccountTabState extends State<AccountTab> {
  final _name = TextEditingController();
  final _bib = TextEditingController();
  String _phase = 'before';
  String? _error;
  bool _busy = false;

  Future<void> _scan() async {
    await Permission.camera.request();
    final f = await ImagePicker().pickImage(source: ImageSource.camera);
    if (f == null) return;
    final (bib, raw) = await Ocr.readBib(f.path);
    if (bib != null) {
      _bib.text = bib;
      await LocalDb.saveScan(bib, raw);
    }
    setState(() =>
        _error = bib == null ? 'No number found. Try again or type it.' : null);
  }

  Future<void> _submit(String name, String bib, String phase) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Backend.register(
          name, bib, phase); // profile stream switches the view automatically
      _bib.clear();
    } on RegisterException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _err() => _error == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(_error!, style: const TextStyle(color: Colors.red)));

  Widget _bibRow(String label) => Row(children: [
        Expanded(
            child: TextField(
                controller: _bib,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: label))),
        IconButton(icon: const Icon(Icons.camera_alt), onPressed: _scan),
      ]);

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    if (p == null) return _registerForm();
    return _isVerified(p) ? _infoView(p) : _pendingView(p);
  }

  // ── 1) Not registered yet ──
  Widget _registerForm() {
    final before = _phase == 'before';
    return ListView(padding: const EdgeInsets.all(16), children: [
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'before', label: Text('Before race')),
          ButtonSegment(value: 'after', label: Text('After race')),
        ],
        selected: {_phase},
        onSelectionChanged: (s) => setState(() {
          _phase = s.first;
          _error = null;
        }),
      ),
      const SizedBox(height: 16),
      Text(
        before
            ? 'Just tell us your name. After the race you can add your race number in the Account tab to claim your official result.'
            : 'Enter your name and race number exactly as in the official results.',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      TextField(
          controller: _name,
          decoration:
              const InputDecoration(labelText: 'First name and surname')),
      if (!before) _bibRow('Race number'),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: _busy
            ? null
            : () => _submit(_name.text, before ? '' : _bib.text, _phase),
        child: Text(_busy ? 'Checking…' : 'Register'),
      ),
      _err(),
    ]);
  }

  // ── 2) Registered before the race, number not added yet ──
  Widget _pendingView(Map<String, dynamic> p) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      Card(
        child: ListTile(
          leading: const Text('🏃', style: TextStyle(fontSize: 36)),
          title: Text('${p['name']}'),
          subtitle:
              const Text('⏳ Pre-race registration · waiting for race number'),
        ),
      ),
      const SizedBox(height: 8),
      const Text(
          'When the official results are published, add your race number to verify '
          'your name and claim your place on the podium.'),
      _bibRow('Race number'),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: _busy
            ? null
            : () {
                if (_bib.text.trim().isEmpty) {
                  setState(() => _error = 'Enter your race number.');
                  return;
                }
                _submit('${p['name']}', _bib.text, '${p['phase'] ?? 'before'}');
              },
        child: Text(_busy ? 'Checking…' : 'Verify with race number'),
      ),
      _err(),
      _appStats(p),
    ]);
  }

  // ── 3) Verified: just show everything ──
  Widget _infoView(Map<String, dynamic> p) {
    final fin = p['chipSeconds'] != null;
    final g = p['gender'] == 'F' ? 'Women' : 'Men';
    const statusText = {
      'DNF': 'Did not finish',
      'DSQ': 'Disqualified',
      'DNS': 'Did not start',
      'FIN': 'Finished'
    };
    Widget row(String l, String v) => ListTile(
        dense: true,
        title: Text(l),
        trailing: Text(v, style: const TextStyle(fontWeight: FontWeight.bold)));
    return ListView(padding: const EdgeInsets.all(16), children: [
      Card(
        child: Column(children: [
          ListTile(
            leading: AvatarView(
                uid: Backend.uid, fallback: avatarFor(p['bib']), size: 48),
            title: Text('${p['name']}',
                style: Theme.of(context).textTheme.titleLarge),
            subtitle: Text('✅ Verified · #${p['bib']} · ${p['nat'] ?? ''}'),
          ),
          const Divider(height: 1),
          row('Status', statusText['${p['status']}'] ?? '${p['status']}'),
          if (fin) ...[
            row('Official time (chip)', '${p['chipTime']}'),
            row('Gun time', '${p['gunTime']}'),
            row('Overall place', '#${p['overallPlace']}'),
            row('$g place', '#${p['place']}'),
          ],
          row('Registered',
              p['phase'] == 'after' ? 'After the race' : 'Before the race'),
        ]),
      ),
      _appStats(p),
    ]);
  }

  Widget _appStats(Map<String, dynamic> p) {
    final d = (p['distanceM'] ?? 0) as num;
    if (d <= 0) return const SizedBox.shrink();
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Column(children: [
        const ListTile(
            dense: true, title: Text('Your pacer stats (from the app)')),
        ListTile(
            dense: true,
            title: const Text('Distance'),
            trailing: Text('${(d / 1000).toStringAsFixed(2)} km')),
        ListTile(
            dense: true,
            title: const Text('Steps'),
            trailing: Text('${p['steps'] ?? 0}')),
        ListTile(
            dense: true,
            title: const Text('Time'),
            trailing: Text(fmtTime((p['appSeconds'] ?? 0) as int))),
      ]),
    );
  }
}

// ───────────── Podium (official times) ─────────────
class BoardTab extends StatefulWidget {
  const BoardTab({super.key});
  @override
  State<BoardTab> createState() => _BoardTabState();
}

class _BoardTabState extends State<BoardTab> {
  String _g = 'ALL';
  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'ALL', label: Text('All')),
              ButtonSegment(value: 'F', label: Text('Women')),
              ButtonSegment(value: 'M', label: Text('Men')),
            ],
            selected: {_g},
            onSelectionChanged: (s) => setState(() => _g = s.first),
          ),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: Backend.leaderboard(),
            builder: (c, s) {
              if (s.hasError) return Center(child: Text('Error: ${s.error}'));
              if (!s.hasData)
                return const Center(child: CircularProgressIndicator());
              final docs = s.data!.docs
                  .map((d) => {...d.data(), 'uid': d.id})
                  .where((d) => _g == 'ALL' || d['gender'] == _g)
                  .toList();
              if (docs.isEmpty)
                return const Center(child: Text('No verified runners yet 🏁'));
              const medals = ['🥇', '🥈', '🥉'];
              return ListView.builder(
                itemCount: docs.length,
                itemBuilder: (_, i) {
                  final d = docs[i];
                  final app = (d['distanceM'] ?? 0) > 0
                      ? '  ·  app: ${((d['distanceM'] as num) / 1000).toStringAsFixed(1)} km, ${d['steps'] ?? 0} steps'
                      : '';
                  return ListTile(
                    leading: Text(i < 3 ? medals[i] : '${i + 1}',
                        style: const TextStyle(fontSize: 28)),
                    title: Row(children: [
                      AvatarView(
                          uid: '${d['uid']}',
                          fallback: avatarFor(d['bib']),
                          size: 30),
                      const SizedBox(width: 8),
                      Expanded(child: Text('${d['name']}  #${d['bib']}')),
                    ]),
                    subtitle: Text(
                        'Official #${d['overallPlace']} overall · #${d['place']} ${d['gender'] == 'F' ? 'W' : 'M'}$app'),
                    trailing: Text('${d['chipTime']}',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                  );
                },
              );
            },
          ),
        ),
      ]);
}