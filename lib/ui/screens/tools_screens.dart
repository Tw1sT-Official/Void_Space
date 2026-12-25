import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import '../../engine/void_state.dart';
import '../../models/void_models.dart';
import '../../services/native_bridge.dart';
import '../widgets/apk_icon_box.dart';
import '../widgets/void_subsystem_shell.dart';
import 'void_vision_hub.dart';

// ==================== STORAGE ANALYZER ====================
class StorageAnalyzerScreen extends StatefulWidget {
  final VoidState state;
  final void Function(FileEntry entry) onOpenEntry;

  const StorageAnalyzerScreen({super.key, required this.state, required this.onOpenEntry});

  @override
  State<StorageAnalyzerScreen> createState() => _StorageAnalyzerScreenState();
}

class _StorageAnalyzerScreenState extends State<StorageAnalyzerScreen> {
  bool _scanning = true;
  final Map<FileCategory, int> _categoryBytes = {};
  List<FileEntry> _largestFiles = [];

  @override
  void initState() {
    super.initState();
    _runScan();
  }

  Future<void> _runScan() async {
    setState(() => _scanning = true);
    final allFiles = <FileEntry>[];
    final totals = <FileCategory, int>{};

    Future<void> walk(Directory dir, int depth) async {
      if (depth > 7 || allFiles.length > 2500) return;
      if (p.basename(dir.path) == 'Android' && depth == 1) return;
      try {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is File) {
            try {
              final entry = FileEntry.fromEntity(entity);
              allFiles.add(entry);
              totals[entry.category] = (totals[entry.category] ?? 0) + entry.size;
            } catch (_) {}
          } else if (entity is Directory && !p.basename(entity.path).startsWith('.')) {
            await walk(entity, depth + 1);
          }
        }
      } catch (_) {}
    }

    await walk(Directory(widget.state.primaryRoot), 0);
    allFiles.sort((a, b) => b.size.compareTo(a.size));

    if (!mounted) return;
    setState(() {
      _categoryBytes
        ..clear()
        ..addAll(totals);
      _largestFiles = allFiles.take(30).toList();
      _scanning = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.state.accentColor;
    final space = widget.state.primarySpace;

    return VoidSubsystemShell(
      state: widget.state,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0E15),
        foregroundColor: Colors.white,
        title: Text('STORAGE ANALYZER', style: TextStyle(color: accent, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.4)),
        actions: [
          IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _runScan),
        ],
      ),
      body: _scanning
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: accent),
                  const SizedBox(height: 12),
                  const Text('Scanning storage...', style: TextStyle(color: Colors.white70)),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF12121B),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: accent.withOpacity(0.45)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('INTERNAL STORAGE', style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 6),
                      Text(
                        '${formatBytes(space.usedBytes)} used of ${formatBytes(space.totalBytes)}',
                        style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: space.usedRatio,
                          minHeight: 10,
                          color: accent,
                          backgroundColor: Colors.white12,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text('${formatBytes(space.freeBytes)} free', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                const Text('CATEGORY BREAKDOWN', style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                ...[
                  (FileCategory.video, 'Videos', Icons.movie_rounded, const Color(0xFFE51930)),
                  (FileCategory.image, 'Images', Icons.image_rounded, const Color(0xFF00E5FF)),
                  (FileCategory.audio, 'Audio', Icons.music_note_rounded, const Color(0xFF8338EC)),
                  (FileCategory.apk, 'APKs', Icons.android_rounded, const Color(0xFF22C55E)),
                  (FileCategory.archive, 'Archives', Icons.folder_zip_rounded, const Color(0xFFFFB703)),
                  (FileCategory.textCode, 'Text & Code', Icons.code_rounded, const Color(0xFF3A86FF)),
                ].map((row) {
                  final bytes = _categoryBytes[row.$1] ?? 0;
                  return ListTile(
                    dense: true,
                    leading: Icon(row.$3, color: row.$4),
                    title: Text(row.$2, style: const TextStyle(color: Colors.white, fontSize: 13)),
                    trailing: Text(formatBytes(bytes), style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 12)),
                  );
                }),
                const Divider(color: Colors.white12, height: 24),
                const Text('LARGEST FILES', style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                ..._largestFiles.map((f) => ListTile(
                      dense: true,
                      leading: Icon(Icons.insert_drive_file_rounded, color: accent, size: 20),
                      title: Text(f.name, style: const TextStyle(color: Colors.white, fontSize: 13), overflow: TextOverflow.ellipsis),
                      subtitle: Text(p.dirname(f.path), style: const TextStyle(color: Colors.white38, fontSize: 10), overflow: TextOverflow.ellipsis),
                      trailing: Text(formatBytes(f.size), style: TextStyle(color: accent, fontWeight: FontWeight.bold, fontSize: 12)),
                      onTap: () => widget.onOpenEntry(f),
                    )),
              ],
            ),
    );
  }
}

// ==================== APK MANAGER ====================
class ApkManagerScreen extends StatefulWidget {
  final VoidState state;
  final void Function(List<String> paths) onSendViaRadar;

  const ApkManagerScreen({super.key, required this.state, required this.onSendViaRadar});

  @override
  State<ApkManagerScreen> createState() => _ApkManagerScreenState();
}

class _ApkManagerScreenState extends State<ApkManagerScreen> {
  bool _loading = true;
  List<FileEntry> _apks = [];

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    setState(() => _loading = true);
    final res = await widget.state.scanCategory(FileCategory.apk);
    if (mounted) {
      setState(() {
        _apks = res;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.state.accentColor;
    return VoidSubsystemShell(
      state: widget.state,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0E15),
        foregroundColor: Colors.white,
        title: Text('APK MANAGER (${_apks.length})', style: TextStyle(color: accent, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.3)),
        actions: [IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _scan)],
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: accent))
          : _apks.isEmpty
              ? const Center(child: Text('No .apk files found on storage.', style: TextStyle(color: Colors.white54)))
              : ListView.separated(
                  itemCount: _apks.length,
                  separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
                  itemBuilder: (_, i) {
                    final apk = _apks[i];
                    return ListTile(
                      leading: ApkIconBox(apkPath: apk.path, size: 38),
                      title: Text(apk.name, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
                      subtitle: Text('${formatBytes(apk.size)} • ${formatDateShort(apk.modified)}', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: Icon(Icons.radar_rounded, color: accent, size: 20),
                            tooltip: 'Radar Send',
                            onPressed: () => widget.onSendViaRadar([apk.path]),
                          ),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: accent,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              minimumSize: Size.zero,
                            ),
                            onPressed: () => NativeBridge.openWith(apk.path, chooser: false),
                            child: const Text('INSTALL', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    );
                  },
                ),
    );
  }
}

// ==================== RECYCLE BIN ====================
class RecycleBinScreen extends StatefulWidget {
  final VoidState state;
  const RecycleBinScreen({super.key, required this.state});

  @override
  State<RecycleBinScreen> createState() => _RecycleBinScreenState();
}

class _RecycleBinScreenState extends State<RecycleBinScreen> {
  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onUpdate);
  }

  @override
  void dispose() {
    widget.state.removeListener(_onUpdate);
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.state.recycledItems;
    final accent = widget.state.accentColor;

    return VoidSubsystemShell(
      state: widget.state,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0E15),
        foregroundColor: Colors.white,
        title: Text('RECYCLE BIN (${items.length})', style: TextStyle(color: accent, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.3)),
        actions: [
          if (items.isNotEmpty)
            TextButton(
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    backgroundColor: const Color(0xFF101018),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: Colors.redAccent.withOpacity(0.6)),
                    ),
                    title: const Row(
                      children: [
                        Icon(Icons.delete_forever_rounded, color: Colors.redAccent),
                        SizedBox(width: 8),
                        Text('EMPTY RECYCLE BIN', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
                      ],
                    ),
                    content: Text(
                      'Permanently delete all ${items.length} item(s) in the Recycle Bin? This cannot be undone.',
                      style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
                    ),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL', style: TextStyle(color: Colors.white54))),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('EMPTY', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                );
                if (ok == true) {
                  await widget.state.emptyRecycleBin();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Recycle Bin emptied.')));
                  }
                }
              },
              child: Text('EMPTY', style: TextStyle(color: accent, fontWeight: FontWeight.bold)),
            ),
        ],
      ),
      body: items.isEmpty
          ? const Center(child: Text('Recycle Bin is empty.', style: TextStyle(color: Colors.white54)))
          : ListView.separated(
              itemCount: items.length,
              separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
              itemBuilder: (_, i) {
                final item = items[i];
                return ListTile(
                  leading: Icon(item.isDirectory ? Icons.folder_rounded : Icons.insert_drive_file_rounded, color: accent),
                  title: Text(item.name, style: const TextStyle(color: Colors.white, fontSize: 13)),
                  subtitle: Text(item.originalPath, style: const TextStyle(color: Colors.white38, fontSize: 10), overflow: TextOverflow.ellipsis),
                  trailing: ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
                    onPressed: () async {
                      final msg = await widget.state.restoreRecycledItem(item);
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                    },
                    child: const Text('RESTORE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                );
              },
            ),
    );
  }
}

// ==================== SAFE CLEANER (EMPTY FOLDERS, LEFTOVER APKS & APP CACHE) ====================
class SafeCleanerScreen extends StatefulWidget {
  final VoidState state;
  const SafeCleanerScreen({super.key, required this.state});

  @override
  State<SafeCleanerScreen> createState() => _SafeCleanerScreenState();
}

class _SafeCleanerScreenState extends State<SafeCleanerScreen> {
  bool _scanning = true;
  List<String> _emptyDirs = [];
  List<FileEntry> _apks = [];
  List<FileEntry> _cache = [];
  final Set<String> _selected = {};

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _selected.clear();
    });
    final res = await widget.state.scanSafeCleaner();
    if (!mounted) return;
    setState(() {
      _emptyDirs = res.emptyDirs;
      _apks = res.leftoverApks;
      _cache = res.appCache;
      // Pre-select safe cache & empty folders by default; leave APKs unchecked so user picks intentionally!
      _selected.addAll(_cache.map((e) => e.path));
      _selected.addAll(_emptyDirs);
      _scanning = false;
    });
  }

  Future<void> _cleanSelected() async {
    if (_selected.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101018),
        title: const Text('CONFIRM CLEANUP', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
        content: Text('Delete ${_selected.length} selected item(s)? Protected Android & system folders are never touched.', style: const TextStyle(color: Colors.white70, fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL', style: TextStyle(color: Colors.white54))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('CLEAN', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    int cleaned = 0;
    for (final path in List<String>.from(_selected)) {
      try {
        if (Directory(path).existsSync()) {
          if (Directory(path).listSync().isEmpty) {
            await Directory(path).delete();
            cleaned++;
          }
        } else if (File(path).existsSync()) {
          await File(path).delete();
          cleaned++;
        }
      } catch (_) {}
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cleaned $cleaned item(s).')));
      _scan();
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.state.accentColor;
    int cacheBytes = _cache.fold(0, (s, e) => s + e.size);

    return VoidSubsystemShell(
      state: widget.state,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0E15),
        foregroundColor: Colors.white,
        title: Text('SAFE CLEANER', style: TextStyle(color: accent, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.3)),
        actions: [IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _scan)],
      ),
      body: _scanning
          ? Center(child: CircularProgressIndicator(color: accent))
          : Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(14),
                    children: [
                      _sectionHeader('APP CACHE (${_cache.length} files • ${formatBytes(cacheBytes)})', accent),
                      if (_cache.isEmpty)
                        const Padding(padding: EdgeInsets.all(10), child: Text('Cache is clean.', style: TextStyle(color: Colors.white38, fontSize: 12)))
                      else
                        CheckboxListTile(
                          dense: true,
                          activeColor: accent,
                          value: _cache.every((c) => _selected.contains(c.path)),
                          title: Text('Void Space Temp & Thumbnail Cache (${formatBytes(cacheBytes)})', style: const TextStyle(color: Colors.white, fontSize: 13)),
                          onChanged: (v) => setState(() {
                            if (v == true) {
                              _selected.addAll(_cache.map((e) => e.path));
                            } else {
                              _selected.removeAll(_cache.map((e) => e.path));
                            }
                          }),
                        ),
                      const Divider(color: Colors.white12),
                      _sectionHeader('SAFE EMPTY FOLDERS (${_emptyDirs.length})', accent),
                      if (_emptyDirs.isEmpty)
                        const Padding(padding: EdgeInsets.all(10), child: Text('No empty folders found.', style: TextStyle(color: Colors.white38, fontSize: 12)))
                      else
                        ..._emptyDirs.map((d) => CheckboxListTile(
                              dense: true,
                              activeColor: accent,
                              value: _selected.contains(d),
                              title: Text(p.basename(d), style: const TextStyle(color: Colors.white, fontSize: 13)),
                              subtitle: Text(d, style: const TextStyle(color: Colors.white38, fontSize: 10), overflow: TextOverflow.ellipsis),
                              onChanged: (v) => setState(() => v == true ? _selected.add(d) : _selected.remove(d)),
                            )),
                      const Divider(color: Colors.white12),
                      _sectionHeader('LEFTOVER APK INSTALLERS (${_apks.length})', accent),
                      if (_apks.isEmpty)
                        const Padding(padding: EdgeInsets.all(10), child: Text('No .apk installers found.', style: TextStyle(color: Colors.white38, fontSize: 12)))
                      else
                        ..._apks.map((apk) => CheckboxListTile(
                              dense: true,
                              activeColor: accent,
                              value: _selected.contains(apk.path),
                              title: Text(apk.name, style: const TextStyle(color: Colors.white, fontSize: 13), overflow: TextOverflow.ellipsis),
                              subtitle: Text('${formatBytes(apk.size)} • ${p.dirname(apk.path)}', style: const TextStyle(color: Colors.white38, fontSize: 10), overflow: TextOverflow.ellipsis),
                              onChanged: (v) => setState(() => v == true ? _selected.add(apk.path) : _selected.remove(apk.path)),
                            )),
                    ],
                  ),
                ),
                if (_selected.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(12),
                    color: const Color(0xFF101018),
                    child: SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 13)),
                        icon: const Icon(Icons.cleaning_services_rounded, size: 18),
                        label: Text('CLEAN ${_selected.length} SELECTED ITEM(S)', style: const TextStyle(fontWeight: FontWeight.w900)),
                        onPressed: _cleanSelected,
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _sectionHeader(String title, Color accent) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(title, style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
      );
}

// ==================== CATEGORY / SEARCH / MEDIA BROWSER (TAB-READY + SORT + FILTER + GRID) ====================
class FileCollectionScreen extends StatefulWidget {
  final VoidState state;
  final String title;
  final Future<List<FileEntry>> Function() loader;
  final void Function(FileEntry entry, List<FileEntry> allEntries) onOpenEntry;
  final bool showTypeFilters;

  const FileCollectionScreen({
    super.key,
    required this.state,
    required this.title,
    required this.loader,
    required this.onOpenEntry,
    this.showTypeFilters = false,
  });

  @override
  State<FileCollectionScreen> createState() => _FileCollectionScreenState();
}

class _FileCollectionScreenState extends State<FileCollectionScreen> {
  bool _loading = true;
  List<FileEntry> _entries = [];
  String _filterText = '';
  FileCategory? _typeFilter;
  SortField _sortField = SortField.date;
  bool _sortAsc = false;
  bool _gridMode = false;

  @override
  void initState() {
    super.initState();
    final t = widget.title.toLowerCase();
    if (t.contains('image') || t.contains('video')) {
      _gridMode = true;
    }
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final res = await widget.loader();
    if (mounted) {
      setState(() {
        _entries = res;
        _loading = false;
      });
    }
  }

  List<FileEntry> _filteredAndSorted() {
    var list = _entries.where((e) {
      if (_typeFilter != null && e.category != _typeFilter) return false;
      if (_filterText.isNotEmpty && !e.name.toLowerCase().contains(_filterText.toLowerCase())) return false;
      return true;
    }).toList();
    list.sort((a, b) {
      int cmp;
      switch (_sortField) {
        case SortField.name:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          break;
        case SortField.size:
          cmp = a.size.compareTo(b.size);
          break;
        case SortField.date:
          cmp = a.modified.compareTo(b.modified);
          break;
        case SortField.type:
          cmp = a.extension.compareTo(b.extension);
          break;
      }
      return _sortAsc ? cmp : -cmp;
    });
    return list;
  }

  void _openContainingFolderInNewTab(FileEntry e) {
    final target = e.isDirectory ? e.path : p.dirname(e.path);
    widget.state.addTab(target);
    if (!VoidTabEmbedScope.isEmbedded(context) && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.state.accentColor;
    final visible = _filteredAndSorted();

    return VoidSubsystemShell(
      state: widget.state,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0E15),
        foregroundColor: Colors.white,
        title: Text('${widget.title} (${visible.length})', style: TextStyle(color: accent, fontSize: 14, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
        actions: [
          IconButton(
            icon: Icon(_gridMode ? Icons.view_list_rounded : Icons.grid_view_rounded, size: 20),
            onPressed: () => setState(() => _gridMode = !_gridMode),
          ),
          PopupMenuButton<SortField>(
            icon: const Icon(Icons.sort_rounded, size: 20),
            color: const Color(0xFF14141F),
            onSelected: (f) => setState(() {
              if (_sortField == f) {
                _sortAsc = !_sortAsc;
              } else {
                _sortField = f;
                _sortAsc = f == SortField.name;
              }
            }),
            itemBuilder: (_) => [
              PopupMenuItem(value: SortField.date, child: Text('Sort by Date', style: TextStyle(color: _sortField == SortField.date ? accent : Colors.white))),
              PopupMenuItem(value: SortField.name, child: Text('Sort by Name', style: TextStyle(color: _sortField == SortField.name ? accent : Colors.white))),
              PopupMenuItem(value: SortField.size, child: Text('Sort by Size', style: TextStyle(color: _sortField == SortField.size ? accent : Colors.white))),
            ],
          ),
          IconButton(icon: const Icon(Icons.refresh_rounded, size: 20), onPressed: _load),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              style: const TextStyle(color: Colors.white, fontSize: 13),
              onChanged: (v) => setState(() => _filterText = v.trim()),
              decoration: InputDecoration(
                hintText: 'Filter ${widget.title.toLowerCase()}...',
                hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
                prefixIcon: Icon(Icons.filter_list_rounded, color: accent, size: 18),
                filled: true,
                fillColor: const Color(0xFF14141F),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 9),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
              ),
            ),
          ),
          if (widget.showTypeFilters)
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                children: [
                  _typeChip('All', null, accent),
                  _typeChip('Images', FileCategory.image, accent),
                  _typeChip('Videos', FileCategory.video, accent),
                  _typeChip('Audio', FileCategory.audio, accent),
                  _typeChip('Docs', FileCategory.document, accent),
                  _typeChip('APKs', FileCategory.apk, accent),
                  _typeChip('Folders', FileCategory.folder, accent),
                ],
              ),
            ),
          Expanded(
            child: _loading
                ? Center(child: CircularProgressIndicator(color: accent))
                : RefreshIndicator(
                    color: accent,
                    onRefresh: _load,
                    child: visible.isEmpty
                        ? ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: const [SizedBox(height: 180), Center(child: Text('No matching files found. Pull down to refresh.', style: TextStyle(color: Colors.white54)))],
                          )
                        : _gridMode
                            ? GridView.builder(
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: const EdgeInsets.all(10),
                            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 8, mainAxisSpacing: 8, childAspectRatio: 0.88),
                            itemCount: visible.length,
                            itemBuilder: (_, idx) {
                              final e = visible[idx];
                              return GestureDetector(
                                onTap: () => widget.onOpenEntry(e, visible),
                                onLongPress: () => _openContainingFolderInNewTab(e),
                                child: Container(
                                  decoration: BoxDecoration(color: const Color(0xFF12121B), borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.white10)),
                                  child: Column(
                                    children: [
                                      Expanded(
                                        child: Padding(
                                          padding: const EdgeInsets.all(6),
                                          child: e.category == FileCategory.image
                                              ? ClipRRect(
                                                  borderRadius: BorderRadius.circular(7),
                                                  child: Image.file(File(e.path), fit: BoxFit.cover, width: double.infinity, cacheWidth: 220, errorBuilder: (_, __, ___) => Icon(Icons.image_rounded, color: accent)),
                                                )
                                              : e.category == FileCategory.video
                                                  ? ClipRRect(
                                                      borderRadius: BorderRadius.circular(7),
                                                      child: SizedBox.expand(child: VideoThumbBox(videoPath: e.path, accentColor: accent)),
                                                    )
                                                  : e.category == FileCategory.apk
                                                      ? ApkIconBox(apkPath: e.path, size: 42)
                                                      : Icon(e.isDirectory ? Icons.folder_rounded : Icons.insert_drive_file_rounded, color: accent, size: 34),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                                        child: Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 11)),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          )
                        : ListView.separated(
                            physics: const AlwaysScrollableScrollPhysics(),
                            itemCount: visible.length,
                            separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
                            itemBuilder: (_, idx) {
                              final e = visible[idx];
                              return ListTile(
                                leading: e.category == FileCategory.image
                                    ? ClipRRect(
                                        borderRadius: BorderRadius.circular(6),
                                        child: Image.file(File(e.path), width: 42, height: 42, fit: BoxFit.cover, cacheWidth: 120, errorBuilder: (_, __, ___) => Icon(Icons.image_rounded, color: accent)),
                                      )
                                    : e.category == FileCategory.video
                                        ? ClipRRect(
                                            borderRadius: BorderRadius.circular(6),
                                            child: SizedBox(width: 48, height: 36, child: VideoThumbBox(videoPath: e.path, accentColor: accent)),
                                          )
                                        : e.category == FileCategory.apk
                                            ? ApkIconBox(apkPath: e.path, size: 34)
                                            : Icon(e.isDirectory ? Icons.folder_rounded : Icons.insert_drive_file_rounded, color: accent),
                                title: Text(e.name, style: const TextStyle(color: Colors.white, fontSize: 13), overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                  '${e.isDirectory ? "Folder" : formatBytes(e.size)} • ${p.dirname(e.path)}',
                                  style: const TextStyle(color: Colors.white38, fontSize: 10),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: IconButton(
                                  icon: const Icon(Icons.folder_open_rounded, color: Colors.white38, size: 18),
                                  tooltip: 'Open Folder in New Tab',
                                  onPressed: () => _openContainingFolderInNewTab(e),
                                ),
                                onTap: () => widget.onOpenEntry(e, visible),
                                onLongPress: () => _openContainingFolderInNewTab(e),
                              );
                            },
                          ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _typeChip(String label, FileCategory? cat, Color accent) {
    final sel = _typeFilter == cat;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        selected: sel,
        selectedColor: accent,
        backgroundColor: const Color(0xFF151520),
        label: Text(label, style: TextStyle(color: sel ? Colors.white : Colors.white70, fontSize: 11)),
        onSelected: (_) => setState(() => _typeFilter = cat),
      ),
    );
  }
}

// ==================== SETTINGS ====================
class SettingsScreen extends StatefulWidget {
  final VoidState state;
  const SettingsScreen({super.key, required this.state});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with WidgetsBindingObserver {
  final Map<String, bool> _permStatus = {};
  bool _hasBiometric = false;
  bool _hasCredential = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.state.addListener(_onUpdate);
    _refreshPermissions();
    _refreshLockTypes();
  }

  Future<void> _refreshLockTypes() async {
    final types = await NativeBridge.getAvailableLockTypes();
    if (!mounted) return;
    setState(() {
      _hasBiometric = types['biometric'] ?? false;
      _hasCredential = types['credential'] ?? false;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.state.removeListener(_onUpdate);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissions();
    }
  }

  Future<void> _refreshPermissions() async {
    if (!Platform.isAndroid) return;
    try {
      final manage = await Permission.manageExternalStorage.isGranted;
      final storage = await Permission.storage.isGranted;
      final audio = await Permission.audio.isGranted;
      final videos = await Permission.videos.isGranted;
      final loc = await Permission.locationWhenInUse.isGranted;
      final nearby = await Permission.nearbyWifiDevices.isGranted;
      final cam = await Permission.camera.isGranted;
      final notif = await Permission.notification.isGranted;
      final install = await Permission.requestInstallPackages.isGranted;
      if (!mounted) return;
      setState(() {
        _permStatus['storage'] = manage || storage;
        _permStatus['media'] = audio || videos || storage;
        _permStatus['location'] = loc;
        _permStatus['nearby'] = nearby;
        _permStatus['camera'] = cam;
        _permStatus['notifications'] = notif;
        _permStatus['install'] = install;
      });
    } catch (_) {}
  }

  Future<void> _handlePermissionToggle(String key, bool wantOn, Permission perm) async {
    if (!wantOn) {
      await NativeBridge.openAppSettings();
      return;
    }
    if (key == 'storage') {
      await widget.state.checkAndRequestPermission(requestIfDenied: true);
    } else if (key == 'media') {
      await Permission.audio.request();
      await Permission.videos.request();
      await Permission.photos.request();
    } else {
      final res = await perm.request();
      if (res.isPermanentlyDenied) {
        await NativeBridge.openAppSettings();
      }
    }
    await _refreshPermissions();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final accent = s.accentColor;

    return VoidSubsystemShell(
      state: widget.state,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0E15),
        foregroundColor: Colors.white,
        title: Text('SETTINGS', style: TextStyle(color: accent, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.4)),
      ),
      body: ListView(
        children: [
          ListTile(
            leading: Icon(Icons.lock_rounded, color: s.appLockMode > 0 ? accent : Colors.white54),
            title: const Text('App Lock', style: TextStyle(color: Colors.white, fontSize: 14)),
            subtitle: Text(
              s.appLockMode == 0
                  ? 'Off (Deactivated)'
                  : (s.appLockMode == 1 ? 'Every Launch (Locks every time you open Void Space)' : 'Once Per Day (Locks only on first open each day)'),
              style: TextStyle(color: s.appLockMode > 0 ? accent : Colors.white54, fontSize: 12),
            ),
            trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
            onTap: () async {
              final picked = await showModalBottomSheet<int>(
                context: context,
                backgroundColor: const Color(0xFF101018),
                shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
                builder: (ctx) => SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                        child: Text('APP LOCK MODE', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2)),
                      ),
                      const Divider(color: Colors.white12),
                      ListTile(
                        dense: true,
                        title: const Text('Off (Deactivated)', style: TextStyle(color: Colors.white, fontSize: 13)),
                        trailing: s.appLockMode == 0 ? Icon(Icons.check_rounded, color: accent) : null,
                        onTap: () => Navigator.pop(ctx, 0),
                      ),
                      ListTile(
                        dense: true,
                        title: const Text('Every Launch', style: TextStyle(color: Colors.white, fontSize: 13)),
                        subtitle: const Text('Lock every time you close and reopen Void Space', style: TextStyle(color: Colors.white54, fontSize: 11)),
                        trailing: s.appLockMode == 1 ? Icon(Icons.check_rounded, color: accent) : null,
                        onTap: () => Navigator.pop(ctx, 1),
                      ),
                      ListTile(
                        dense: true,
                        title: const Text('Once Per Day', style: TextStyle(color: Colors.white, fontSize: 13)),
                        subtitle: const Text('Lock only on the first time you open Void Space each day', style: TextStyle(color: Colors.white54, fontSize: 11)),
                        trailing: s.appLockMode == 2 ? Icon(Icons.check_rounded, color: accent) : null,
                        onTap: () => Navigator.pop(ctx, 2),
                      ),
                    ],
                  ),
                ),
              );
              if (picked == null || picked == s.appLockMode) return;
              if (picked > 0) {
                final can = await NativeBridge.canAuthenticateDevice();
                if (!can) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Set up a screen lock or fingerprint in Android Settings first.')));
                  }
                  return;
                }
                final ok = await NativeBridge.authenticateDevice(title: 'Enable Void Space Lock');
                if (ok) {
                  s.setAppLockMode(picked);
                  s.markUnlockedToday();
                }
              } else {
                final ok = await NativeBridge.authenticateDevice(title: 'Disable Void Space Lock', lockType: s.appLockType);
                if (ok) s.setAppLockMode(0);
              }
            },
          ),
          if (s.appLockMode > 0)
            ListTile(
              leading: Icon(Icons.fingerprint_rounded, color: accent),
              title: const Text('Lock Method (Detected on Device)', style: TextStyle(color: Colors.white, fontSize: 14)),
              subtitle: Text(
                s.appLockType == 'biometric'
                    ? 'Biometric Only (Fingerprint / Face)'
                    : (s.appLockType == 'credential' ? 'Device PIN / Pattern / Password Only' : 'Any Available (Biometric + PIN/Pattern/Password)'),
                style: TextStyle(color: accent, fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
              onTap: () async {
                await _refreshLockTypes();
                if (!mounted) return;
                final picked = await showModalBottomSheet<String>(
                  context: context,
                  backgroundColor: const Color(0xFF101018),
                  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
                  builder: (ctx) => SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                          child: Text('CHOOSE LOCK METHOD', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2)),
                        ),
                        const Divider(color: Colors.white12),
                        if (_hasBiometric && _hasCredential)
                          ListTile(
                            dense: true,
                            leading: Icon(Icons.security_rounded, color: accent),
                            title: const Text('Biometric + PIN / Pattern / Password', style: TextStyle(color: Colors.white, fontSize: 13)),
                            trailing: s.appLockType == 'any' ? Icon(Icons.check_rounded, color: accent) : null,
                            onTap: () => Navigator.pop(ctx, 'any'),
                          ),
                        if (_hasBiometric)
                          ListTile(
                            dense: true,
                            leading: Icon(Icons.fingerprint_rounded, color: accent),
                            title: const Text('Biometric Only (Fingerprint / Face)', style: TextStyle(color: Colors.white, fontSize: 13)),
                            trailing: s.appLockType == 'biometric' ? Icon(Icons.check_rounded, color: accent) : null,
                            onTap: () => Navigator.pop(ctx, 'biometric'),
                          ),
                        if (_hasCredential)
                          ListTile(
                            dense: true,
                            leading: Icon(Icons.pin_rounded, color: accent),
                            title: const Text('PIN / Pattern / Password Only', style: TextStyle(color: Colors.white, fontSize: 13)),
                            trailing: s.appLockType == 'credential' ? Icon(Icons.check_rounded, color: accent) : null,
                            onTap: () => Navigator.pop(ctx, 'credential'),
                          ),
                        if (!_hasBiometric && !_hasCredential)
                          const Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('No screen lock or biometric enrolled in Android Settings.', style: TextStyle(color: Colors.white54, fontSize: 12)),
                          ),
                      ],
                    ),
                  ),
                );
                if (picked != null) {
                  s.setAppLockType(picked);
                }
              },
            ),
          ListTile(
            leading: Icon(Icons.dashboard_customize_rounded, color: accent),
            title: const Text('Customize Home Layout', style: TextStyle(color: Colors.white, fontSize: 14)),
            subtitle: const Text('Show/hide quick tiles, reorder sections, or reset layout', style: TextStyle(color: Colors.white54, fontSize: 12)),
            trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
            onTap: () => _showCustomizeHomeSheet(s, accent),
          ),
          SwitchListTile(
            activeColor: accent,
            title: const Text('Use Recycle Bin', style: TextStyle(color: Colors.white, fontSize: 14)),
            subtitle: const Text('Move deleted files to Recycle Bin so they can be restored or undone.', style: TextStyle(color: Colors.white54, fontSize: 12)),
            value: s.useRecycleBin,
            onChanged: s.toggleUseRecycleBin,
          ),
          SwitchListTile(
            activeColor: accent,
            title: const Text('Show Hidden Files', style: TextStyle(color: Colors.white, fontSize: 14)),
            subtitle: const Text('Display .dot files and hidden folders.', style: TextStyle(color: Colors.white54, fontSize: 12)),
            value: s.showHiddenFiles,
            onChanged: (_) => s.toggleHiddenFiles(),
          ),
          const Divider(color: Colors.white12),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Row(
              children: [
                Icon(Icons.verified_user_rounded, color: accent, size: 18),
                const SizedBox(width: 8),
                Text('PERMISSIONS', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 12, letterSpacing: 1.4)),
                const Spacer(),
                TextButton(
                  onPressed: NativeBridge.openAppSettings,
                  child: const Text('SYSTEM SETTINGS', style: TextStyle(color: Colors.white54, fontSize: 10)),
                ),
              ],
            ),
          ),
          _permTile(
            icon: Icons.folder_rounded,
            title: 'All Files Access',
            subtitle: 'File Manager, Recycle Bin, ZIP, Duplicate Finder',
            granted: _permStatus['storage'] ?? s.hasStoragePermission,
            accent: accent,
            onChanged: (v) => _handlePermissionToggle('storage', v, Permission.manageExternalStorage),
          ),
          _permTile(
            icon: Icons.perm_media_rounded,
            title: 'Media (Audio, Video & Photos)',
            subtitle: 'Void Vision, Void Sound & Image Viewer',
            granted: _permStatus['media'] ?? false,
            accent: accent,
            onChanged: (v) => _handlePermissionToggle('media', v, Permission.audio),
          ),
          _permTile(
            icon: Icons.location_on_rounded,
            title: 'Location',
            subtitle: 'Required by Android for Void Transfer Hotspot & Radar',
            granted: _permStatus['location'] ?? false,
            accent: accent,
            onChanged: (v) => _handlePermissionToggle('location', v, Permission.locationWhenInUse),
          ),
          _permTile(
            icon: Icons.wifi_tethering_rounded,
            title: 'Nearby Wi-Fi Devices',
            subtitle: 'Void Transfer Radar & Auto Hotspot',
            granted: _permStatus['nearby'] ?? false,
            accent: accent,
            onChanged: (v) => _handlePermissionToggle('nearby', v, Permission.nearbyWifiDevices),
          ),
          _permTile(
            icon: Icons.qr_code_scanner_rounded,
            title: 'Camera',
            subtitle: 'Scanning QR codes in Void Transfer',
            granted: _permStatus['camera'] ?? false,
            accent: accent,
            onChanged: (v) => _handlePermissionToggle('camera', v, Permission.camera),
          ),
          _permTile(
            icon: Icons.notifications_active_rounded,
            title: 'Notifications',
            subtitle: 'Void Sound lock-screen controls',
            granted: _permStatus['notifications'] ?? false,
            accent: accent,
            onChanged: (v) => _handlePermissionToggle('notifications', v, Permission.notification),
          ),
          _permTile(
            icon: Icons.android_rounded,
            title: 'Install Unknown Apps',
            subtitle: 'Installing APKs directly from File Manager',
            granted: _permStatus['install'] ?? false,
            accent: accent,
            onChanged: (v) => _handlePermissionToggle('install', v, Permission.requestInstallPackages),
          ),
          const Divider(color: Colors.white12),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('HOME SCREEN SHORTCUTS (FOLDER-FRIENDLY)', style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
                const SizedBox(height: 4),
                const Text(
                  'Pin any subsystem as a real home screen app icon so you can group them inside folders (unlike widgets).',
                  style: TextStyle(color: Colors.white54, fontSize: 11),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ('vision', 'Void Vision', Icons.play_circle_fill_rounded),
                    ('sound', 'Void Sound', Icons.music_note_rounded),
                    ('reader', 'Void Reader', Icons.menu_book_rounded),
                    ('transfer', 'Void Transfer', Icons.radar_rounded),
                    ('editor', 'Void Editor', Icons.code_rounded),
                  ].map((item) {
                    return ActionChip(
                      backgroundColor: const Color(0xFF14141F),
                      side: BorderSide(color: accent.withOpacity(0.45)),
                      avatar: Icon(item.$3, color: accent, size: 17),
                      label: Text(item.$2, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                      onPressed: () async {
                        final ok = await NativeBridge.pinHomeShortcut(item.$1, item.$2);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              ok
                                  ? 'Pin request sent for ${item.$2}!'
                                  : 'Your launcher does not support pinning shortcuts automatically.',
                            ),
                          ),
                        );
                      },
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          const Divider(color: Colors.white12),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF11111A),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: accent.withOpacity(0.45)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Image.asset('assets/app_icon.png', width: 38, height: 38),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('VOID SPACE v0.14', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 15, letterSpacing: 1.4)),
                          const Text('Offline All-in-One Utility Suite', style: TextStyle(color: Colors.white54, fontSize: 11)),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Void Space is an ad-free, offline-first file manager and media suite combining multi-tab file browsing, batch renaming, ZIP archives, and duplicate cleanup with dedicated features:\n\n'
                    '• Void Vision — Gesture video player with PiP floating window\n'
                    '• Void Sound — Background audio player with live visualizer, queue & favorites\n'
                    '• Void Reader — Native PDF reader with reading themes & voice reader\n'
                    '• Void Transfer — Local Wi-Fi Radar & View on PC web server\n'
                    '• Void Editor — Built-in text & code editor\n'
                    '• Void Note — Auto-saving quick scratchpad',
                    style: TextStyle(color: Colors.white70, fontSize: 12, height: 1.45),
                  ),
                  const Divider(color: Colors.white12, height: 22),
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: Image.asset('assets/twist_logo.png', height: 22, fit: BoxFit.contain),
                      ),
                      const SizedBox(width: 8),
                      const Text('Developer: ', style: TextStyle(color: Colors.white54, fontSize: 12)),
                      Text('Made by Tw1sT', style: TextStyle(color: accent, fontWeight: FontWeight.bold, fontSize: 12)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showCustomizeHomeSheet(VoidState s, Color accent) async {
    final sections = List<String>.from(s.homeSectionOrder);
    final tiles = List<String>.from(s.homeQuickTiles);
    const sectionLabels = {
      'quick': 'Quick Tiles Grid',
      'features': 'Features Accordion',
      'tools': 'Tools Accordion',
      'recent': 'Recent Files & Folders',
    };
    const allTileDefs = <(String id, String label)>[
      ('images', 'Images'),
      ('videos', 'Videos'),
      ('audio', 'Audio'),
      ('documents', 'Documents'),
      ('apks', 'APKs'),
      ('downloads', 'Downloads'),
      ('vision', 'Void Vision'),
      ('sound', 'Void Sound'),
      ('transfer', 'Void Transfer'),
      ('note', 'Void Note'),
    ];

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0E0E15),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setM) => SafeArea(
          child: SizedBox(
            height: 520,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
                  child: Row(
                    children: [
                      Icon(Icons.dashboard_customize_rounded, color: accent, size: 20),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('CUSTOMIZE HOME LAYOUT', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2))),
                      TextButton(
                        onPressed: () {
                          setM(() {
                            sections
                              ..clear()
                              ..addAll(['quick', 'features', 'tools', 'recent']);
                            tiles
                              ..clear()
                              ..addAll(['images', 'videos', 'audio', 'documents', 'apks', 'downloads']);
                          });
                          s.setHomeSectionOrder(sections);
                          s.setHomeQuickTiles(tiles);
                        },
                        child: const Text('RESET', style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold)),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text('DONE', style: TextStyle(color: accent, fontWeight: FontWeight.w900)),
                      ),
                    ],
                  ),
                ),
                const Divider(color: Colors.white12, height: 1),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(14),
                    children: [
                      const Text('TIP: YOU CAN ALSO LONG-PRESS & DRAG DIRECTLY ON HOME', style: TextStyle(color: Colors.white38, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 0.8)),
                      const SizedBox(height: 12),
                      const Text('SECTION ORDER (DRAG TO REORDER)', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.1)),
                      const SizedBox(height: 6),
                      ReorderableListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: sections.length,
                        onReorder: (o, n) {
                          setM(() {
                            if (n > o) n -= 1;
                            final m = sections.removeAt(o);
                            sections.insert(n, m);
                          });
                          s.setHomeSectionOrder(sections);
                        },
                        itemBuilder: (_, i) {
                          final key = sections[i];
                          return Card(
                            key: ValueKey('hsec_$key'),
                            color: const Color(0xFF14141F),
                            margin: const EdgeInsets.only(bottom: 6),
                            child: ListTile(
                              dense: true,
                              title: Text(sectionLabels[key] ?? key, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                              trailing: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle_rounded, color: Colors.white54)),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 14),
                      const Text('QUICK TILES ON HOME (TAP TO SHOW / HIDE)', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.1)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: allTileDefs.map((td) {
                          final active = tiles.contains(td.$1);
                          return FilterChip(
                            selected: active,
                            selectedColor: accent,
                            backgroundColor: const Color(0xFF151520),
                            label: Text(td.$2, style: TextStyle(color: active ? Colors.white : Colors.white70, fontSize: 11)),
                            onSelected: (v) {
                              setM(() {
                                if (v && !tiles.contains(td.$1)) {
                                  tiles.add(td.$1);
                                } else if (!v) {
                                  tiles.remove(td.$1);
                                }
                              });
                              s.setHomeQuickTiles(tiles);
                            },
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _permTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool granted,
    required Color accent,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      dense: true,
      activeColor: const Color(0xFF22C55E),
      secondary: Icon(icon, color: granted ? const Color(0xFF22C55E) : Colors.white54, size: 21),
      title: Text(title, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
      subtitle: Text(
        '$subtitle • ${granted ? "Granted" : "Off"}',
        style: TextStyle(color: granted ? const Color(0xFF22C55E) : Colors.white38, fontSize: 11),
      ),
      value: granted,
      onChanged: onChanged,
    );
  }
}
