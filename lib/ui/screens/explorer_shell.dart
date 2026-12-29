import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../../engine/void_state.dart';
import '../../models/void_models.dart';
import '../../services/native_bridge.dart';
import '../../services/transfer_service.dart';
import '../dialogs/batch_rename_dialog.dart';
import '../dialogs/paste_progress_dialog.dart';
import '../dialogs/rename_dialog.dart';
import '../dialogs/custom_icon_dialog.dart';
import '../dialogs/zip_peek_dialog.dart';
import '../widgets/apk_icon_box.dart';
import '../widgets/void_background.dart';
import '../widgets/void_edge_handle.dart';
import '../widgets/void_sidebar.dart';
import '../widgets/void_subsystem_shell.dart';
import 'audio_player_screen.dart';
import 'customizer_screen.dart';
import 'duplicate_finder_screen.dart';
import 'image_viewer_screen.dart';
import 'mx_video_player_screen.dart';
import 'text_editor_screen.dart';
import 'tools_screens.dart';
import 'transfer_hub_screen.dart';
import 'void_editor_hub.dart';
import 'void_note_screen.dart';
import 'void_reader_screen.dart';
import 'void_sound_hub.dart';
import 'void_vision_hub.dart';
import '../widgets/fast_scroll.dart';

class ExplorerShell extends StatefulWidget {
  final VoidState state;
  final TransferService transfer;

  const ExplorerShell({super.key, required this.state, required this.transfer});

  @override
  State<ExplorerShell> createState() => _ExplorerShellState();
}

class _ExplorerShellState extends State<ExplorerShell> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _homeFeaturesExpanded = false;
  bool _homeToolsExpanded = false;
  bool _localSearchActive = false;
  final _localSearchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onUpdate);
    VoidSubsystemShell.sharedTransfer = widget.transfer;
    VoidSubsystemShell.sharedSearchHandler = _openSearch;
    VoidSubsystemShell.sharedOpenEntryHandler = (e) {
      if (e is FileEntry) _openEntry(e);
    };
    NativeBridge.registerCallbacks(onLaunchTarget: _handleWidgetLaunchTarget);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final initialTarget = await NativeBridge.getLaunchTarget();
      if (initialTarget != null && mounted) {
        _handleWidgetLaunchTarget(initialTarget);
      }
    });
  }

  @override
  void dispose() {
    _localSearchCtrl.dispose();
    widget.state.removeListener(_onUpdate);
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  void _handleWidgetLaunchTarget(String target) {
    if (!mounted) return;
    if (target.startsWith('open_file:')) {
      final path = target.substring('open_file:'.length).trim();
      if (path.isEmpty) return;
      try {
        final type = FileSystemEntity.typeSync(path);
        if (type == FileSystemEntityType.directory) {
          widget.state.addTab(path);
        } else if (type == FileSystemEntityType.file) {
          final entry = FileEntry.fromEntity(File(path));
          _openEntry(entry);
        } else {
          _toast('Cannot open file: ${p.basename(path)}');
        }
      } catch (_) {
        _toast('Unable to open external file');
      }
      return;
    }
    switch (target) {
      case 'vision':
        _openVision();
        break;
      case 'sound':
        _openSound();
        break;
      case 'reader':
        _openReader();
        break;
      case 'transfer':
        _openTransfer(initialTab: 0);
        break;
      case 'editor':
        _openEditorHub();
        break;
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _confirmAndDelete(List<String> paths) async {
    if (paths.isEmpty) return;
    final s = widget.state;
    bool permanent = !s.useRecycleBin;
    final label = paths.length == 1 ? '"${p.basename(paths.first)}"' : '${paths.length} selected items';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: const Color(0xFF101018),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.redAccent.withOpacity(0.6)),
          ),
          title: const Row(
            children: [
              Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
              SizedBox(width: 8),
              Text('CONFIRM DELETE', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                permanent
                    ? 'Permanently delete $label? This cannot be undone.'
                    : 'Move $label to Recycle Bin?',
                style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
              ),
              if (s.useRecycleBin) ...[
                const SizedBox(height: 12),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  activeColor: Colors.redAccent,
                  value: permanent,
                  title: const Text('Delete permanently (skip Recycle Bin)', style: TextStyle(color: Colors.white60, fontSize: 12)),
                  onChanged: (v) => setDlg(() => permanent = v ?? false),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL', style: TextStyle(color: Colors.white54))),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('DELETE', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      final msg = await s.deletePaths(paths, forcePermanent: permanent);
      _toast(msg);
    }
  }

  void _showShareChooser(List<String> filePaths) {
    final files = filePaths.where((f) => File(f).existsSync()).toList();
    if (files.isEmpty) {
      _toast('Select at least one file to share.');
      return;
    }
    final accent = widget.state.accentColor;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Row(
                children: [
                  Icon(Icons.share_rounded, color: accent, size: 20),
                  const SizedBox(width: 8),
                  Text('SHARE ${files.length} FILE(S)', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2)),
                ],
              ),
            ),
            const Divider(color: Colors.white12),
            ListTile(
              leading: const Icon(Icons.apps_rounded, color: Colors.white),
              title: const Text('Share via Android Apps', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
              subtitle: const Text('Quick Share, Bluetooth, Messenger, WhatsApp, etc.', style: TextStyle(color: Colors.white54, fontSize: 11)),
              onTap: () {
                Navigator.pop(ctx);
                widget.state.clearSelection();
                NativeBridge.shareFiles(files);
              },
            ),
            ListTile(
              leading: Icon(Icons.radar_rounded, color: accent),
              title: const Text('Void Transfer (Radar)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
              subtitle: const Text('Direct offline Wi-Fi / Hotspot transfer to Void Space', style: TextStyle(color: Colors.white54, fontSize: 11)),
              onTap: () {
                Navigator.pop(ctx);
                widget.state.clearSelection();
                _openTransfer(initialTab: 0, files: files);
              },
            ),
            ListTile(
              leading: const Icon(Icons.qr_code_2_rounded, color: Color(0xFF00E5FF)),
              title: const Text('Void Transfer (Web Share QR)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
              subtitle: const Text('Share via browser QR link — receiver needs no app', style: TextStyle(color: Colors.white54, fontSize: 11)),
              onTap: () {
                Navigator.pop(ctx);
                widget.state.clearSelection();
                _openTransfer(initialTab: 1, files: files);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showSelectionMoreSheet(List<FileEntry> selectedEntries) {
    final s = widget.state;
    final single = selectedEntries.length == 1 ? selectedEntries.first : null;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (single != null && s.activeTab.isHome) ...[
                _sheetTile(Icons.drive_file_move_outlined, single.isDirectory ? 'Open Containing Folder' : 'Open in Folder', () {
                  Navigator.pop(ctx);
                  s.addTab(p.dirname(single.path));
                }),
                if (single.isDirectory)
                  _sheetTile(Icons.open_in_new_rounded, 'Open in New Tab', () {
                    Navigator.pop(ctx);
                    s.addTab(single.path);
                  }),
              ],
              _sheetTile(Icons.folder_zip_rounded, 'Compress to ZIP', () {
                Navigator.pop(ctx);
                _runZipFlow(s.selectedPaths.toList());
              }),
              if (single != null && single.extension == 'zip')
                _sheetTile(Icons.unarchive_rounded, 'Extract ZIP Here', () async {
                  Navigator.pop(ctx);
                  s.clearSelection();
                  _toast(await s.extractZip(single.path));
                }),
              if (single != null && !single.isDirectory) ...[
                _sheetTile(Icons.open_in_new_rounded, 'Open With...', () {
                  Navigator.pop(ctx);
                  s.clearSelection();
                  NativeBridge.openWith(single.path, chooser: true);
                }),
                _sheetTile(Icons.code_rounded, 'Open as Text (Void Editor)', () {
                  Navigator.pop(ctx);
                  s.clearSelection();
                  Navigator.push(context, MaterialPageRoute(builder: (_) => TextEditorScreen(filePath: single.path, accentColor: s.accentColor, state: s)));
                }),
              ],
              if (single != null)
                _sheetTile(Icons.palette_rounded, 'Custom Icon & Color', () {
                  Navigator.pop(ctx);
                  s.clearSelection();
                  _customizeItemIcon(single);
                }),
              if (single != null && single.isDirectory)
                _sheetTile(
                  s.bookmarks.contains(single.path) ? Icons.star_rounded : Icons.star_border_rounded,
                  s.bookmarks.contains(single.path) ? 'Remove Bookmark' : 'Pin to Bookmarks',
                  () {
                    Navigator.pop(ctx);
                    s.toggleBookmark(single.path);
                    s.clearSelection();
                  },
                ),
              if (single != null)
                _sheetTile(Icons.info_outline_rounded, 'Details', () {
                  Navigator.pop(ctx);
                  _showEntryDetailsDialog(single);
                }),
            ],
          ),
        ),
      ),
    );
  }

  void _showEntryDetailsDialog(FileEntry entry) {
    final accent = widget.state.accentColor;
    final targetDir = entry.isDirectory ? entry.path : p.dirname(entry.path);
    final folderStatsFuture = entry.isDirectory ? widget.state.computeFolderStats(entry.path) : null;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101018),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: accent)),
        title: const Text('DETAILS', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Name: ${entry.name}', style: const TextStyle(color: Colors.white, fontSize: 12)),
            const SizedBox(height: 6),
            Text('Type: ${entry.isDirectory ? "Folder" : entry.extension.toUpperCase()}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            const SizedBox(height: 6),
            if (!entry.isDirectory) ...[
              Text('Size: ${formatBytes(entry.size)}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
              const SizedBox(height: 6),
            ] else ...[
              FutureBuilder<({int totalBytes, int files, int folders})>(
                future: folderStatsFuture,
                builder: (_, snap) {
                  if (!snap.hasData) {
                    return const Padding(
                      padding: EdgeInsets.only(bottom: 6),
                      child: Text('Calculating size & item count...', style: TextStyle(color: Colors.white54, fontSize: 12)),
                    );
                  }
                  final st = snap.data!;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Total Size: ${formatBytes(st.totalBytes)}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                      const SizedBox(height: 4),
                      Text('Contains: ${st.files} file(s), ${st.folders} folder(s)', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                      const SizedBox(height: 6),
                    ],
                  );
                },
              ),
            ],
            Text('Modified: ${formatDateShort(entry.modified)}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            const SizedBox(height: 10),
            const Text('Path (tap to open in new tab):', style: TextStyle(color: Colors.white54, fontSize: 11)),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.state.addTab(targetDir);
                    },
                    child: Text(
                      entry.path,
                      style: TextStyle(color: accent, fontSize: 11, decoration: TextDecoration.underline, decorationColor: accent),
                    ),
                  ),
                ),
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  icon: const Icon(Icons.copy_rounded, color: Colors.white70, size: 17),
                  tooltip: 'Copy Path',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: entry.path));
                    _toast('Path copied to clipboard');
                  },
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('CLOSE', style: TextStyle(color: accent))),
        ],
      ),
    );
  }

  // ==================== SUBSYSTEM LAUNCHERS (OPEN AS TABS!) ====================
  void _openVision() => widget.state.openFeatureTab(VoidTabKind.vision);
  void _openSound() => widget.state.openFeatureTab(VoidTabKind.sound);
  void _openReader() => widget.state.openFeatureTab(VoidTabKind.reader);
  void _openEditorHub() => widget.state.openFeatureTab(VoidTabKind.editor);
  void _openNote() => widget.state.openFeatureTab(VoidTabKind.note);
  void _openDuplicateFinder() => widget.state.openFeatureTab(VoidTabKind.duplicateFinder);

  void _openTransfer({int initialTab = 0, List<String> files = const []}) {
    widget.state.openFeatureTab(
      VoidTabKind.transfer,
      transferFiles: files,
      webShare: initialTab == 1,
    );
  }

  // ==================== OPEN ENTRY ROUTER ====================
  void _openEntry(FileEntry entry, {List<FileEntry>? siblingList}) {
    final s = widget.state;
    if (entry.isDirectory) {
      s.navigateTo(entry.path);
      return;
    }

    final list = siblingList ?? s.currentEntries;

    if (entry.extension == 'pdf') {
      final saved = s.readerLibrary[entry.path];
      final startPage = (saved?['page'] as num?)?.toInt() ?? 0;
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => VoidPdfViewerScreen(state: s, pdfPath: entry.path, initialPage: startPage)),
      );
      return;
    }

    switch (entry.category) {
      case FileCategory.video:
        final videos = list.where((e) => e.category == FileCategory.video).map((e) => e.path).toList();
        final idx = videos.indexOf(entry.path);
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => MxVideoPlayerScreen(
              state: s,
              playlist: videos.isEmpty ? [entry.path] : videos,
              initialIndex: idx < 0 ? 0 : idx,
              accentColor: s.accentColor,
            ),
          ),
        );
        break;
      case FileCategory.audio:
        final tracks = list.where((e) => e.category == FileCategory.audio).map((e) => e.path).toList();
        final idx = tracks.indexOf(entry.path);
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => AudioPlayerScreen(
              state: s,
              playlist: tracks.isEmpty ? [entry.path] : tracks,
              initialIndex: idx < 0 ? 0 : idx,
              accentColor: s.accentColor,
            ),
          ),
        );
        break;
      case FileCategory.image:
        final imgs = list.where((e) => e.category == FileCategory.image).map((e) => e.path).toList();
        final idx = imgs.indexOf(entry.path);
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ImageViewerScreen(
              imagePaths: imgs.isEmpty ? [entry.path] : imgs,
              initialIndex: idx < 0 ? 0 : idx,
              accentColor: s.accentColor,
              onSetAsBackground: (imgPath) => s.updateTheme(bgImagePath: imgPath),
            ),
          ),
        );
        break;
      case FileCategory.textCode:
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => TextEditorScreen(filePath: entry.path, accentColor: s.accentColor, state: s)),
        );
        break;
      case FileCategory.archive:
        if (entry.extension == 'zip') {
          _runExtractOrPeekZip(entry.path);
        } else {
          NativeBridge.openWith(entry.path);
        }
        break;
      case FileCategory.apk:
        NativeBridge.openWith(entry.path, chooser: false);
        break;
      default:
        NativeBridge.openWith(entry.path, chooser: true);
        break;
    }
  }

  // ==================== DIALOGS & ACTIONS ====================
  Future<void> _showCreateMenu() async {
    final s = widget.state;
    if (s.activeTab.path == null) {
      s.navigateTo(s.primaryRoot);
      return;
    }
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.create_new_folder_rounded, color: s.accentColor),
              title: const Text('New Folder', style: TextStyle(color: Colors.white)),
              onTap: () => Navigator.pop(ctx, 'folder'),
            ),
            ListTile(
              leading: Icon(Icons.note_add_rounded, color: s.accentColor),
              title: const Text('New File', style: TextStyle(color: Colors.white)),
              onTap: () => Navigator.pop(ctx, 'file'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    final ctrl = TextEditingController();
    bool openInEditor = choice == 'file';
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: const Color(0xFF101018),
          title: Text(choice == 'folder' ? 'New Folder' : 'New File', style: const TextStyle(color: Colors.white, fontSize: 15)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctrl,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: choice == 'folder' ? 'Folder name' : 'e.g. notes.txt, script.js',
                  hintStyle: const TextStyle(color: Colors.white38),
                ),
              ),
              if (choice == 'file')
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  activeColor: s.accentColor,
                  value: openInEditor,
                  title: const Text('Open in Void Editor', style: TextStyle(color: Colors.white70, fontSize: 12)),
                  onChanged: (v) => setDlg(() => openInEditor = v ?? false),
                ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: s.accentColor, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: const Text('CREATE', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    final dirPath = s.activeTab.path!;
    final msg = choice == 'folder' ? await s.createFolder(name) : await s.createFile(name);
    _toast(msg);
    if (choice == 'file' && openInEditor && mounted) {
      final createdPath = p.join(dirPath, name.trim());
      if (File(createdPath).existsSync()) {
        Navigator.push(context, MaterialPageRoute(builder: (_) => TextEditorScreen(filePath: createdPath, accentColor: s.accentColor, state: s)));
      }
    }
  }

  Future<void> _runRenameFlow(List<FileEntry> targets) async {
    final s = widget.state;
    if (targets.isEmpty) return;
    if (targets.length == 1) {
      final newName = await showRenameDialog(
        context,
        originalName: targets.first.name,
        isDirectory: targets.first.isDirectory,
        accentColor: s.accentColor,
      );
      if (newName != null && newName.trim().isNotEmpty) {
        _toast(await s.renameSingle(targets.first.path, newName));
      }
      return;
    }

    final pairs = await showDialog<List<PathPair>>(
      context: context,
      builder: (_) => BatchRenameDialog(entries: targets, accentColor: s.accentColor),
    );
    if (pairs != null && pairs.isNotEmpty) {
      _toast(await s.applyBatchRename(pairs));
    }
  }

  Future<void> _runZipFlow(List<String> paths) async {
    final s = widget.state;
    final ctrl = TextEditingController(
      text: paths.length == 1 ? '${p.basenameWithoutExtension(paths.first)}.zip' : 'archive.zip',
    );
    final pwdCtrl = TextEditingController();
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101018),
        title: const Text('Compress to ZIP', style: TextStyle(color: Colors.white, fontSize: 15)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: ctrl, autofocus: true, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Archive Name')),
            const SizedBox(height: 8),
            TextField(
              controller: pwdCtrl,
              obscureText: true,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(hintText: 'Password (optional — leave blank for none)', hintStyle: TextStyle(color: Colors.white38, fontSize: 12)),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: s.accentColor, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('ZIP', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (res == true && ctrl.text.trim().isNotEmpty) {
      _toast(await s.compressToZip(paths, ctrl.text.trim(), password: pwdCtrl.text.trim()));
    }
  }

  Future<void> _runExtractOrPeekZip(String zipPath) async {
    final s = widget.state;
    final encrypted = s.isZipEncrypted(zipPath);
    String? password;
    if (encrypted) {
      final pwdCtrl = TextEditingController();
      password = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF101018),
          title: const Text('Password Protected ZIP', style: TextStyle(color: Colors.white, fontSize: 15)),
          content: TextField(
            controller: pwdCtrl,
            autofocus: true,
            obscureText: true,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(hintText: 'Enter ZIP password', hintStyle: TextStyle(color: Colors.white38)),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: s.accentColor, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, pwdCtrl.text),
              child: const Text('UNLOCK', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
      if (password == null) return;
    }
    try {
      final files = s.peekZip(zipPath, password: password);
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (_) => ZipPeekDialog(
          zipPath: zipPath,
          files: files,
          accentColor: s.accentColor,
          onExtract: () async => _toast(await s.extractZip(zipPath, password: password, intoSubfolder: true)),
        ),
      );
    } catch (_) {
      _toast('Wrong password or unreadable ZIP.');
    }
  }

  Future<void> _customizeItemIcon(FileEntry entry) async {
    final s = widget.state;
    final res = await showDialog<dynamic>(
      context: context,
      builder: (_) => CustomIconDialog(
        title: entry.isDirectory ? 'Folder Icon: ${entry.name}' : 'Icon for .${entry.extension} files',
        initialStyle: entry.isDirectory ? s.customFolderIcons[entry.path] : s.customExtIcons[entry.extension],
        accentColor: s.accentColor,
      ),
    );
    if (res == 'RESET') {
      if (entry.isDirectory) {
        s.setCustomFolderIcon(entry.path, null);
      } else {
        s.setCustomExtIcon(entry.extension, null);
      }
    } else if (res is CustomIconStyle) {
      if (entry.isDirectory) {
        s.setCustomFolderIcon(entry.path, res);
      } else {
        s.setCustomExtIcon(entry.extension, res);
      }
    }
  }

  void _showItemSheet(FileEntry entry) {
    final s = widget.state;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(
                  children: [
                    _buildEntryIcon(entry, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(entry.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14), overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ),
              ),
              const Divider(color: Colors.white12),
              _sheetTile(Icons.drive_file_move_outlined, entry.isDirectory ? 'Open Containing Folder' : 'Open in Folder', () {
                Navigator.pop(ctx);
                s.addTab(p.dirname(entry.path));
              }),
              if (!entry.isDirectory) ...[
                _sheetTile(Icons.open_in_new_rounded, 'Open With...', () {
                  Navigator.pop(ctx);
                  NativeBridge.openWith(entry.path, chooser: true);
                }),
                _sheetTile(Icons.code_rounded, 'Open in Void Editor', () {
                  Navigator.pop(ctx);
                  Navigator.push(context, MaterialPageRoute(builder: (_) => TextEditorScreen(filePath: entry.path, accentColor: s.accentColor, state: s)));
                }),
              ],
              _sheetTile(Icons.palette_rounded, 'Custom Icon & Color', () {
                Navigator.pop(ctx);
                _customizeItemIcon(entry);
              }),
              _sheetTile(Icons.drive_file_rename_outline, 'Rename', () {
                Navigator.pop(ctx);
                _runRenameFlow([entry]);
              }),
              _sheetTile(Icons.folder_zip_rounded, 'Compress to ZIP', () {
                Navigator.pop(ctx);
                _runZipFlow([entry.path]);
              }),
              if (!entry.isDirectory)
                _sheetTile(Icons.share_rounded, 'Share...', () {
                  Navigator.pop(ctx);
                  _showShareChooser([entry.path]);
                }),
              if (entry.isDirectory) ...[
                _sheetTile(Icons.open_in_new_rounded, 'Open in New Tab', () {
                  Navigator.pop(ctx);
                  s.addTab(entry.path);
                }),
                _sheetTile(
                  s.bookmarks.contains(entry.path) ? Icons.star_rounded : Icons.star_border_rounded,
                  s.bookmarks.contains(entry.path) ? 'Remove Bookmark' : 'Pin to Bookmarks',
                  () {
                    Navigator.pop(ctx);
                    s.toggleBookmark(entry.path);
                  },
                ),
              ],
              _sheetTile(Icons.info_outline_rounded, 'Details', () {
                Navigator.pop(ctx);
                _showEntryDetailsDialog(entry);
              }),
              _sheetTile(Icons.delete_outline_rounded, 'Delete', () {
                Navigator.pop(ctx);
                _confirmAndDelete([entry.path]);
              }, color: Colors.redAccent),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sheetTile(IconData icon, String title, VoidCallback onTap, {Color? color}) => ListTile(
        dense: true,
        leading: Icon(icon, color: color ?? Colors.white70, size: 20),
        title: Text(title, style: TextStyle(color: color ?? Colors.white, fontSize: 13)),
        onTap: onTap,
      );

  void _openCategory(String title, FileCategory cat) {
    widget.state.openCategoryTab(title, cat);
  }

  void _openSearch(String query, {String? rootPath}) {
    final label = rootPath != null ? 'IN ${p.basename(rootPath).toUpperCase()}: $query' : 'SEARCH: $query';
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => FileCollectionScreen(
          state: widget.state,
          title: label,
          showTypeFilters: true,
          loader: () => widget.state.searchFiles(query, rootPath: rootPath ?? widget.state.primaryRoot),
          onOpenEntry: (entry, all) {
            if (entry.isDirectory) {
              Navigator.pop(context);
              widget.state.addTab(entry.path);
            } else {
              _openEntry(entry, siblingList: all);
            }
          },
        ),
      ),
    );
  }

  void _showPasteProgress(VoidState s, Color accent) {
    final job = s.pasteJob;
    if (job == null) return;
    showDialog<void>(context: context, builder: (_) => PasteProgressDialog(job: job, accentColor: accent));
  }

  Future<void> _onClipboardFabTap(VoidState s, Color accent) async {
    if (s.pasteJob != null) {
      _showPasteProgress(s, accent);
      return;
    }
    final count = s.clipboardPaths.length;
    final opLabel = s.clipboardIsCut ? 'Move' : 'Copy';
    final dest = s.activeTab.path;

    // On Home screen, act as an informative indicator with Preview & Clear
    if (dest == null) {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF101018),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: accent.withOpacity(0.6))),
          title: Text('CLIPBOARD ($opLabel • $count)', style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Open any folder in File Manager and tap this button to paste:', style: TextStyle(color: Colors.white70, fontSize: 12)),
              const SizedBox(height: 8),
              ...s.clipboardPaths.take(6).map((f) => Text('• ${p.basename(f)}', style: const TextStyle(color: Colors.white60, fontSize: 11), overflow: TextOverflow.ellipsis)),
              if (count > 6) Text('...and ${count - 6} more', style: const TextStyle(color: Colors.white38, fontSize: 11)),
            ],
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    // Inside a folder: ask confirmation (and conflict resolution if any filename already exists!)
    final conflicts = s.getClipboardConflicts();
    String conflictMode = 'rename';

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: const Color(0xFF101018),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: accent.withOpacity(0.6))),
          title: Text('CONFIRM ${opLabel.toUpperCase()}', style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$opLabel $count item(s) into "${p.basename(dest) == "0" ? "Internal" : p.basename(dest)}"?', style: const TextStyle(color: Colors.white70, fontSize: 13)),
              if (conflicts.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('${conflicts.length} item(s) already exist here:', style: const TextStyle(color: Colors.amberAccent, fontSize: 12, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                RadioListTile<String>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  activeColor: accent,
                  value: 'overwrite',
                  groupValue: conflictMode,
                  title: const Text('Overwrite existing', style: TextStyle(color: Colors.white, fontSize: 12)),
                  onChanged: (v) => setDlg(() => conflictMode = v!),
                ),
                RadioListTile<String>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  activeColor: accent,
                  value: 'rename',
                  groupValue: conflictMode,
                  title: const Text('Keep both (auto-rename)', style: TextStyle(color: Colors.white, fontSize: 12)),
                  onChanged: (v) => setDlg(() => conflictMode = v!),
                ),
                RadioListTile<String>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  activeColor: accent,
                  value: 'skip',
                  groupValue: conflictMode,
                  title: const Text('Skip conflicting', style: TextStyle(color: Colors.white, fontSize: 12)),
                  onChanged: (v) => setDlg(() => conflictMode = v!),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, 'cancel'), child: const Text('CANCEL', style: TextStyle(color: Colors.white54))),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, 'paste'),
              child: Text(opLabel.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );

    if (action == 'paste') {
      final result = s.pasteClipboard(conflictMode: conflictMode);
      if (!mounted) return;
      _showPasteProgress(s, accent);
      final message = await result;
      if (mounted) _toast(message);
    }
  }

  // ==================== BUILD ====================
  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final accent = s.accentColor;
    final isSelecting = s.selectedPaths.isNotEmpty;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
          Navigator.pop(context);
          return;
        }
        s.goBackInTab();
      },
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: const Color(0xFF08080C),
        drawerEdgeDragWidth: 42,
        drawer: VoidSidebar(
          state: s,
          onSearchSubmit: _openSearch,
          onOpenVision: _openVision,
          onOpenSound: _openSound,
          onOpenReader: _openReader,
          onOpenTransfer: () => _openTransfer(initialTab: 0),
          onOpenEditor: _openEditorHub,
          onOpenNote: _openNote,
          onOpenDuplicateFinder: _openDuplicateFinder,
          onOpenStorageAnalyzer: () => s.openFeatureTab(VoidTabKind.storageAnalyzer),
          onOpenSafeCleaner: () => s.openFeatureTab(VoidTabKind.safeCleaner),
          onOpenApkManager: () => s.openFeatureTab(VoidTabKind.apkManager),
          onOpenRecycleBin: () => s.openFeatureTab(VoidTabKind.recycleBin),
          onOpenThemeCustomizer: () => s.openFeatureTab(VoidTabKind.themeCustomizer),
          onOpenIconsManager: () => s.openFeatureTab(VoidTabKind.iconsManager),
          onOpenSettings: () => s.openFeatureTab(VoidTabKind.settings),
        ),
        body: VoidBackground(
          state: s,
          child: Stack(
            children: [
              SafeArea(
                child: Column(
                  children: [
                    // 1. TOP TAB STRIP WITH PERMANENT ICON-ONLY HOME BUTTON ON LEFT + TAB PINNING
                    _buildTopTabStrip(s, accent),

                    // 2. IF FOLDER TAB: PATH/SELECTION BAR + WORKSPACE; ELSE: EMBEDDED FEATURE/TOOL TAB
                    if (s.activeTab.isFolder) ...[
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        switchInCurve: Curves.easeOutCubic,
                        child: isSelecting
                            ? KeyedSubtree(key: const ValueKey('sel_hdr'), child: _buildSelectionHeaderBar(s, accent))
                            : KeyedSubtree(key: const ValueKey('path_hdr'), child: _buildPathAndMenuBar(s, accent)),
                      ),
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onHorizontalDragEnd: (details) {
                            final v = details.primaryVelocity ?? 0;
                            if (v < -380 && s.hasStoragePermission) {
                              if (s.activeTab.path == null) {
                                s.navigateTo(s.primaryRoot);
                              } else {
                                s.goBackInTab();
                              }
                            }
                          },
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 200),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, anim) => FadeTransition(
                              opacity: anim,
                              child: SlideTransition(
                                position: Tween<Offset>(begin: const Offset(0.03, 0), end: Offset.zero).animate(anim),
                                child: child,
                              ),
                            ),
                            child: !s.initialized
                                ? const SizedBox.shrink(key: ValueKey('boot_wait'))
                                : (!s.hasStoragePermission
                                    ? KeyedSubtree(key: const ValueKey('perm_gate'), child: _buildPermissionGate(s, accent))
                                    : (s.activeTab.path == null
                                        ? KeyedSubtree(key: const ValueKey('home_dash'), child: _buildHomeDashboard(s, accent))
                                        : KeyedSubtree(
                                            key: ValueKey('dir_${s.activeTab.id}_${s.activeTab.path}_${s.viewMode.name}'),
                                            child: _buildFolderWorkspace(s, accent),
                                          ))),
                          ),
                        ),
                      ),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        child: isSelecting ? _buildSelectionBar(s, accent) : const SizedBox.shrink(),
                      ),
                    ] else
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onHorizontalDragEnd: (details) {
                            final v = details.primaryVelocity ?? 0;
                            if (v < -380 && s.activeTab.kind != VoidTabKind.vision) {
                              s.closeTab(s.activeTabIndex);
                            }
                          },
                          child: VoidTabEmbedScope(
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 210),
                              switchInCurve: Curves.easeOutCubic,
                              switchOutCurve: Curves.easeInCubic,
                              transitionBuilder: (child, anim) => FadeTransition(
                                opacity: anim,
                                child: SlideTransition(
                                  position: Tween<Offset>(begin: const Offset(0.035, 0), end: Offset.zero).animate(anim),
                                  child: child,
                                ),
                              ),
                              child: KeyedSubtree(
                                key: ValueKey('${s.activeTab.id}_${s.activeTab.kind.name}_${s.activeTab.category?.name ?? ""}'),
                                child: _buildEmbeddedFeatureTab(s),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              VoidEdgeHandle(
                yFraction: s.edgeHandleYFraction,
                accentColor: accent,
                onYFractionChanged: s.setEdgeHandleY,
                onTap: () => _scaffoldKey.currentState?.openDrawer(),
              ),
            ],
          ),
        ),
        floatingActionButton: (s.activeTab.isFolder && !isSelecting && s.hasStoragePermission)
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (s.clipboardPaths.isNotEmpty || s.pasteJob != null) ...[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (s.pasteJob == null) FloatingActionButton.small(
                          heroTag: 'clipboard_discard_fab',
                          tooltip: 'Discard selection',
                          backgroundColor: const Color(0xFF14141F),
                          foregroundColor: Colors.white70,
                          onPressed: () {
                            s.clearClipboard();
                            _toast('Selection discarded.');
                          },
                          child: const Icon(Icons.close_rounded, size: 20),
                        ),
                        const SizedBox(width: 8),
                        FloatingActionButton.extended(
                          heroTag: 'clipboard_fab',
                          backgroundColor: const Color(0xFF14141F),
                          foregroundColor: accent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(color: accent, width: 1.5),
                          ),
                          onPressed: () => _onClipboardFabTap(s, accent),
                          icon: Icon(s.clipboardIsCut ? Icons.content_cut_rounded : Icons.content_paste_rounded, size: 19),
                          label: s.pasteJob == null
                              ? Text(
                                  '${s.clipboardIsCut ? "MOVE" : "COPY"} (${s.clipboardPaths.length})',
                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 11),
                                )
                              : ListenableBuilder(
                                  listenable: s.pasteJob!,
                                  builder: (_, __) {
                                    final job = s.pasteJob;
                                    final percent = job?.fraction;
                                    return Text(
                                      '${job?.isCut == true ? "MOVING" : "COPYING"} ${percent == null ? "" : "${(percent * 100).floor()}%"}',
                                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 11),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (s.activeTab.path != null)
                    FloatingActionButton(
                      heroTag: 'create_fab',
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                      mini: true,
                      onPressed: _showCreateMenu,
                      child: const Icon(Icons.add_rounded, size: 24),
                    ),
                ],
              )
            : null,
      ),
    );
  }

  Widget _buildEmbeddedFeatureTab(VoidState s) {
    switch (s.activeTab.kind) {
      case VoidTabKind.category:
        final cat = s.activeTab.category ?? FileCategory.image;
        return FileCollectionScreen(
          state: s,
          title: (s.activeTab.customTitle ?? 'CATEGORY').toUpperCase(),
          loader: () => s.scanCategory(cat),
          onOpenEntry: (entry, all) => _openEntry(entry, siblingList: all),
        );
      case VoidTabKind.vision:
        return VoidVisionHub(state: s);
      case VoidTabKind.sound:
        return VoidSoundHub(state: s);
      case VoidTabKind.reader:
        return VoidReaderHub(state: s);
      case VoidTabKind.transfer:
        return TransferHubScreen(state: s, transfer: widget.transfer);
      case VoidTabKind.editor:
        return VoidEditorHub(state: s);
      case VoidTabKind.note:
        return VoidNoteScreen(state: s);
      case VoidTabKind.duplicateFinder:
        return DuplicateImageFinderScreen(state: s);
      case VoidTabKind.storageAnalyzer:
        return StorageAnalyzerScreen(state: s, onOpenEntry: (e) => _openEntry(e));
      case VoidTabKind.safeCleaner:
        return SafeCleanerScreen(state: s);
      case VoidTabKind.apkManager:
        return ApkManagerScreen(state: s, onSendViaRadar: (p) => _openTransfer(initialTab: 0, files: p));
      case VoidTabKind.recycleBin:
        return RecycleBinScreen(state: s);
      case VoidTabKind.themeCustomizer:
        return CustomizerScreen(state: s, initialTab: 0);
      case VoidTabKind.iconsManager:
        return CustomizerScreen(state: s, initialTab: 1);
      case VoidTabKind.settings:
        return SettingsScreen(state: s);
      case VoidTabKind.folder:
        return _buildHomeDashboard(s, s.accentColor);
    }
  }

  void _showTabHoldMenu(VoidState s, int idx) {
    if (idx < 0 || idx >= s.tabs.length) return;
    final tab = s.tabs[idx];
    final accent = s.accentColor;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Row(
                children: [
                  Icon(Icons.tab_rounded, color: accent, size: 19),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'TAB: ${tab.title}',
                      style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.1),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white12),
            ListTile(
              dense: true,
              leading: Icon(tab.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined, color: accent),
              title: Text(tab.pinned ? 'Unpin Tab' : 'Pin Tab', style: const TextStyle(color: Colors.white, fontSize: 13)),
              onTap: () {
                Navigator.pop(ctx);
                s.togglePinTab(idx);
                _toast(tab.pinned ? 'Pinned "${tab.title}" tab' : 'Unpinned "${tab.title}" tab');
              },
            ),
            ListTile(
              dense: true,
              enabled: idx > 0,
              leading: Icon(Icons.arrow_back_rounded, color: idx > 0 ? Colors.white70 : Colors.white24),
              title: Text('Move Left', style: TextStyle(color: idx > 0 ? Colors.white : Colors.white30, fontSize: 13)),
              onTap: idx > 0
                  ? () {
                      Navigator.pop(ctx);
                      s.moveTab(idx, -1);
                    }
                  : null,
            ),
            ListTile(
              dense: true,
              enabled: idx < s.tabs.length - 1,
              leading: Icon(Icons.arrow_forward_rounded, color: idx < s.tabs.length - 1 ? Colors.white70 : Colors.white24),
              title: Text('Move Right', style: TextStyle(color: idx < s.tabs.length - 1 ? Colors.white : Colors.white30, fontSize: 13)),
              onTap: idx < s.tabs.length - 1
                  ? () {
                      Navigator.pop(ctx);
                      s.moveTab(idx, 1);
                    }
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  void _showTabHistorySheet(VoidState s, Color accent) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: 380,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
                child: Row(
                  children: [
                    Icon(Icons.history_rounded, color: accent, size: 20),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('TAB HISTORY', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2)),
                    ),
                    if (s.closedTabHistory.isNotEmpty)
                      TextButton(
                        onPressed: () {
                          s.clearClosedTabHistory();
                          Navigator.pop(ctx);
                        },
                        child: const Text('CLEAR', style: TextStyle(color: Colors.redAccent, fontSize: 11)),
                      ),
                  ],
                ),
              ),
              const Divider(color: Colors.white12),
              Expanded(
                child: s.closedTabHistory.isEmpty
                    ? const Center(child: Text('No recently closed tabs.', style: TextStyle(color: Colors.white38, fontSize: 12)))
                    : ListView.separated(
                        itemCount: s.closedTabHistory.length,
                        separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
                        itemBuilder: (_, i) {
                          final t = s.closedTabHistory[i];
                          return ListTile(
                            dense: true,
                            leading: Icon(t.isFolder ? Icons.folder_rounded : Icons.apps_rounded, color: accent, size: 19),
                            title: Text(t.title, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                            subtitle: t.path != null
                                ? Text(t.path!, style: const TextStyle(color: Colors.white38, fontSize: 10), overflow: TextOverflow.ellipsis)
                                : const Text('Feature / Tool Tab', style: TextStyle(color: Colors.white38, fontSize: 10)),
                            trailing: const Icon(Icons.restore_rounded, color: Colors.white54, size: 18),
                            onTap: () {
                              Navigator.pop(ctx);
                              s.reopenClosedTab(i);
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopTabStrip(VoidState s, Color accent) {
    final onHome = s.activeTab.isHome;
    return Container(
      height: 38,
      color: const Color(0xFF0A0A10).withOpacity(0.90),
      child: Row(
        children: [
          // Permanent Icon-Only Home Button at top-left
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
            icon: Icon(Icons.home_rounded, color: onHome ? accent : Colors.white70, size: 20),
            tooltip: 'Home',
            onPressed: () => s.navigateTo(null),
          ),
          Expanded(
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(top: 4),
              itemCount: s.tabs.length,
              itemBuilder: (_, idx) {
                final tab = s.tabs[idx];
                final active = idx == s.activeTabIndex;
                return GestureDetector(
                  onTap: () => s.switchTab(idx),
                  onLongPress: () => _showTabHoldMenu(s, idx),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    margin: const EdgeInsets.only(right: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: active ? const Color(0xFF181824) : const Color(0xFF0F0F16),
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                      border: Border.all(
                        color: active ? accent.withOpacity(0.85) : (tab.pinned ? accent.withOpacity(0.35) : Colors.white10),
                        width: active ? 1.5 : 1.0,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (tab.pinned) ...[
                          Icon(Icons.push_pin_rounded, color: accent, size: 12),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          tab.title,
                          style: TextStyle(
                            color: active ? accent : Colors.white54,
                            fontSize: 11,
                            fontWeight: active ? FontWeight.w800 : FontWeight.normal,
                          ),
                        ),
                        if (!tab.pinned && (s.tabs.length > 1 || !tab.isFolder || tab.path != null)) ...[
                          const SizedBox(width: 8),
                          GestureDetector(
                            onTap: () => s.closeTab(idx),
                            child: const Icon(Icons.close, color: Colors.white54, size: 14),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            icon: Icon(Icons.add_rounded, color: accent, size: 18),
            tooltip: 'New Tab',
            onPressed: () => s.addTab(null),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectionHeaderBar(VoidState s, Color accent) {
    final allSelected = s.visibleEntries.isNotEmpty && s.selectedPaths.length == s.visibleEntries.length;
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: accent.withOpacity(0.18),
        border: Border(bottom: BorderSide(color: accent.withOpacity(0.5))),
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.close_rounded, color: Colors.white, size: 20),
            onPressed: s.clearSelection,
          ),
          Expanded(
            child: Text(
              '${s.selectedPaths.length} selected',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 13),
            ),
          ),
          TextButton.icon(
            onPressed: () => allSelected ? s.clearSelection() : s.selectAll(),
            icon: Icon(allSelected ? Icons.deselect_rounded : Icons.select_all_rounded, color: accent, size: 18),
            label: Text(
              allSelected ? 'DESELECT ALL' : 'SELECT ALL',
              style: TextStyle(color: accent, fontWeight: FontWeight.bold, fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPathAndMenuBar(VoidState s, Color accent) {
    final path = s.activeTab.path;
    if (_localSearchActive && path != null) {
      return Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF14141F),
          border: Border(bottom: BorderSide(color: accent.withOpacity(0.5))),
        ),
        child: Row(
          children: [
            Icon(Icons.search_rounded, color: accent, size: 19),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _localSearchCtrl,
                autofocus: true,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search inside "${p.basename(path) == "0" ? "Internal" : p.basename(path)}"...',
                  hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
                  border: InputBorder.none,
                  isDense: true,
                ),
                onSubmitted: (q) {
                  if (q.trim().isEmpty) return;
                  setState(() => _localSearchActive = false);
                  _openSearch(q.trim(), rootPath: path);
                  _localSearchCtrl.clear();
                },
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded, color: Colors.white54, size: 19),
              onPressed: () => setState(() {
                _localSearchActive = false;
                _localSearchCtrl.clear();
              }),
            ),
          ],
        ),
      );
    }
    return Container(
      height: 40,
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF12121B).withOpacity(0.86),
        border: const Border(bottom: BorderSide(color: Colors.white10)),
      ),
      child: Row(
        children: [
          if (path != null)
            GestureDetector(
              onTap: () => s.goBackInTab(),
              child: const Padding(
                padding: EdgeInsets.only(right: 8),
                child: Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white70, size: 15),
              ),
            ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPress: path == null
                  ? null
                  : () {
                      Clipboard.setData(ClipboardData(text: path));
                      _toast('Copied path: $path');
                    },
              child: Align(
                alignment: Alignment.centerLeft,
                child: path == null
                    ? Text(
                        'VOID SPACE',
                        style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.8),
                      )
                    : _buildBreadcrumbsLeft(path, s, accent),
              ),
            ),
          ),
          if (path != null)
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              icon: Icon(Icons.search_rounded, color: accent, size: 19),
              tooltip: 'Search inside this folder',
              onPressed: () => setState(() => _localSearchActive = true),
            ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, color: Colors.white70, size: 20),
            color: const Color(0xFF14141F),
            onSelected: (val) async {
              switch (val) {
                case 'undo':
                  _toast(await s.undo());
                  break;
                case 'redo':
                  _toast(await s.redo());
                  break;
                case 'view_list':
                  s.setViewMode(ViewMode.list);
                  break;
                case 'view_compact':
                  s.setViewMode(ViewMode.compact);
                  break;
                case 'view_grid2':
                  s.setViewMode(ViewMode.grid, columns: 2);
                  break;
                case 'view_grid3':
                  s.setViewMode(ViewMode.grid, columns: 3);
                  break;
                case 'view_grid4':
                  s.setViewMode(ViewMode.grid, columns: 4);
                  break;
                case 'sort_name':
                  s.setSort(SortField.name);
                  break;
                case 'sort_date':
                  s.setSort(SortField.date);
                  break;
                case 'sort_size':
                  s.setSort(SortField.size);
                  break;
                case 'sort_type':
                  s.setSort(SortField.type);
                  break;
                case 'folders_first':
                  s.toggleFoldersFirst();
                  break;
                case 'select_all':
                  s.selectAll();
                  break;
                case 'hidden':
                  s.toggleHiddenFiles();
                  break;
                case 'bookmark':
                  if (path != null) {
                    s.toggleBookmark(path);
                    _toast(s.bookmarks.contains(path) ? 'Pinned to Bookmarks' : 'Removed from Bookmarks');
                  }
                  break;
                case 'refresh':
                  s.refreshCurrentTab();
                  s.refreshRecentItems();
                  break;
                case 'restore_tab':
                  if (!s.restoreLastClosedTab()) {
                    _toast('No recently closed tab to restore.');
                  }
                  break;
                case 'tab_history':
                  _showTabHistorySheet(s, accent);
                  break;
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'restore_tab',
                enabled: s.closedTabHistory.isNotEmpty,
                child: Row(
                  children: [
                    Icon(Icons.restore_rounded, color: s.closedTabHistory.isNotEmpty ? accent : Colors.white24, size: 18),
                    const SizedBox(width: 10),
                    Text(
                      'Restore Last Closed Tab',
                      style: TextStyle(color: s.closedTabHistory.isNotEmpty ? Colors.white : Colors.white38, fontSize: 13),
                    ),
                  ],
                ),
              ),
              _menuRow('tab_history', Icons.history_rounded, 'Tab History (${s.closedTabHistory.length})', false, accent),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: 'undo',
                enabled: s.canUndo,
                child: Row(
                  children: [
                    Icon(Icons.undo_rounded, color: s.canUndo ? accent : Colors.white24, size: 18),
                    const SizedBox(width: 8),
                    Text(s.canUndo ? 'Undo (${s.nextUndoLabel})' : 'Undo', style: TextStyle(color: s.canUndo ? Colors.white : Colors.white38, fontSize: 13)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'redo',
                enabled: s.canRedo,
                child: Row(
                  children: [
                    Icon(Icons.redo_rounded, color: s.canRedo ? accent : Colors.white24, size: 18),
                    const SizedBox(width: 8),
                    Text(s.canRedo ? 'Redo (${s.nextRedoLabel})' : 'Redo', style: TextStyle(color: s.canRedo ? Colors.white : Colors.white38, fontSize: 13)),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              _menuRow('view_list', Icons.view_list_rounded, 'Detailed List', s.viewMode == ViewMode.list, accent),
              _menuRow('view_compact', Icons.dehaze_rounded, 'Compact List', s.viewMode == ViewMode.compact, accent),
              _menuRow('view_grid2', Icons.grid_view_rounded, 'Large Grid (2)', s.viewMode == ViewMode.grid && s.gridColumns == 2, accent),
              _menuRow('view_grid3', Icons.apps_rounded, 'Grid (3)', s.viewMode == ViewMode.grid && s.gridColumns == 3, accent),
              _menuRow('view_grid4', Icons.view_comfy_rounded, 'Compact Grid (4)', s.viewMode == ViewMode.grid && s.gridColumns == 4, accent),
              const PopupMenuDivider(),
              _menuRow('sort_name', Icons.sort_by_alpha_rounded, 'Sort: Name ${s.sortField == SortField.name ? (s.sortAscending ? "↑" : "↓") : ""}', s.sortField == SortField.name, accent),
              _menuRow('sort_date', Icons.schedule_rounded, 'Sort: Date ${s.sortField == SortField.date ? (s.sortAscending ? "↑" : "↓") : ""}', s.sortField == SortField.date, accent),
              _menuRow('sort_size', Icons.data_usage_rounded, 'Sort: Size ${s.sortField == SortField.size ? (s.sortAscending ? "↑" : "↓") : ""}', s.sortField == SortField.size, accent),
              _menuRow('sort_type', Icons.category_rounded, 'Sort: Type ${s.sortField == SortField.type ? (s.sortAscending ? "↑" : "↓") : ""}', s.sortField == SortField.type, accent),
              _menuRow('folders_first', Icons.folder_rounded, 'Folders First', s.foldersFirst, accent),
              const PopupMenuDivider(),
              if (path != null) _menuRow('select_all', Icons.select_all_rounded, 'Select All', false, accent),
              _menuRow('hidden', s.showHiddenFiles ? Icons.visibility_off_rounded : Icons.visibility_rounded, '${s.showHiddenFiles ? "Hide" : "Show"} Hidden Files', s.showHiddenFiles, accent),
              if (path != null)
                _menuRow(
                  'bookmark',
                  s.bookmarks.contains(path) ? Icons.star_rounded : Icons.star_border_rounded,
                  s.bookmarks.contains(path) ? 'Unpin Bookmark' : 'Pin to Bookmarks',
                  s.bookmarks.contains(path),
                  accent,
                ),
              _menuRow('refresh', Icons.refresh_rounded, 'Refresh', false, accent),
            ],
          ),
        ],
      ),
    );
  }

  PopupMenuItem<String> _menuRow(String value, IconData icon, String label, bool active, Color accent) {
    return PopupMenuItem(
      value: value,
      child: Row(
        children: [
          Icon(icon, color: active ? accent : Colors.white70, size: 18),
          const SizedBox(width: 10),
          Expanded(child: Text(label, style: TextStyle(color: active ? accent : Colors.white, fontSize: 13, fontWeight: active ? FontWeight.bold : FontWeight.normal))),
          if (active) Icon(Icons.check_rounded, color: accent, size: 16),
        ],
      ),
    );
  }

  // Strictly Left-Aligned Directory Address starting cleanly at "Internal" (no /storage/emulated!)
  Widget _buildBreadcrumbsLeft(String path, VoidState s, Color accent) {
    final root = s.primaryRoot;
    final crumbs = <(String, String)>[];

    if (path == root || path.startsWith('$root${Platform.pathSeparator}')) {
      crumbs.add(('Internal', root));
      final rel = path.length > root.length ? path.substring(root.length + 1) : '';
      if (rel.isNotEmpty) {
        final segs = rel.split(Platform.pathSeparator).where((e) => e.isNotEmpty).toList();
        var running = root;
        for (final seg in segs) {
          running = p.join(running, seg);
          crumbs.add((seg, running));
        }
      }
    } else {
      final segs = path.split(Platform.pathSeparator).where((e) => e.isNotEmpty).toList();
      var running = '';
      for (final seg in segs) {
        running = '$running${Platform.pathSeparator}$seg';
        crumbs.add((seg, running));
      }
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      reverse: false,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < crumbs.length; i++) ...[
            if (i > 0) const Text(' / ', style: TextStyle(color: Colors.white30, fontSize: 12)),
            GestureDetector(
              onTap: () => s.navigateTo(crumbs[i].$2),
              child: Text(
                crumbs[i].$1,
                style: TextStyle(
                  color: i == crumbs.length - 1 ? Colors.white : Colors.white54,
                  fontSize: 12,
                  fontWeight: i == crumbs.length - 1 ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPermissionGate(VoidState s, Color accent) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset('assets/app_icon.png', width: 76, height: 76),
            const SizedBox(height: 16),
            const Text('STORAGE ACCESS REQUIRED', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16, letterSpacing: 1.4)),
            const SizedBox(height: 8),
            const Text(
              'Void Space needs storage access to browse, batch rename, zip/unzip, transfer, read, and play your local files.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white60, fontSize: 12, height: 1.4),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.lock_open_rounded, size: 18),
              label: const Text('GRANT ACCESS', style: TextStyle(fontWeight: FontWeight.bold)),
              onPressed: () => s.checkAndRequestPermission(requestIfDenied: true),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickTileWidget(String id, VoidState s, Color accent) {
    switch (id) {
      case 'images':
        return _categoryTile(Icons.image_rounded, 'Images', const Color(0xFF00E5FF), () => _openCategory('Images', FileCategory.image));
      case 'videos':
        return _categoryTile(Icons.movie_rounded, 'Videos', accent, _openVision);
      case 'audio':
        return _categoryTile(Icons.music_note_rounded, 'Audio', const Color(0xFF8338EC), _openSound);
      case 'documents':
        return _categoryTile(Icons.description_rounded, 'Documents', const Color(0xFFFF7B00), () => _openCategory('Documents', FileCategory.document));
      case 'apks':
        return _categoryTile(Icons.android_rounded, 'APKs', const Color(0xFF22C55E), () => _openCategory('APKs', FileCategory.apk));
      case 'downloads':
        return _categoryTile(Icons.download_rounded, 'Downloads', const Color(0xFF3A86FF), () => s.navigateTo(s.downloadsPath));
      case 'vision':
        return _categoryTile(Icons.play_circle_fill_rounded, 'Void Vision', accent, _openVision);
      case 'sound':
        return _categoryTile(Icons.album_rounded, 'Void Sound', const Color(0xFF8338EC), _openSound);
      case 'transfer':
        return _categoryTile(Icons.swap_horiz_rounded, 'Void Transfer', const Color(0xFF22C55E), () => _openTransfer(initialTab: 0));
      case 'note':
        return _categoryTile(Icons.sticky_note_2_rounded, 'Void Note', const Color(0xFFFFD166), _openNote);
      default:
        return _categoryTile(Icons.folder_rounded, id, accent, () => s.navigateTo(s.primaryRoot));
    }
  }

  Widget _buildStorageCard(String rootPath, bool isInternal, VoidState s, Color accent) {
    final space = s.storageSpaces[rootPath] ?? (isInternal ? s.primarySpace : const StorageSpaceInfo(totalBytes: 0, freeBytes: 0, usedBytes: 0));
    final title = isInternal ? 'INTERNAL STORAGE' : 'EXTERNAL (${p.basename(rootPath).toUpperCase()})';
    return GestureDetector(
      onTap: () => s.navigateTo(rootPath),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: const Color(0xFF11111A).withOpacity(0.85),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: isInternal ? accent.withOpacity(0.45) : Colors.cyanAccent.withOpacity(0.45)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(isInternal ? Icons.phone_android_rounded : Icons.usb_rounded, color: isInternal ? accent : Colors.cyanAccent, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13, letterSpacing: 1), overflow: TextOverflow.ellipsis)),
                Icon(Icons.arrow_forward_ios_rounded, color: isInternal ? accent : Colors.cyanAccent, size: 13),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: space.usedRatio, minHeight: 7, color: isInternal ? accent : Colors.cyanAccent, backgroundColor: Colors.white12),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('${formatBytes(space.usedBytes)} / ${formatBytes(space.totalBytes)}', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                Text('${formatBytes(space.freeBytes)} free', style: TextStyle(color: isInternal ? accent : Colors.cyanAccent, fontSize: 11, fontWeight: FontWeight.bold)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHomeSection(String key, VoidState s, Color accent) {
    switch (key) {
      case 'quick':
        if (s.homeQuickTiles.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 1.18,
            children: s.homeQuickTiles.map((id) {
              final tile = _buildQuickTileWidget(id, s, accent);
              return DragTarget<String>(
                onWillAcceptWithDetails: (d) => d.data != id,
                onAcceptWithDetails: (d) {
                  final updated = List<String>.from(s.homeQuickTiles);
                  final fromIdx = updated.indexOf(d.data);
                  final toIdx = updated.indexOf(id);
                  if (fromIdx != -1 && toIdx != -1) {
                    final moved = updated.removeAt(fromIdx);
                    updated.insert(toIdx, moved);
                    s.setHomeQuickTiles(updated);
                    HapticFeedback.lightImpact();
                  }
                },
                builder: (_, candidateData, __) {
                  final hovering = candidateData.isNotEmpty;
                  return LongPressDraggable<String>(
                    data: id,
                    delay: const Duration(milliseconds: 260),
                    onDragStarted: () => HapticFeedback.mediumImpact(),
                    feedback: Material(
                      color: Colors.transparent,
                      child: SizedBox(width: 104, height: 88, child: Opacity(opacity: 0.92, child: tile)),
                    ),
                    childWhenDragging: Opacity(opacity: 0.25, child: tile),
                    child: AnimatedScale(
                      scale: hovering ? 1.06 : 1.0,
                      duration: const Duration(milliseconds: 140),
                      curve: Curves.easeOutCubic,
                      child: tile,
                    ),
                  );
                },
              );
            }).toList(),
          ),
        );
      case 'features':
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _buildHomeAccordion(
            title: 'FEATURES',
            icon: Icons.apps_rounded,
            expanded: _homeFeaturesExpanded,
            accent: accent,
            onToggle: () => setState(() => _homeFeaturesExpanded = !_homeFeaturesExpanded),
            children: [
              _categoryTile(Icons.play_circle_fill_rounded, 'Void Vision', accent, _openVision),
              _categoryTile(Icons.album_rounded, 'Void Sound', const Color(0xFF8338EC), _openSound),
              _categoryTile(Icons.menu_book_rounded, 'Void Reader', const Color(0xFFFF7B00), _openReader),
              _categoryTile(Icons.swap_horiz_rounded, 'Void Transfer', const Color(0xFF22C55E), () => _openTransfer(initialTab: 0)),
              _categoryTile(Icons.code_rounded, 'Void Editor', const Color(0xFF3A86FF), _openEditorHub),
              _categoryTile(Icons.sticky_note_2_rounded, 'Void Note', const Color(0xFFFFD166), _openNote),
            ],
          ),
        );
      case 'tools':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _buildHomeAccordion(
            title: 'TOOLS',
            icon: Icons.build_rounded,
            expanded: _homeToolsExpanded,
            accent: accent,
            onToggle: () => setState(() => _homeToolsExpanded = !_homeToolsExpanded),
            children: [
              _categoryTile(Icons.compare_rounded, 'Duplicates', const Color(0xFFFFD166), _openDuplicateFinder),
              _categoryTile(Icons.pie_chart_rounded, 'Analyzer', const Color(0xFF00E5FF), () => s.openFeatureTab(VoidTabKind.storageAnalyzer)),
              _categoryTile(Icons.cleaning_services_rounded, 'Cleaner', const Color(0xFF06D6A0), () => s.openFeatureTab(VoidTabKind.safeCleaner)),
              _categoryTile(Icons.android_rounded, 'APK Manager', const Color(0xFF22C55E), () => s.openFeatureTab(VoidTabKind.apkManager)),
              _categoryTile(Icons.delete_outline_rounded, 'Recycle Bin', Colors.redAccent, () => s.openFeatureTab(VoidTabKind.recycleBin)),
              _categoryTile(Icons.palette_rounded, 'Theme', const Color(0xFFFF006E), () => s.openFeatureTab(VoidTabKind.themeCustomizer)),
              _categoryTile(Icons.settings_rounded, 'Settings', Colors.white70, () => s.openFeatureTab(VoidTabKind.settings)),
            ],
          ),
        );
      case 'recent':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('RECENT', style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.2)),
                const Spacer(),
                GestureDetector(
                  onTap: () {
                    s.refreshStorageRoots();
                    s.refreshRecentItems();
                  },
                  child: const Icon(Icons.refresh_rounded, color: Colors.white38, size: 16),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (s.recentEntries.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text('No recent files or folders yet.', style: TextStyle(color: Colors.white38, fontSize: 12)),
              )
            else
              ...s.recentEntries.map((entry) {
                final selecting = s.selectedPaths.isNotEmpty;
                final selected = s.selectedPaths.contains(entry.path);
                return Card(
                  color: selected ? accent.withOpacity(0.18) : const Color(0xFF11111A).withOpacity(0.84),
                  margin: const EdgeInsets.only(bottom: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: selected ? accent : Colors.white10)),
                  child: ListTile(
                    dense: true,
                    leading: _buildEntryIcon(entry, size: 22),
                    title: Text(entry.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13), overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      '${entry.isDirectory ? "Folder" : formatBytes(entry.size)} • ${formatDateShort(entry.modified)}',
                      style: const TextStyle(color: Colors.white38, fontSize: 10),
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: selecting
                        ? Icon(selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: selected ? accent : Colors.white38, size: 18)
                        : const Icon(Icons.chevron_right_rounded, color: Colors.white38, size: 18),
                    onTap: () => selecting ? s.toggleSelect(entry.path) : _openEntry(entry, siblingList: s.recentEntries),
                    onLongPress: () => s.toggleSelect(entry.path),
                  ),
                );
              }),
          ],
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildHomeDashboard(VoidState s, Color accent) {
    final sections = s.homeSectionOrder;
    return RefreshIndicator(
      color: accent,
      onRefresh: () async {
        await s.refreshStorageRoots();
        s.refreshRecentItems();
      },
      child: ReorderableListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
      buildDefaultDragHandles: false,
      proxyDecorator: (child, index, animation) => Material(
        color: Colors.transparent,
        elevation: 6,
        child: child,
      ),
      header: Column(
        children: [
          // Internal Storage + Any Connected SD Cards / USB Flash / OTG Drives
          for (int i = 0; i < s.storageRoots.length; i++)
            _buildStorageCard(s.storageRoots[i], i == 0, s, accent),
          const SizedBox(height: 4),
        ],
      ),
      itemCount: sections.length,
      onReorder: (oldIndex, newIndex) {
        final updated = List<String>.from(sections);
        if (newIndex > oldIndex) newIndex -= 1;
        final moved = updated.removeAt(oldIndex);
        updated.insert(newIndex, moved);
        s.setHomeSectionOrder(updated);
        HapticFeedback.lightImpact();
      },
      itemBuilder: (_, idx) {
        final secKey = sections[idx];
        final child = _buildHomeSection(secKey, s, accent);
        // Quick tiles use their own inner tile drag; Features, Tools & Recent can be long-press dragged directly!
        if (secKey == 'quick') {
          return KeyedSubtree(key: ValueKey('home_sec_$secKey'), child: child);
        }
        return ReorderableDelayedDragStartListener(
          key: ValueKey('home_sec_$secKey'),
          index: idx,
          child: child,
        );
      },
      ),
    );
  }

  Widget _buildHomeAccordion({
    required String title,
    required IconData icon,
    required bool expanded,
    required Color accent,
    required VoidCallback onToggle,
    required List<Widget> children,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: const Color(0xFF11111A).withOpacity(0.86),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: expanded ? accent.withOpacity(0.5) : Colors.white10),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                children: [
                  Icon(icon, color: expanded ? accent : Colors.white70, size: 17),
                  const SizedBox(width: 8),
                  Text(
                    title,
                    style: TextStyle(color: expanded ? accent : Colors.white70, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.3),
                  ),
                  const Spacer(),
                  AnimatedRotation(
                    turns: expanded ? 0.25 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    child: Icon(
                      Icons.keyboard_arrow_right_rounded,
                      color: expanded ? accent : Colors.white38,
                      size: 18,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: expanded
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                    child: GridView.count(
                      crossAxisCount: 3,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      childAspectRatio: 1.18,
                      children: children,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _categoryTile(IconData icon, String label, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF11111A).withOpacity(0.84),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white10),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 26),
            const SizedBox(height: 6),
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  Widget _buildFolderWorkspace(VoidState s, Color accent) {
    if (s.isLoadingDir) return Center(child: CircularProgressIndicator(color: accent));
    if (s.dirError != null) {
      return RefreshIndicator(
        color: accent,
        onRefresh: s.refreshCurrentTab,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [const SizedBox(height: 180), Center(child: Text(s.dirError!, style: const TextStyle(color: Colors.white60)))],
        ),
      );
    }
    if (s.currentEntries.isEmpty) {
      return RefreshIndicator(
        color: accent,
        onRefresh: s.refreshCurrentTab,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: const [SizedBox(height: 180), Center(child: Text('Folder is empty. Pull down to refresh.', style: TextStyle(color: Colors.white54)))],
        ),
      );
    }

    if (s.viewMode == ViewMode.grid) {
      return RefreshIndicator(
        color: accent,
        onRefresh: s.refreshCurrentTab,
        child: FastScroll(key: ValueKey('grid:${s.activeTab.path}'), color: accent, builder: (scroll) => GridView.builder(controller: scroll, 
          key: PageStorageKey<String>('grid:${s.activeTab.path}'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 76),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: s.gridColumns,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
            childAspectRatio: 0.92,
          ),
          itemCount: s.currentEntries.length,
          itemBuilder: (_, idx) => _buildGridCard(s.currentEntries[idx], s, accent),
        )),
      );
    }

    final compact = s.viewMode == ViewMode.compact;
    return RefreshIndicator(
      color: accent,
      onRefresh: s.refreshCurrentTab,
      child: FastScroll(key: ValueKey('list:${s.activeTab.path}'), color: accent, builder: (scroll) => ListView.separated(controller: scroll, 
        key: PageStorageKey<String>('list:${s.activeTab.path}'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 76),
        itemCount: s.currentEntries.length,
        separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
        itemBuilder: (_, idx) => _buildListRow(s.currentEntries[idx], s, accent, compact: compact),
      )),
    );
  }

  Widget _buildListRow(FileEntry entry, VoidState s, Color accent, {required bool compact}) {
    final selected = s.selectedPaths.contains(entry.path);
    return InkWell(
      onTap: () {
        if (s.selectedPaths.isNotEmpty) {
          s.toggleSelect(entry.path);
        } else {
          _openEntry(entry);
        }
      },
      onLongPress: () => s.toggleSelect(entry.path),
      child: Container(
        color: selected ? accent.withOpacity(0.18) : Colors.transparent,
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: compact ? 6 : 10),
        child: Row(
          children: [
            _buildEntryIcon(entry, size: compact ? 22 : 30),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.white, fontSize: compact ? 12 : 13, fontWeight: FontWeight.w500),
                  ),
                  if (!compact) ...[
                    const SizedBox(height: 2),
                    Text(
                      '${entry.isDirectory ? "Folder" : formatBytes(entry.size)}  •  ${formatDateShort(entry.modified)}',
                      style: const TextStyle(color: Colors.white38, fontSize: 10),
                    ),
                  ],
                ],
              ),
            ),
            if (s.selectedPaths.isNotEmpty)
              Icon(selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked, color: selected ? accent : Colors.white30, size: 20)
            else
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                icon: const Icon(Icons.more_vert_rounded, color: Colors.white38, size: 18),
                onPressed: () => _showItemSheet(entry),
              ),
          ],
        ),
      ),
    );
  }

  // Full-Bleed Image & Video Thumbnails in Grid Cards!
  Widget _buildGridCard(FileEntry entry, VoidState s, Color accent) {
    final selected = s.selectedPaths.contains(entry.path);
    final isMediaCard = !entry.isDirectory &&
        (entry.category == FileCategory.image || entry.category == FileCategory.video) &&
        !s.customExtIcons.containsKey(entry.extension);

    if (isMediaCard) {
      return GestureDetector(
        onTap: () {
          if (s.selectedPaths.isNotEmpty) {
            s.toggleSelect(entry.path);
          } else {
            _openEntry(entry);
          }
        },
        onLongPress: () => s.toggleSelect(entry.path),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? accent : Colors.white12, width: selected ? 2.5 : 1),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (entry.category == FileCategory.image)
                  Image.file(
                    File(entry.path),
                    fit: BoxFit.cover,
                    cacheWidth: 260,
                    errorBuilder: (_, __, ___) => Container(color: const Color(0xFF14141F), child: const Icon(Icons.image_rounded, color: Colors.white38)),
                  )
                else
                  VideoThumbBox(videoPath: entry.path, accentColor: accent),
                Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black87],
                      stops: [0.55, 1.0],
                    ),
                  ),
                ),
                if (entry.category == FileCategory.video)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                      child: Icon(Icons.play_arrow_rounded, color: accent, size: 16),
                    ),
                  ),
                if (selected)
                  Positioned(
                    top: 6,
                    left: 6,
                    child: Icon(Icons.check_circle_rounded, color: accent, size: 20),
                  ),
                Positioned(
                  left: 6,
                  right: 6,
                  bottom: 5,
                  child: Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return GestureDetector(
      onTap: () {
        if (s.selectedPaths.isNotEmpty) {
          s.toggleSelect(entry.path);
        } else {
          _openEntry(entry);
        }
      },
      onLongPress: () => s.toggleSelect(entry.path),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: selected ? accent.withOpacity(0.24) : const Color(0xFF11111A).withOpacity(0.84),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? accent : Colors.white10),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Expanded(child: Center(child: _buildEntryIcon(entry, size: 38))),
            const SizedBox(height: 6),
            Text(
              entry.name,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEntryIcon(FileEntry entry, {double size = 28}) {
    final s = widget.state;
    if (entry.isDirectory) {
      final custom = s.customFolderIcons[entry.path];
      return Icon(
        custom != null ? VoidIconCatalog.iconFor(custom.iconKey) : Icons.folder_rounded,
        color: custom?.color ?? s.accentColor,
        size: size,
      );
    }

    final customExt = s.customExtIcons[entry.extension];
    if (customExt != null) {
      return Icon(VoidIconCatalog.iconFor(customExt.iconKey), color: customExt.color, size: size);
    }

    if (entry.category == FileCategory.image) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.file(
          File(entry.path),
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: 96,
          errorBuilder: (_, __, ___) => Icon(Icons.image_rounded, color: const Color(0xFF00E5FF), size: size),
        ),
      );
    }

    switch (entry.category) {
      case FileCategory.video:
        return Icon(Icons.play_circle_fill_rounded, color: s.accentColor, size: size);
      case FileCategory.audio:
        return Icon(Icons.album_rounded, color: const Color(0xFF8338EC), size: size);
      case FileCategory.archive:
        return Icon(Icons.folder_zip_rounded, color: const Color(0xFFFFB703), size: size);
      case FileCategory.apk:
        return ApkIconBox(apkPath: entry.path, size: size);
      case FileCategory.textCode:
        return Icon(Icons.code_rounded, color: const Color(0xFF3A86FF), size: size);
      case FileCategory.document:
        return Icon(Icons.menu_book_rounded, color: const Color(0xFFFF7B00), size: size);
      default:
        return Icon(Icons.insert_drive_file_rounded, color: Colors.white60, size: size);
    }
  }

  // Streamlined Bottom Multi-Select Bar: Copy | Cut | Rename | Share | Delete | More
  Widget _buildSelectionBar(VoidState s, Color accent) {
    final selectedEntries = s.visibleEntries.where((e) => s.selectedPaths.contains(e.path)).toList();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF101018),
        border: Border(top: BorderSide(color: accent.withOpacity(0.5))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _barAction(Icons.copy_rounded, 'Copy', () {
            s.copySelected();
            _toast('Copied to clipboard');
          }),
          _barAction(Icons.content_cut_rounded, 'Cut', () {
            s.cutSelected();
            _toast('Cut to clipboard');
          }),
          _barAction(Icons.drive_file_rename_outline, 'Rename', () => _runRenameFlow(selectedEntries)),
          _barAction(Icons.share_rounded, 'Share', () => _showShareChooser(selectedEntries.map((e) => e.path).toList())),
          _barAction(Icons.delete_outline_rounded, 'Delete', () => _confirmAndDelete(s.selectedPaths.toList()), color: Colors.redAccent),
          _barAction(Icons.more_horiz_rounded, 'More', () => _showSelectionMoreSheet(selectedEntries)),
        ],
      ),
    );
  }

  Widget _barAction(IconData icon, String label, VoidCallback onTap, {Color? color}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color ?? Colors.white, size: 19),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(color: color ?? Colors.white70, fontSize: 10)),
          ],
        ),
      ),
    );
  }
}
