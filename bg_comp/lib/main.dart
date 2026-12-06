import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import 'screens.dart';
import 'services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Needs android/app/google-services.json (see setup steps).
  await Firebase.initializeApp();
  FlutterForegroundTask
      .initCommunicationPort(); // required by flutter_foreground_task v8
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
    const green = Color(0xFF087F5B);
    const blue = Color(0xFF087FA3);
    final colorScheme = ColorScheme.fromSeed(
      seedColor: blue,
      brightness: Brightness.light,
    ).copyWith(
      primary: green,
      onPrimary: Colors.white,
      secondary: blue,
      onSecondary: Colors.white,
      surface: Colors.white,
    );

    return MaterialApp(
      title: 'Marathoner',
      theme: ThemeData(
        colorScheme: colorScheme,
        useMaterial3: true,
        // Racing type: condensed italic for big numbers, headings and buttons
        textTheme: TextTheme(
          displayLarge: GoogleFonts.barlowCondensed(
              fontSize: 76, fontWeight: FontWeight.w800, fontStyle: FontStyle.italic, letterSpacing: 1),
          headlineMedium: GoogleFonts.barlowCondensed(
              fontSize: 34, fontWeight: FontWeight.w800, fontStyle: FontStyle.italic),
          titleLarge: GoogleFonts.barlowCondensed(
              fontSize: 26, fontWeight: FontWeight.w800, fontStyle: FontStyle.italic),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size(64, 50),
            textStyle: GoogleFonts.barlowCondensed(
                fontSize: 20, fontWeight: FontWeight.w800, fontStyle: FontStyle.italic, letterSpacing: 1.6),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        scaffoldBackgroundColor: const Color(0xFFF2F8F7),
        appBarTheme: const AppBarTheme(
          backgroundColor: green,
          foregroundColor: Colors.white,
          elevation: 0,
          surfaceTintColor: Colors.transparent,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFD8E6E7)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFD8E6E7)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: green, width: 2),
          ),
        ),
        navigationBarTheme: const NavigationBarThemeData(
          backgroundColor: Color(0xFFF2F8F4),
          indicatorColor: Color(0xFFD9F0E7),
        ),
      ),
      home: StreamBuilder<User?>(
        stream: FirebaseAuth.instance.authStateChanges(),
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Scaffold(
                body: Center(child: CircularProgressIndicator()));
          }
          return snap.data == null ? const AuthScreen() : const HomeScreen();
        },
      ),
    );
  }
}