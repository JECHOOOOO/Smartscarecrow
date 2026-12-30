import 'package:flutter/foundation.dart' show kIsWeb;
import 'services/pi_wifi_open.dart'
    if (dart.library.js_interop) 'services/pi_wifi_open_web.dart' show installWifiBridge;
import 'screens/field_watch.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'widgets/huskylens_card.dart';

import 'firebase_options.dart';
import 'screens/compact_monitoring_screen.dart';
import 'screens/login_screen.dart';
import 'services/live_analysis_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  if (kIsWeb) installWifiBridge();
  liveAnalysisService.start();
  runApp(const SmartScarecrowApp(requireAuth: true));
}

class SmartScarecrowApp extends StatelessWidget {
  const SmartScarecrowApp({this.requireAuth = false, super.key});

  final bool requireAuth;

  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF147D61);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Smart Scarecrow',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: green,
          primary: green,
          surface: const Color(0xFFF7F9F5),
        ),
        scaffoldBackgroundColor: const Color(0xFFEAF7F0),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            shape: const StadiumBorder(),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            shape: const StadiumBorder(),
            side: const BorderSide(color: Color(0xFFC4E6D9)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: const BorderSide(color: Color(0xFFD0E7DE)),
          ),
        ),
        cardTheme: const CardThemeData(
          elevation: 2,
          shadowColor: Color(0x18216B53),
          color: Colors.white,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(22)),
            side: BorderSide(color: Color(0xFFE8ECE6)),
          ),
        ),
        navigationBarTheme: const NavigationBarThemeData(
          height: 72,
          backgroundColor: Colors.white,
          indicatorColor: Color(0xFFD1F0E4),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        ),
      ),
      home: requireAuth ? const _AuthGate() : const MainNavigation(),
    );
  }
}

class _AuthGate extends StatelessWidget {
  const _AuthGate();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final user = snapshot.data;
        if (user == null) {
          if (liveAnalysisService.cloudModeActive) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              liveAnalysisService.stopCloudSync();
            });
          }
          if (kIsWeb) return const FieldWatch(owner: 'guest');
          return const LoginScreen();
        }
        if (!liveAnalysisService.cloudModeActive) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            liveAnalysisService.startCloudSync();
          });
        }
        if (kIsWeb) return FieldWatch(key: ValueKey(user.uid), owner: user.uid);
        return const MainNavigation();
      },
    );
  }
}

class MainNavigation extends StatefulWidget {
  const MainNavigation({super.key});

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> {
  int currentIndex = 0;
  String? _lastPestRoutedId;

  @override
  void initState() {
    super.initState();
    final initial = liveAnalysisService.value;
    if (initial.isLive) {
      _lastPestRoutedId = initial.analysisId;
    }
    liveAnalysisService.addListener(_onAnalysisUpdate);
  }

  @override
  void dispose() {
    liveAnalysisService.removeListener(_onAnalysisUpdate);
    super.dispose();
  }

  void _onAnalysisUpdate() {
    if (!mounted) return;
    final latest = liveAnalysisService.value;
    if (latest.isLive &&
        latest.classification == 'PEST_INFESTED' &&
        latest.analysisId != _lastPestRoutedId) {
      final age = DateTime.now().difference(latest.analyzedAt).abs();
      _lastPestRoutedId = latest.analysisId;
      if (age < const Duration(minutes: 2) && currentIndex != 2) {
        setState(() => currentIndex = 2);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Pest infestation detected! Opened Treatment tab.',
            ),
          ),
        );
        return;
      }
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final screens = [
      for (var index = 0; index < 4; index++)
        CompactMonitoringScreen(tab: index),
    ];
    final pestCount = liveAnalysisService.analysisHistory
        .where((a) => a.isLive && a.classification == 'PEST_INFESTED')
        .map((a) => a.analysisId)
        .toSet()
        .length;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          IndexedStack(index: currentIndex, children: screens),
          Positioned(
            top: 88, left: 12, right: 12,
            child: SafeArea(
              bottom: false,
              child: IgnorePointer(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: HuskyLensCard(service: liveAnalysisService),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(26),
          child: NavigationBar(
            selectedIndex: currentIndex,
            onDestinationSelected: (index) =>
                setState(() => currentIndex = index),
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.space_dashboard_outlined),
                selectedIcon: Icon(Icons.space_dashboard_rounded),
                label: 'Dashboard',
              ),
              const NavigationDestination(
                icon: Icon(Icons.notifications_none_rounded),
                selectedIcon: Icon(Icons.notifications_rounded),
                label: 'Alerts',
              ),
              NavigationDestination(
                icon: Badge.count(
                  count: pestCount,
                  isLabelVisible: pestCount > 0,
                  child: const Icon(Icons.health_and_safety_outlined),
                ),
                selectedIcon: Badge.count(
                  count: pestCount,
                  isLabelVisible: pestCount > 0,
                  child: const Icon(Icons.health_and_safety),
                ),
                label: 'Treatment',
              ),
              const NavigationDestination(
                icon: Icon(Icons.history_outlined),
                selectedIcon: Icon(Icons.history_rounded),
                label: 'History',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
