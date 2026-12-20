import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../engine/void_state.dart';
import '../../models/void_models.dart';
import '../widgets/void_subsystem_shell.dart';

class DuplicateImageFinderScreen extends StatefulWidget {
  final VoidState state;
  const DuplicateImageFinderScreen({super.key, required this.state});

  @override
  State<DuplicateImageFinderScreen> createState() => _DuplicateImageFinderScreenState();
}

class _DuplicateImageFinderScreenState extends State<DuplicateImageFinderScreen> {
  bool _scanning = true;
  bool _allFilesMode = false; // false = Images Only, true = All Files (Videos, APKs, Docs, ZIPs, etc.)
  int _scannedCount = 0;
  List<List<FileEntry>> _groups = [];
  final Set<String> _markedForDelete = {};

  @override
  void initState() {
    super.initState();
    _scanDuplicates();
  }

  Future<List<FileEntry>> _collectCandidates() async {
    if (!_allFilesMode) {
      return widget.state.scanCategory(FileCategory.image, maxResults: 1500);
    }
    final all = <FileEntry>[];
    for (final cat in [
      FileCategory.image,
      FileCategory.video,
      FileCategory.audio,
      FileCategory.document,
      FileCategory.apk,
      FileCategory.archive,
    ]) {
      all.addAll(await widget.state.scanCategory(cat, maxResults: 600));
    }
    return all;
  }

  Future<void> _scanDuplicates() async {
    setState(() {
      _scanning = true;
      _scannedCount = 0;
      _groups = [];
      _markedForDelete.clear();
    });

    final candidates = await _collectCandidates();
    // 1. Pre-group by exact file size (instant filter)
    final bySize = <int, List<FileEntry>>{};
    for (final img in candidates) {
      if (img.size <= 0) continue;
      bySize.putIfAbsent(img.size, () => []).add(img);
    }

    // 2. Stage 1 fast partial hash (first 64 KB) -> Stage 2 full SHA-256 only for matches!
    final byPartial = <String, List<FileEntry>>{};
    for (final bucket in bySize.values) {
      if (bucket.length < 2) continue;
      for (final img in bucket) {
        try {
          final raf = await File(img.path).open();
          final head = await raf.read(65536);
          await raf.close();
          final key = '${img.size}_${sha256.convert(head)}';
          byPartial.putIfAbsent(key, () => []).add(img);
          _scannedCount++;
        } catch (_) {}
      }
    }

    final byHash = <String, List<FileEntry>>{};
    for (final bucket in byPartial.values) {
      if (bucket.length < 2) continue;
      for (final img in bucket) {
        try {
          final digest = await sha256.bind(File(img.path).openRead()).first;
          byHash.putIfAbsent(digest.toString(), () => []).add(img);
        } catch (_) {}
      }
    }

    final found = byHash.values.where((g) => g.length > 1).toList()
      ..sort((a, b) => (b.first.size * b.length).compareTo(a.first.size * a.length));

    if (!mounted) return;
    setState(() {
      _groups = found;
      _scanning = false;
    });
  }

  void _autoSelectKeepFirst() {
    setState(() {
      _markedForDelete.clear();
      for (final g in _groups) {
        for (int i = 1; i < g.length; i++) {
          _markedForDelete.add(g[i].path);
        }
      }
    });
  }

  Future<void> _deleteSelected() async {
    if (_markedForDelete.isEmpty) return;
    final msg = await widget.state.deletePaths(_markedForDelete.toList());
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    await _scanDuplicates();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.state.accentColor;
    int reclaimBytes = 0;
    for (final g in _groups) {
      for (final f in g) {
        if (_markedForDelete.contains(f.path)) reclaimBytes += f.size;
      }
    }

    return VoidSubsystemShell(
      state: widget.state,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0E15),
        foregroundColor: Colors.white,
        title: Text('DUPLICATE FINDER', style: TextStyle(color: accent, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.3)),
        actions: [
          if (_groups.isNotEmpty)
            TextButton(
              onPressed: _autoSelectKeepFirst,
              child: Text('AUTO-SELECT', style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.bold)),
            ),
          IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _scanDuplicates),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Row(
              children: [
                ChoiceChip(
                  selected: !_allFilesMode,
                  selectedColor: accent,
                  backgroundColor: const Color(0xFF151520),
                  label: Text('Images', style: TextStyle(color: !_allFilesMode ? Colors.white : Colors.white70, fontSize: 12)),
                  onSelected: (_) {
                    if (_allFilesMode) {
                      setState(() => _allFilesMode = false);
                      _scanDuplicates();
                    }
                  },
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  selected: _allFilesMode,
                  selectedColor: accent,
                  backgroundColor: const Color(0xFF151520),
                  label: Text('All Files (Videos, APKs, Docs, ZIP)', style: TextStyle(color: _allFilesMode ? Colors.white : Colors.white70, fontSize: 12)),
                  onSelected: (_) {
                    if (!_allFilesMode) {
                      setState(() => _allFilesMode = true);
                      _scanDuplicates();
                    }
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: _scanning
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: accent),
                        const SizedBox(height: 12),
                        Text('Hashing duplicate candidates ($_scannedCount)...', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                      ],
                    ),
                  )
                : _groups.isEmpty
                    ? Center(child: Text(_allFilesMode ? 'No duplicate files found!' : 'No duplicate images found!', style: const TextStyle(color: Colors.white54)))
                    : Column(
                        children: [
                          Expanded(
                            child: ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: _groups.length,
                        itemBuilder: (_, gIdx) {
                          final group = _groups[gIdx];
                          return Container(
                            margin: const EdgeInsets.only(bottom: 14),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF11111A),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: Colors.white10),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'GROUP #${gIdx + 1}  •  ${group.length} copies  •  ${formatBytes(group.first.size)} each',
                                  style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 8),
                                SizedBox(
                                  height: 150,
                                  child: ListView.separated(
                                    scrollDirection: Axis.horizontal,
                                    itemCount: group.length,
                                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                                    itemBuilder: (_, idx) {
                                      final item = group[idx];
                                      final marked = _markedForDelete.contains(item.path);
                                      return GestureDetector(
                                        onTap: () {
                                          setState(() {
                                            if (marked) {
                                              _markedForDelete.remove(item.path);
                                            } else {
                                              _markedForDelete.add(item.path);
                                            }
                                          });
                                        },
                                        child: Container(
                                          width: 126,
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(10),
                                            border: Border.all(color: marked ? Colors.redAccent : const Color(0xFF22C55E), width: 2),
                                          ),
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(8),
                                            child: Stack(
                                              fit: StackFit.expand,
                                              children: [
                                                Image.file(File(item.path), fit: BoxFit.cover, cacheWidth: 200),
                                                Container(
                                                  decoration: const BoxDecoration(
                                                    gradient: LinearGradient(
                                                      begin: Alignment.topCenter,
                                                      end: Alignment.bottomCenter,
                                                      colors: [Colors.black45, Colors.transparent, Colors.black87],
                                                    ),
                                                  ),
                                                ),
                                                Positioned(
                                                  top: 4,
                                                  right: 4,
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: marked ? Colors.redAccent : const Color(0xFF22C55E),
                                                      borderRadius: BorderRadius.circular(6),
                                                    ),
                                                    child: Text(
                                                      marked ? 'DELETE' : 'KEEP',
                                                      style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w900),
                                                    ),
                                                  ),
                                                ),
                                                Positioned(
                                                  left: 6,
                                                  right: 6,
                                                  bottom: 4,
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                                                      Text(p.basename(p.dirname(item.path)), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60, fontSize: 9)),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    if (_markedForDelete.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.all(14),
                        color: const Color(0xFF101018),
                        child: SizedBox(
                          width: double.infinity,
                          height: 46,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
                            icon: const Icon(Icons.delete_outline_rounded),
                            label: Text(
                              'DELETE ${_markedForDelete.length} DUPLICATE(S) (${formatBytes(reclaimBytes)})',
                              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12),
                            ),
                            onPressed: _deleteSelected,
                          ),
                        ),
                      ),
                  ],
                ),
          ),
        ],
      ),
    );
  }
}
