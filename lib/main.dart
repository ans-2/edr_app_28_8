// lib/main.dart

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart'; // ← add this
import 'package:concreteplans/providers/chat_provider.dart';
import 'package:concreteplans/providers/auth_provider.dart';
import 'package:concreteplans/screens/auth_gate.dart';
import 'package:concreteplans/services/purchase_service.dart';
import 'package:concreteplans/ui/loading_overlay.dart';

// ↓↓↓ NEW: register MapperScreen
import 'package:concreteplans/screens/mapper_screen.dart';

import 'firebase_options.dart';

Future<void> main() async {
  // Preserve the native splash until we decide to remove it (in AuthGate).
  final widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);

  // Always show the system bars and allow content under a transparent status bar.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  // Light icons (good for your dark background).
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,           // Android
    statusBarIconBrightness: Brightness.light,    // Android icons -> light
    statusBarBrightness: Brightness.dark,         // iOS text/icons -> light
  ));

  // Initialize Firebase with platform-specific options
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  // Initialize RevenueCat once at startup (we'll logIn(uid) after auth)
  await PurchaseService.instance.init();

  runApp(const MyApp());
}

/// The root widget of the application.
class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => ChatProvider()),
        ChangeNotifierProvider(create: (_) => AuthProvider()),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false, // 👈 hides the DEBUG banner
        title: 'ChatSoftware',
        theme: ThemeData(
          brightness: Brightness.dark,
          primaryColor: const Color(0xFF1A1A1A),
          scaffoldBackgroundColor: const Color(0xFF1A1A1A),
          appBarTheme: const AppBarTheme(
            backgroundColor: Color(0xFF1A1A1A),
            foregroundColor: Colors.white,
            elevation: 0,
          ),
          textTheme: const TextTheme(
            bodyLarge: TextStyle(color: Colors.white),
            bodyMedium: TextStyle(color: Colors.white),
            titleLarge: TextStyle(color: Colors.white),
            titleMedium: TextStyle(color: Colors.white),
            labelLarge: TextStyle(color: Colors.white),
          ),
          colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.deepPurple,
            brightness: Brightness.dark,
          ).copyWith(
            secondary: Colors.blueAccent,
          ),
          useMaterial3: true,
        ),

        // NEW: register named route for the new screen
        routes: {
          MapperScreen.routeName: (_) => const MapperScreen(),
        },

        // ← global loading overlay above everything (unchanged)
        builder: (context, child) => Stack(
          children: [
            child ?? const SizedBox.shrink(),
            const LoadingOverlay(),
          ],
        ),

        home: const AuthGate(),
      ),
    );
  }
}