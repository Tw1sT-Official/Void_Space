import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'engine/void_state.dart';
import 'services/native_bridge.dart';
import 'services/transfer_service.dart';
import 'ui/screens/explorer_shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(const VoidSpaceApp());
}

class VoidSpaceApp extends StatefulWidget {
  const VoidSpaceApp({super.key});

  @override
  State<VoidSpaceApp> createState() => _VoidSpaceAppState();
}

class _VoidSpaceAppState extends State<VoidSpaceApp> {
  final VoidState _state = VoidState();
  final TransferService _transfer = TransferService();
  bool _unlocked = true;

  @override
  void initState() {
    super.initState();
    _state.addListener(_onThemeChange);
    _boot();
  }

  Future<void> _boot() async {
    await _state.init();
    await _transfer.init(_state.primaryRoot);
    if (_state.shouldPromptLockNow && mounted) {
      setState(() => _unlocked = false);
      _promptUnlock();
    }
  }

  Future<void> _promptUnlock() async {
    final ok = await NativeBridge.authenticateDevice(
      title: 'Unlock Void Space',
      subtitle: 'Authenticate with your chosen device lock method',
      lockType: _state.appLockType,
    );
    if (mounted && ok) {
      _state.markUnlockedToday();
      setState(() => _unlocked = true);
    }
  }

  @override
  void dispose() {
    _state.removeListener(_onThemeChange);
    _state.dispose();
    _transfer.dispose();
    super.dispose();
  }

  void _onThemeChange() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final accent = _state.accentColor;

    return MaterialApp(
      title: 'Void Space',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF08080C),
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.android: ZoomPageTransitionsBuilder(),
            TargetPlatform.iOS: ZoomPageTransitionsBuilder(),
            TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
          },
        ),
        colorScheme: ColorScheme.dark(
          primary: accent,
          secondary: accent,
          surface: const Color(0xFF101018),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: Colors.white,
          ),
        ),
        snackBarTheme: SnackBarThemeData(
          backgroundColor: const Color(0xFF181826),
          contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: accent.withOpacity(0.75), width: 1.2),
          ),
        ),
      ),
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 240),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: _unlocked
            ? ExplorerShell(key: const ValueKey('shell'), state: _state, transfer: _transfer)
            : Scaffold(
                key: const ValueKey('lock'),
                backgroundColor: const Color(0xFF08080C),
                body: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Image.asset('assets/app_icon.png', width: 92, height: 92),
                      const SizedBox(height: 18),
                      const Text('VOID SPACE LOCKED', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16, letterSpacing: 2)),
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        icon: const Icon(Icons.fingerprint_rounded),
                        label: const Text('UNLOCK', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.2)),
                        onPressed: _promptUnlock,
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
