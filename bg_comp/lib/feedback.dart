import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'screens.dart' show DiagonalBackground;

/// Report a bug or suggest an idea. Stored in Firestore `feedback/{id}`:
/// {uid, type, area, subject, message, rating, contactOk, contactEmail, status, createdAt,
///  device: { platform, appVersion, orientation, screen: { width, height, pixelRatio } }}   ← nested object
class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key});
  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  static const _areas = ['Pacer & race', 'Map', 'Account & login', 'Friends', 'Quiz & shop', 'Avatar editor', 'Podium', 'Other'];
  static final _emailRx = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  final _form = GlobalKey<FormState>();
  final _emailKey = GlobalKey<FormFieldState<String>>();
  final _subject = TextEditingController();
  final _message = TextEditingController();
  final _email = TextEditingController(text: FirebaseAuth.instance.currentUser?.email ?? '');
  String _type = 'bug'; // radio
  String? _area; // dropdown
  double _rating = 4; // slider
  bool _contactOk = false; // checkbox
  bool _attachDevice = true; // checkbox
  bool _busy = false;

  final _col = FirebaseFirestore.instance.collection('feedback');
  late final Stream<List<_Fb>> _mine = _col
      .where('uid', isEqualTo: FirebaseAuth.instance.currentUser!.uid)
      .snapshots()
      .map((q) {
    final l = q.docs.map((d) => _Fb(d.id, d.data())).toList();
    l.sort((a, b) => (b.at ?? DateTime.now()).compareTo(a.at ?? DateTime.now()));
    return l;
  });

  // ── validators ──
  String? _vSubject(String? v) {
    final t = (v ?? '').trim();
    if (t.length < 3) return 'Write a short title (at least 3 characters)';
    if (t.length > 60) return 'Max 60 characters';
    return null;
  }

  String? _vMessage(String? v) {
    final t = (v ?? '').trim();
    if (t.length < 10) return 'Please describe it in at least 10 characters';
    if (t.length > 500) return 'Max 500 characters';
    return null;
  }

  String? _vEmail(String? v) {
    final t = (v ?? '').trim();
    if (t.isEmpty) return _contactOk ? 'Enter an email so we can reach you' : null;
    return _emailRx.hasMatch(t) ? null : 'This email looks wrong (example: name@mail.com)';
  }

  // ── actions ──
  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final u = FirebaseAuth.instance.currentUser!;
      final mq = MediaQuery.of(context);
      final platform = Theme.of(context).platform.name;
      await _col.add({
        'uid': u.uid,
        'accountEmail': u.email,
        'contactEmail': _email.text.trim().isEmpty ? null : _email.text.trim(),
        'type': _type,
        'area': _area,
        'subject': _subject.text.trim(),
        'message': _message.text.trim(),
        'rating': _rating.round(),
        'contactOk': _contactOk,
        'status': 'new',
        'createdAt': FieldValue.serverTimestamp(),
        if (_attachDevice)
          'device': {
            'platform': platform,
            'appVersion': '1.0.0',
            'orientation': mq.orientation.name,
            'screen': {
              'width': mq.size.width.round(),
              'height': mq.size.height.round(),
              'pixelRatio': mq.devicePixelRatio,
            },
          },
      });
      _subject.clear();
      _message.clear();
      setState(() {
        _area = null;
        _rating = 4;
        _contactOk = false;
        _type = 'bug';
      });
      _form.currentState!.reset();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Thank you! Feedback sent ✅')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not send: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit(_Fb f) async {
    final c = TextEditingController(text: f.message);
    final key = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit your message'),
        content: Form(
          key: key,
          child: TextFormField(controller: c, maxLines: 4, maxLength: 500, validator: _vMessage),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
              onPressed: () {
                if (key.currentState!.validate()) Navigator.pop(ctx, true);
              },
              child: const Text('SAVE')),
        ],
      ),
    );
    if (ok == true) {
      await _col.doc(f.id).update({'message': c.text.trim(), 'updatedAt': FieldValue.serverTimestamp()});
    }
  }

  Future<void> _delete(_Fb f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this feedback?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('DELETE')),
        ],
      ),
    );
    if (ok == true) await _col.doc(f.id).delete();
  }

  // ── UI ──
  Widget _formCard() => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Form(
            key: _form,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('What is this about?', style: Theme.of(context).textTheme.titleMedium),
              RadioListTile<String>(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('🐞 Bug report'),
                value: 'bug',
                groupValue: _type,
                onChanged: (v) => setState(() => _type = v!),
              ),
              RadioListTile<String>(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('💡 Suggestion'),
                value: 'idea',
                groupValue: _type,
                onChanged: (v) => setState(() => _type = v!),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: _area,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Part of the app'),
                items: [for (final a in _areas) DropdownMenuItem(value: a, child: Text(a))],
                validator: (v) => v == null ? 'Please choose a part of the app' : null,
                onChanged: (v) => setState(() => _area = v),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _subject,
                maxLength: 60,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                decoration: const InputDecoration(labelText: 'Title', counterText: ''),
                validator: _vSubject,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _message,
                maxLines: 4,
                maxLength: 500,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                decoration: InputDecoration(
                    labelText: _type == 'bug' ? 'What went wrong? How can we repeat it?' : 'Describe your idea',
                    alignLabelWithHint: true),
                validator: _vMessage,
              ),
              const SizedBox(height: 8),
              Text('Overall, how do you like the app?  ${'⭐' * _rating.round()}'),
              Slider(
                value: _rating,
                min: 1,
                max: 5,
                divisions: 4,
                label: '${_rating.round()}',
                onChanged: (v) => setState(() => _rating = v),
              ),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('You may contact me about this'),
                value: _contactOk,
                onChanged: (v) {
                  setState(() => _contactOk = v ?? false);
                  _emailKey.currentState?.validate();
                },
              ),
              TextFormField(
                key: _emailKey,
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                decoration: const InputDecoration(labelText: 'Contact email'),
                validator: _vEmail,
              ),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Attach device info (screen size, orientation)'),
                value: _attachDevice,
                onChanged: (v) => setState(() => _attachDevice = v ?? false),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: const Icon(Icons.send),
                  onPressed: _busy ? null : _submit,
                  label: Text(_busy ? 'SENDING…' : 'SEND FEEDBACK'),
                ),
              ),
            ]),
          ),
        ),
      );

  Widget _listCard() => StreamBuilder<List<_Fb>>(
        stream: _mine,
        builder: (context, snap) {
          if (snap.hasError) return Text('Error: ${snap.error}');
          final l = snap.data ?? [];
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Your feedback (${l.length})', style: Theme.of(context).textTheme.titleLarge),
            if (l.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Nothing sent yet.')),
            for (final f in l)
              Card(
                child: ListTile(
                  leading: Text(f.type == 'bug' ? '🐞' : '💡', style: const TextStyle(fontSize: 26)),
                  title: Text(f.subject),
                  subtitle: Text('${f.area} · ${f.status}\n${f.message}', maxLines: 3, overflow: TextOverflow.ellipsis),
                  isThreeLine: true,
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(icon: const Icon(Icons.edit), tooltip: 'Edit', onPressed: () => _edit(f)),
                    IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Delete', onPressed: () => _delete(f)),
                  ]),
                ),
              ),
          ]);
        },
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('FEEDBACK',
            style: GoogleFonts.barlowCondensed(
                fontSize: 26, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, letterSpacing: 2, color: Colors.white)),
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(colors: [Color(0xFF066B4D), Color(0xFF087F5B), Color(0xFF087FA3)]),
          ),
        ),
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
      ),
      body: DiagonalBackground(
        maxWidth: 1100,
        child: LayoutBuilder(builder: (context, cons) {
          // landscape / tablet: form on the left, your messages on the right
          if (cons.maxWidth >= 800) {
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: ListView(padding: const EdgeInsets.all(16), children: [_formCard()])),
              Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(0, 16, 16, 16), children: [_listCard()])),
            ]);
          }
          return ListView(padding: const EdgeInsets.all(16), children: [
            _formCard(),
            const SizedBox(height: 16),
            _listCard(),
          ]);
        }),
      ),
    );
  }
}

class _Fb {
  final String id;
  final String type, area, subject, message, status;
  final DateTime? at;
  _Fb(this.id, Map<String, dynamic> m)
      : type = '${m['type']}',
        area = '${m['area']}',
        subject = '${m['subject']}',
        message = '${m['message']}',
        status = '${m['status'] ?? 'new'}',
        at = (m['createdAt'] as Timestamp?)?.toDate();
}