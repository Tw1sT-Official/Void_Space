import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../engine/void_state.dart';
import '../../models/void_models.dart';
import '../../services/native_bridge.dart';

class VoidSidebar extends StatefulWidget {
  final VoidState state;
  final void Function(String? path)? onNavigateStorage;
  final ValueChanged<String> onSearchSubmit;
  final VoidCallback onOpenVision;
  final VoidCallback onOpenSound;
  final VoidCallback onOpenReader;
  final VoidCallback onOpenTransfer;
  final VoidCallback onOpenEditor;
  final VoidCallback onOpenNote;
  final VoidCallback onOpenDownloader;
  final VoidCallback onOpenDuplicateFinder;
  final VoidCallback onOpenStorageAnalyzer;
  final VoidCallback? onOpenSafeCleaner;
  final VoidCallback onOpenApkManager;
  final VoidCallback onOpenRecycleBin;
  final VoidCallback onOpenThemeCustomizer;
  final VoidCallback onOpenIconsManager;
  final VoidCallback onOpenSettings;

  const VoidSidebar({
    super.key,
    required this.state,
    this.onNavigateStorage,
    required this.onSearchSubmit,
    required this.onOpenVision,
    required this.onOpenSound,
    required this.onOpenReader,
    required this.onOpenTransfer,
    required this.onOpenEditor,
    required this.onOpenNote,
    required this.onOpenDownloader,
    required this.onOpenDuplicateFinder,
    required this.onOpenStorageAnalyzer,
    this.onOpenSafeCleaner,
    required this.onOpenApkManager,
    required this.onOpenRecycleBin,
    required this.onOpenThemeCustomizer,
    required this.onOpenIconsManager,
    required this.onOpenSettings,
  });

  @override
  State<VoidSidebar> createState() => _VoidSidebarState();
}

class _VoidSidebarState extends State<VoidSidebar> {
  final _searchCtrl = TextEditingController();
  // All accordions start collapsed EXCEPT Bookmarks (which is hidden when empty, or open by default when populated!)
  late final Map<String, bool> _localExpanded;

  @override
  void initState() {
    super.initState();
    _localExpanded = {
      'storage': false,
      'bookmarks': widget.state.bookmarks.isNotEmpty,
      'features': false,
      'tools': false,
      'customization': false,
    };
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _nav(String? path) {
    Navigator.pop(context);
    if (widget.onNavigateStorage != null) {
      widget.onNavigateStorage!(path);
    } else {
      widget.state.navigateTo(path);
    }
  }

  void _runAndClose(VoidCallback fn) {
    Navigator.pop(context);
    fn();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final accent = s.accentColor;

    return Drawer(
      backgroundColor: const Color(0xFF0A0A10),
      width: 288,
      child: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              decoration: BoxDecoration(
                color: const Color(0xFF101018),
                border: Border(bottom: BorderSide(color: accent.withOpacity(0.35))),
              ),
              child: Row(
                children: [
                  Image.asset('assets/app_icon.png', width: 32, height: 32),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'VOID SPACE',
                      style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 15, letterSpacing: 1.8),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: accent.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: accent.withOpacity(0.5)),
                    ),
                    child: Text('v0.9', style: TextStyle(color: accent, fontSize: 10, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              child: TextField(
                controller: _searchCtrl,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                textInputAction: TextInputAction.search,
                onSubmitted: (q) {
                  if (q.trim().isEmpty) return;
                  Navigator.pop(context);
                  widget.onSearchSubmit(q.trim());
                },
                decoration: InputDecoration(
                  hintText: 'Search files...',
                  hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
                  prefixIcon: Icon(Icons.search_rounded, color: accent, size: 19),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close, color: Colors.white38, size: 16),
                          onPressed: () => setState(() => _searchCtrl.clear()),
                        )
                      : null,
                  filled: true,
                  fillColor: const Color(0xFF14141F),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: accent.withOpacity(0.7)),
                  ),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),

            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 18),
                children: [
                  _buildAccordion(
                    keyId: 'storage',
                    title: 'STORAGE',
                    accent: accent,
                    children: [
                      _item(Icons.home_rounded, 'Home', accent, () => _nav(null)),
                      _item(
                        Icons.phone_android_rounded,
                        'Internal Storage',
                        accent,
                        () => _nav(s.primaryRoot),
                        trailing: s.primarySpace.totalBytes > 0
                            ? Text('${formatBytes(s.primarySpace.freeBytes)} free', style: const TextStyle(color: Colors.white38, fontSize: 10))
                            : null,
                      ),
                      if (s.storageRoots.length > 1)
                        ...s.storageRoots.skip(1).map((sd) => _item(Icons.sd_storage_rounded, 'SD Card (${p.basename(sd)})', accent, () => _nav(sd))),
                      _item(Icons.download_rounded, 'Downloads', accent, () => _nav(s.downloadsPath)),
                    ],
                  ),
                  if (s.bookmarks.isNotEmpty)
                    _buildAccordion(
                      keyId: 'bookmarks',
                      title: 'BOOKMARKS',
                      accent: accent,
                      children: s.bookmarks
                          .map((bm) => ListTile(
                                dense: true,
                                visualDensity: const VisualDensity(vertical: -2),
                                leading: Icon(Icons.star_rounded, color: accent, size: 18),
                                title: Text(p.basename(bm), style: const TextStyle(color: Colors.white, fontSize: 13), overflow: TextOverflow.ellipsis),
                                onTap: () => _nav(bm),
                                onLongPress: () => s.toggleBookmark(bm),
                              ))
                          .toList(),
                    ),
                  _buildAccordion(
                    keyId: 'features',
                    title: 'FEATURES',
                    accent: accent,
                    children: [
                      _item(Icons.play_circle_fill_rounded, 'Void Vision', accent, () => _runAndClose(widget.onOpenVision)),
                      _item(Icons.album_rounded, 'Void Sound', accent, () => _runAndClose(widget.onOpenSound)),
                      _item(Icons.menu_book_rounded, 'Void Reader', accent, () => _runAndClose(widget.onOpenReader)),
                      _item(Icons.swap_horiz_rounded, 'Void Transfer', accent, () => _runAndClose(widget.onOpenTransfer)),
                      _item(Icons.code_rounded, 'Void Editor', accent, () => _runAndClose(widget.onOpenEditor)),
                      _item(Icons.sticky_note_2_rounded, 'Void Note', accent, () => _runAndClose(widget.onOpenNote)),
                      _item(Icons.cloud_download_rounded, 'Void Downloader', accent, () => _runAndClose(widget.onOpenDownloader)),
                    ],
                  ),
                  _buildAccordion(
                    keyId: 'tools',
                    title: 'TOOLS',
                    accent: accent,
                    children: [
                      _item(Icons.compare_rounded, 'Duplicate Finder', accent, () => _runAndClose(widget.onOpenDuplicateFinder)),
                      _item(Icons.pie_chart_rounded, 'Storage Analyzer', accent, () => _runAndClose(widget.onOpenStorageAnalyzer)),
                      if (widget.onOpenSafeCleaner != null)
                        _item(Icons.cleaning_services_rounded, 'Safe Cleaner', accent, () => _runAndClose(widget.onOpenSafeCleaner!)),
                      _item(Icons.android_rounded, 'APK Manager', accent, () => _runAndClose(widget.onOpenApkManager)),
                      _item(
                        Icons.delete_outline_rounded,
                        'Recycle Bin',
                        accent,
                        () => _runAndClose(widget.onOpenRecycleBin),
                        trailing: s.recycledItems.isNotEmpty
                            ? Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(10)),
                                child: Text('${s.recycledItems.length}', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                              )
                            : null,
                      ),
                    ],
                  ),
                  _buildAccordion(
                    keyId: 'customization',
                    title: 'CUSTOMIZATION',
                    accent: accent,
                    children: [
                      _item(Icons.palette_rounded, 'Theme & Color Wheel', accent, () => _runAndClose(widget.onOpenThemeCustomizer)),
                      _item(Icons.grid_view_rounded, 'Custom Icons Manager', accent, () => _runAndClose(widget.onOpenIconsManager)),
                      _item(Icons.settings_rounded, 'Settings', accent, () => _runAndClose(widget.onOpenSettings)),
                    ],
                  ),
                ],
              ),
            ),

            // Pinned Share Void Space Button at bottom of Sidebar (outside accordions)
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFF101018),
                border: Border(top: BorderSide(color: accent.withOpacity(0.35))),
              ),
              child: ListTile(
                dense: true,
                leading: Icon(Icons.share_rounded, color: accent, size: 20),
                title: const Text('Share Void Space', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                subtitle: const Text('Send Void Space APK via Android Share', style: TextStyle(color: Colors.white38, fontSize: 10)),
                onTap: () {
                  Navigator.pop(context);
                  NativeBridge.shareAppApk();
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAccordion({
    required String keyId,
    required String title,
    required Color accent,
    required List<Widget> children,
  }) {
    final expanded = _localExpanded[keyId] ?? false;
    return Column(
      children: [
        InkWell(
          onTap: () => setState(() => _localExpanded[keyId] = !expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              children: [
                Text(
                  title,
                  style: TextStyle(color: expanded ? accent : Colors.white54, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.4),
                ),
                const Spacer(),
                AnimatedRotation(
                  turns: expanded ? 0.25 : 0.0,
                  duration: const Duration(milliseconds: 190),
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
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: expanded ? Column(mainAxisSize: MainAxisSize.min, children: children) : const SizedBox.shrink(),
        ),
        const Divider(color: Colors.white10, height: 1),
      ],
    );
  }

  Widget _item(IconData icon, String label, Color accent, VoidCallback onTap, {Widget? trailing}) {
    return ListTile(
      dense: true,
      visualDensity: const VisualDensity(vertical: -2),
      leading: Icon(icon, color: Colors.white70, size: 19),
      title: Text(label, style: const TextStyle(color: Colors.white, fontSize: 13)),
      trailing: trailing,
      onTap: onTap,
    );
  }
}
