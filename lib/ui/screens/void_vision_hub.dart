import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../engine/void_state.dart';
import '../../models/void_models.dart';
import '../../services/native_bridge.dart';
import '../widgets/media_folder_picker.dart';
import '../widgets/void_subsystem_shell.dart';
import 'mx_video_player_screen.dart';
import '../widgets/fast_scroll.dart';

class VoidVisionHub extends StatefulWidget {
  final VoidState state;
  const VoidVisionHub({super.key, required this.state});

  @override
  State<VoidVisionHub> createState() => _VoidVisionHubState();
}

class _VoidVisionHubState extends State<VoidVisionHub> with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  bool _loading = true;
  List<FileEntry> _videos = [];
  SortField _sort = SortField.date;
  bool _asc = false;
  String? _selectedFolder;
  bool _searching = false;
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    widget.state.addListener(_onUpdate);
    _loadFast(force: false);
  }

  @override
  void dispose() {
    widget.state.removeListener(_onUpdate);
    _tabCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  Future<void> _loadFast({bool force = false}) async {
    if (force) setState(() => _loading = true);
    final res = await widget.state.getVideosFast(forceRefresh: force);
    if (!mounted) return;
    _videos = res;
    _applySort();
    setState(() => _loading = false);
  }

  void _applySort() {
    _videos.sort((a, b) {
      int c;
      switch (_sort) {
        case SortField.name:
          c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          break;
        case SortField.size:
          c = a.size.compareTo(b.size);
          break;
        default:
          c = a.modified.compareTo(b.modified);
      }
      return _asc ? c : -c;
    });
  }

  List<FileEntry> get _filteredVideos {
    if (_query.isEmpty) return _videos;
    final q = _query.toLowerCase();
    return _videos.where((v) => v.name.toLowerCase().contains(q) || p.basename(p.dirname(v.path)).toLowerCase().contains(q)).toList();
  }

  void _play(List<FileEntry> list, int idx, {int startMs = 0}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MxVideoPlayerScreen(
          state: widget.state,
          playlist: list.map((e) => e.path).toList(),
          initialIndex: idx,
          initialPositionMs: startMs,
          accentColor: widget.state.accentColor,
        ),
      ),
    );
  }

  void _resumeLast() {
    final last = widget.state.lastVideoPath;
    if (last == null || !File(last).existsSync()) return;
    final idx = _videos.indexWhere((v) => v.path == last);
    if (idx >= 0) {
      _play(_videos, idx, startMs: widget.state.lastVideoPosMs);
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => MxVideoPlayerScreen(
            state: widget.state,
            playlist: [last],
            initialIndex: 0,
            initialPositionMs: widget.state.lastVideoPosMs,
            accentColor: widget.state.accentColor,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.state.accentColor;
    final hasLast = widget.state.lastVideoPath != null && File(widget.state.lastVideoPath!).existsSync();
    final filtered = _filteredVideos;

    return VoidSubsystemShell(
      state: widget.state,
      onSwipeBack: () {
        if (_selectedFolder != null) {
          setState(() => _selectedFolder = null);
        } else if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      },
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0E15),
        foregroundColor: Colors.white,
        title: _searching
            ? TextField(
                controller: _searchCtrl,
                autofocus: true,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                decoration: const InputDecoration(hintText: 'Search videos...', hintStyle: TextStyle(color: Colors.white38), border: InputBorder.none),
                onChanged: (v) => setState(() => _query = v.trim()),
              )
            : Text(
                _selectedFolder != null ? p.basename(_selectedFolder!) : 'VOID VISION',
                style: TextStyle(color: accent, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.5),
              ),
        leading: _selectedFolder != null
            ? IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => setState(() => _selectedFolder = null))
            : null,
        actions: [
          IconButton(
            icon: Icon(_searching ? Icons.close_rounded : Icons.search_rounded),
            onPressed: () {
              setState(() {
                _searching = !_searching;
                if (!_searching) {
                  _searchCtrl.clear();
                  _query = '';
                }
              });
            },
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.sort_rounded),
            color: const Color(0xFF14141F),
            onSelected: (v) {
              setState(() {
                if (v == 'name') {
                  _asc = _sort == SortField.name ? !_asc : true;
                  _sort = SortField.name;
                } else if (v == 'date') {
                  _asc = _sort == SortField.date ? !_asc : false;
                  _sort = SortField.date;
                } else if (v == 'size') {
                  _asc = _sort == SortField.size ? !_asc : false;
                  _sort = SortField.size;
                }
                _applySort();
              });
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'date', child: Text('Sort: Date ${_sort == SortField.date ? (_asc ? "↑" : "↓") : ""}', style: const TextStyle(color: Colors.white))),
              PopupMenuItem(value: 'name', child: Text('Sort: Name ${_sort == SortField.name ? (_asc ? "↑" : "↓") : ""}', style: const TextStyle(color: Colors.white))),
              PopupMenuItem(value: 'size', child: Text('Sort: Size ${_sort == SortField.size ? (_asc ? "↑" : "↓") : ""}', style: const TextStyle(color: Colors.white))),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.create_new_folder_outlined),
            tooltip: 'Add / Manage Folders (SD Card)',
            onPressed: () async {
              final changed = await showMediaFolderManagerSheet(context, widget.state, isVideo: true);
              if (changed) _loadFast(force: true);
            },
          ),
          IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: () => _loadFast(force: true)),
        ],
        bottom: _selectedFolder == null
            ? TabBar(
                controller: _tabCtrl,
                indicatorColor: accent,
                labelColor: accent,
                unselectedLabelColor: Colors.white54,
                tabs: const [
                  Tab(text: 'FOLDERS'),
                  Tab(text: 'ALL VIDEOS'),
                ],
              )
            : null,
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: accent))
          : _selectedFolder != null
              ? _buildVideoGrid(filtered.where((v) => p.dirname(v.path) == _selectedFolder).toList(), accent)
              : TabBarView(
                  controller: _tabCtrl,
                  children: [
                    _buildFoldersTab(filtered, accent),
                    _buildVideoGrid(filtered, accent),
                  ],
                ),
      floatingActionButton: hasLast
          ? FloatingActionButton.extended(
              backgroundColor: accent,
              foregroundColor: Colors.white,
              onPressed: _resumeLast,
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('RESUME', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1)),
            )
          : null,
    );
  }

  Widget _buildFoldersTab(List<FileEntry> list, Color accent) {
    final map = <String, List<FileEntry>>{};
    for (final v in list) {
      map.putIfAbsent(p.dirname(v.path), () => []).add(v);
    }
    final dirs = map.keys.toList()..sort((a, b) => p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase()));
    if (dirs.isEmpty) {
      return RefreshIndicator(
        color: accent,
        onRefresh: () => _loadFast(force: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: const [SizedBox(height: 180), Center(child: Text('No videos found. Pull down to refresh or tap + Folder.', style: TextStyle(color: Colors.white54)))],
        ),
      );
    }
    return RefreshIndicator(
      color: accent,
      onRefresh: () => _loadFast(force: true),
      child: FastScroll(color: accent, builder: (scroll) => ListView.separated(controller: scroll, 
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 84),
        itemCount: dirs.length,
        separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
        itemBuilder: (_, idx) {
          final dir = dirs[idx];
          return ListTile(
            leading: Icon(Icons.folder_rounded, color: accent, size: 32),
            title: Text(p.basename(dir), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
            subtitle: Text('${map[dir]!.length} video(s)', style: const TextStyle(color: Colors.white54, fontSize: 11)),
            trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
            onTap: () => setState(() => _selectedFolder = dir),
          );
        },
      )),
    );
  }

  Widget _buildVideoGrid(List<FileEntry> list, Color accent) {
    if (list.isEmpty) {
      return RefreshIndicator(
        color: accent,
        onRefresh: () => _loadFast(force: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: const [SizedBox(height: 180), Center(child: Text('No videos found. Pull down to refresh or tap + Folder.', style: TextStyle(color: Colors.white54)))],
        ),
      );
    }
    return RefreshIndicator(
      color: accent,
      onRefresh: () => _loadFast(force: true),
      child: FastScroll(color: accent, builder: (scroll) => GridView.builder(controller: scroll, 
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 84),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: 1.35,
      ),
      itemCount: list.length,
      itemBuilder: (_, idx) {
        final v = list[idx];
        return GestureDetector(
          onTap: () => _play(list, idx),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              fit: StackFit.expand,
              children: [
                VideoThumbBox(videoPath: v.path, accentColor: accent),
                Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black87],
                      stops: [0.45, 1.0],
                    ),
                  ),
                ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                    child: Text(formatBytes(v.size), style: const TextStyle(color: Colors.white70, fontSize: 10)),
                  ),
                ),
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 6,
                  child: Text(
                    v.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        );
      },
      )),
    );
  }
}

class VideoThumbBox extends StatefulWidget {
  final String videoPath;
  final Color accentColor;
  const VideoThumbBox({super.key, required this.videoPath, required this.accentColor});

  @override
  State<VideoThumbBox> createState() => _VideoThumbBoxState();
}

class _VideoThumbBoxState extends State<VideoThumbBox> {
  String? _thumbPath;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final t = await NativeBridge.getVideoThumbnail(widget.videoPath);
    if (mounted && t != null) setState(() => _thumbPath = t);
  }

  @override
  Widget build(BuildContext context) {
    if (_thumbPath != null && File(_thumbPath!).existsSync()) {
      return Image.file(File(_thumbPath!), fit: BoxFit.cover);
    }
    return Container(
      color: const Color(0xFF14141F),
      child: Center(child: Icon(Icons.play_circle_fill_rounded, color: widget.accentColor.withOpacity(0.75), size: 38)),
    );
  }
}
