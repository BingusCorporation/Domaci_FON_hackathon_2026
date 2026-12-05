import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import 'services.dart';

const _avatars = ['🦊', '🐢', '🐇', '🦁', '🐺', '🦄', '🐼', '🐯'];
String avatarFor(String bib) => _avatars[(int.tryParse(bib) ?? 0) % _avatars.length];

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
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: SingleChildScrollView(
              child: Column(children: [
                const Text('🏃‍♂️🏅', style: TextStyle(fontSize: 56)),
                const SizedBox(height: 16),
                TextField(controller: _email, decoration: const InputDecoration(labelText: 'Email')),
                TextField(
                    controller: _pw,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'Password')),
                if (_err != null)
                  Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(_err!, style: const TextStyle(color: Colors.red))),
                const SizedBox(height: 16),
                FilledButton(onPressed: _submit, child: Text(_signup ? 'Create account' : 'Log in')),
                TextButton(
                    onPressed: () => setState(() => _signup = !_signup),
                    child: Text(_signup ? 'Have an account? Log in' : 'New here? Sign up')),
              ]),
            ),
          ),
        ),
      );
}

// ───────────── Home with tabs ─────────────
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _i = 0;
  @override
  Widget build(BuildContext context) {
    const pages = [RaceTab(), ScanTab(), BoardTab()];
    return Scaffold(
      appBar: AppBar(title: const Text('Marathon Buddy'), actions: [
        IconButton(icon: const Icon(Icons.logout), onPressed: Backend.signOut),
      ]),
      body: pages[_i],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _i,
        onDestinationSelected: (v) => setState(() => _i = v),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.directions_run), label: 'Race'),
          NavigationDestination(icon: Icon(Icons.camera_alt), label: 'Scan bib'),
          NavigationDestination(icon: Icon(Icons.emoji_events), label: 'Podium'),
        ],
      ),
    );
  }
}

// ───────────── Race tab ─────────────
class RaceTab extends StatelessWidget {
  const RaceTab({super.key});
  @override
  Widget build(BuildContext context) {
    final t = context.watch<TrackingService>();
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('${(t.distanceM / 1000).toStringAsFixed(2)} km',
            style: Theme.of(context).textTheme.displayMedium),
        Text('${t.steps} steps', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 24),
        FilledButton.icon(
          icon: Icon(t.running ? Icons.stop : Icons.play_arrow),
          label: Text(t.running ? 'Finish' : 'Start race'),
          onPressed: t.running ? t.stop : t.start,
        ),
      ]),
    );
  }
}

// ───────────── Scan + register tab ─────────────
class ScanTab extends StatefulWidget {
  const ScanTab({super.key});
  @override
  State<ScanTab> createState() => _ScanTabState();
}

class _ScanTabState extends State<ScanTab> {
  final _name = TextEditingController();
  final _bib = TextEditingController();
  String _phase = 'before';
  String _raw = '';

  Future<void> _scan() async {
    await Perms.requestAll();
    final f = await ImagePicker().pickImage(source: ImageSource.camera);
    if (f == null) return;
    final (bib, raw) = await Ocr.readBib(f.path);
    setState(() {
      _raw = raw;
      if (bib != null) _bib.text = bib;
    });
    if (bib != null) await LocalDb.saveScan(bib, raw);
  }

  Future<void> _register() async {
    await Backend.register(_name.text.trim(), _bib.text.trim(), _phase);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Registered! 🎉')));
    }
  }

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
        Row(children: [
          Expanded(
              child: TextField(
                  controller: _bib,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Race number'))),
          IconButton(icon: const Icon(Icons.camera_alt), onPressed: _scan),
        ]),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'before', label: Text('Before race')),
            ButtonSegment(value: 'after', label: Text('After race')),
          ],
          selected: {_phase},
          onSelectionChanged: (s) => setState(() => _phase = s.first),
        ),
        const SizedBox(height: 12),
        FilledButton(onPressed: _register, child: const Text('Register')),
        if (_raw.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 16), child: Text('OCR text:\n$_raw')),
      ]);
}

// ───────────── Leaderboard / podium ─────────────
class BoardTab extends StatelessWidget {
  const BoardTab({super.key});
  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: Backend.leaderboard(),
        builder: (c, s) {
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final docs = s.data!.docs;
          const medals = ['🥇', '🥈', '🥉'];
          return ListView.builder(
            itemCount: docs.length,
            itemBuilder: (_, i) {
              final d = docs[i].data();
              return ListTile(
                leading: Text(i < 3 ? medals[i] : '${i + 1}', style: const TextStyle(fontSize: 28)),
                title: Text('${avatarFor('${d['bib']}')} ${d['name'] ?? '?'}  #${d['bib'] ?? '-'}'),
                subtitle: Text('${d['steps'] ?? 0} steps'),
                trailing: Text('${((d['distanceM'] ?? 0) / 1000).toStringAsFixed(2)} km'),
              );
            },
          );
        },
      );
}