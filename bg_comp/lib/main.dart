import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:provider/provider.dart';

import 'screens.dart';
import 'services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Needs android/app/google-services.json (see setup steps).
  await Firebase.initializeApp();
  FlutterForegroundTask.initCommunicationPort(); // required by flutter_foreground_task v8
  TrackingService.initForegroundTask();
  runApp(
    ChangeNotifierProvider(
      create: (_) => TrackingService(),
      child: const MarathonApp(),
    ),
  );
}

class MarathonApp extends StatelessWidget {
  const MarathonApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Marathon Buddy',
      theme: ThemeData(colorSchemeSeed: Colors.orange, useMaterial3: true),
      home: StreamBuilder<User?>(
        stream: FirebaseAuth.instance.authStateChanges(),
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Scaffold(body: Center(child: CircularProgressIndicator()));
          }
          return snap.data == null ? const AuthScreen() : const HomeScreen();
        },
      ),
    );
  }
}