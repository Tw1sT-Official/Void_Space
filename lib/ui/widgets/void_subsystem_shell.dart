import 'package:flutter/material.dart';
import '../../engine/void_state.dart';
import '../../services/transfer_service.dart';
import '../screens/customizer_screen.dart';
import '../screens/duplicate_finder_screen.dart';
import '../screens/tools_screens.dart';
import '../screens/transfer_hub_screen.dart';
import '../screens/void_downloader_screen.dart';
import '../screens/void_editor_hub.dart';
import '../screens/void_note_screen.dart';
import '../screens/void_reader_screen.dart';
import '../screens/void_sound_hub.dart';
import '../screens/void_vision_hub.dart';
import 'void_edge_handle.dart';
import 'void_sidebar.dart';

/// Marks that a subsystem screen is rendered inside an ExplorerShell tab,
/// so VoidSubsystemShell skips duplicate Drawers and Edge Handles.
class VoidTabEmbedScope extends InheritedWidget {
  const VoidTabEmbedScope({super.key, required super.child});

  static bool isEmbedded(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<VoidTabEmbedScope>() != null;
  }

  @override
  bool updateShouldNotify(covariant VoidTabEmbedScope oldWidget) => false;
}

/// Shared shell for all Void Space subsystem hub screens.
/// Provides the Left-Side Void Space Handle, Slide-Out Sidebar Drawer (allowing
/// direct jumping to any other subsystem or folder), and Right-to-Left Swipe Back.
class VoidSubsystemShell extends StatefulWidget {
  final VoidState state;
  final PreferredSizeWidget? appBar;
  final Widget body;
  final Widget? floatingActionButton;
  final VoidCallback? onSwipeBack;

  /// Registered once by ExplorerShell so any subsystem sidebar can jump anywhere.
  static TransferService? sharedTransfer;
  static void Function(String query)? sharedSearchHandler;
  static void Function(dynamic entry)? sharedOpenEntryHandler;

  const VoidSubsystemShell({
    super.key,
    required this.state,
    this.appBar,
    required this.body,
    this.floatingActionButton,
    this.onSwipeBack,
  });

  @override
  State<VoidSubsystemShell> createState() => _VoidSubsystemShellState();
}

class _VoidSubsystemShellState extends State<VoidSubsystemShell> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  void _jumpTo(Widget screen) {
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => screen));
  }

  void _goBackToExplorerWithPath(String? path) {
    widget.state.navigateTo(path);
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final accent = s.accentColor;

    if (VoidTabEmbedScope.isEmbedded(context)) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        appBar: widget.appBar,
        body: widget.body,
        floatingActionButton: widget.floatingActionButton,
      );
    }

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: const Color(0xFF08080D),
      appBar: widget.appBar,
      drawerEdgeDragWidth: 42,
      drawer: VoidSidebar(
        state: s,
        onNavigateStorage: _goBackToExplorerWithPath,
        onSearchSubmit: (q) {
          Navigator.of(context).popUntil((route) => route.isFirst);
          VoidSubsystemShell.sharedSearchHandler?.call(q);
        },
        onOpenVision: () => _jumpTo(VoidVisionHub(state: s)),
        onOpenSound: () => _jumpTo(VoidSoundHub(state: s)),
        onOpenReader: () => _jumpTo(VoidReaderHub(state: s)),
        onOpenTransfer: () {
          final t = VoidSubsystemShell.sharedTransfer;
          if (t != null) _jumpTo(TransferHubScreen(state: s, transfer: t, initialTab: 0));
        },
        onOpenEditor: () => _jumpTo(VoidEditorHub(state: s)),
        onOpenNote: () => _jumpTo(VoidNoteScreen(state: s)),
        onOpenDownloader: () => _jumpTo(VoidDownloaderScreen(state: s)),
        onOpenDuplicateFinder: () => _jumpTo(DuplicateImageFinderScreen(state: s)),
        onOpenSafeCleaner: () => _jumpTo(SafeCleanerScreen(state: s)),
        onOpenStorageAnalyzer: () => _jumpTo(
          StorageAnalyzerScreen(
            state: s,
            onOpenEntry: (e) {
              Navigator.of(context).popUntil((route) => route.isFirst);
              VoidSubsystemShell.sharedOpenEntryHandler?.call(e);
            },
          ),
        ),
        onOpenApkManager: () => _jumpTo(
          ApkManagerScreen(
            state: s,
            onSendViaRadar: (files) {
              final t = VoidSubsystemShell.sharedTransfer;
              if (t != null) _jumpTo(TransferHubScreen(state: s, transfer: t, initialTab: 0, filesToSend: files));
            },
          ),
        ),
        onOpenRecycleBin: () => _jumpTo(RecycleBinScreen(state: s)),
        onOpenThemeCustomizer: () => _jumpTo(CustomizerScreen(state: s, initialTab: 0)),
        onOpenIconsManager: () => _jumpTo(CustomizerScreen(state: s, initialTab: 1)),
        onOpenSettings: () => _jumpTo(SettingsScreen(state: s)),
      ),
      body: Stack(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragEnd: (details) {
              final v = details.primaryVelocity ?? 0;
              if (v < -420) {
                if (widget.onSwipeBack != null) {
                  widget.onSwipeBack!();
                } else if (Navigator.of(context).canPop()) {
                  Navigator.of(context).pop();
                }
              }
            },
            child: widget.body,
          ),
          VoidEdgeHandle(
            yFraction: s.edgeHandleYFraction,
            accentColor: accent,
            onYFractionChanged: s.setEdgeHandleY,
            onTap: () => _scaffoldKey.currentState?.openDrawer(),
          ),
        ],
      ),
      floatingActionButton: widget.floatingActionButton,
    );
  }
}
