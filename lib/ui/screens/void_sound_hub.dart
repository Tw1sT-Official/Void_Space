import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import '../../engine/void_state.dart';
import '../../models/void_models.dart';
import '../../services/native_bridge.dart';
import '../widgets/media_folder_picker.dart';
import '../widgets/void_subsystem_shell.dart';
import 'audio_player_screen.dart';
import '../widgets/fast_scroll.dart';

class VoidSoundHub extends StatefulWidget {
  final VoidState state;
  const VoidSoundHub({super.key, required this.state});

  @override
  State<VoidSoundHub> createState() => _VoidSoundHubState();
}

class _VoidSoundHubState extends State<VoidSoundHub> with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  bool _loading = true;
  List<FileEntry> _tracks = [];
  SortField _sort = SortField.name;
  bool _asc = true;
  String? _selectedFolder;
  bool _searching = false;
  final _searchCtrl = TextEditingController();
  String _query = '';

  Map<String, dynamic> _nowPlaying = {};
  Timer? _statusTimer;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 4, vsync: this);
    widget.state.addListener(_onUpdate);
    _requestNotifPermission();
    _loadFast(force: false);
    _pollStatus();
    _statusTimer = Timer.periodic(const Duration(seconds: 1), (_) => _pollStatus());
  }

  @override
  void dispose() {
    widget.state.removeListener(_onUpdate);
    _statusTimer?.cancel();
    _tabCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  Future<void> _requestNotifPermission() async {
    if (Platform.isAndroid) {
      await Permission.notification.request();
    }
  }

  Future<void> _pollStatus() async {
    final st = await NativeBridge.audioStatus();
    if (mounted) setState(() => _nowPlaying = st);
  }

  Future<void> _loadFast({bool force = false}) async {
    if (force) setState(() => _loading = true);
    final res = await widget.state.getAudioFast(forceRefresh: force);
    if (!mounted) return;
    _tracks = res;
    _applySort();
    setState(() => _loading = false);
  }

  void _applySort() {
    _tracks.sort((a, b) {
      int c;
      switch (_sort) {
        case SortField.date:
          c = a.modified.compareTo(b.modified);
          break;
        case SortField.size:
          c = a.size.compareTo(b.size);
          break;
        default:
          c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      }
      return _asc ? c : -c;
    });
  }

  List<FileEntry> get _filteredTracks {
    if (_query.isEmpty) return _tracks;
    final q = _query.toLowerCase();
    return _tracks.where((t) => t.name.toLowerCase().contains(q) || p.basename(p.dirname(t.path)).toLowerCase().contains(q)).toList();
  }

  void _openPlayer(List<FileEntry> list, int idx, {int startMs = 0}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AudioPlayerScreen(
          state: widget.state,
          playlist: list.map((e) => e.path).toList(),
          initialIndex: idx,
          initialPositionMs: startMs,
          accentColor: widget.state.accentColor,
        ),
      ),
    ).then((_) => _pollStatus());
  }

  void _resumeLast() {
    final last = widget.state.lastAudioPath;
    if (last == null || !File(last).existsSync()) return;
    final idx = _tracks.indexWhere((t) => t.path == last);
    if (idx >= 0) {
      _openPlayer(_tracks, idx, startMs: widget.state.lastAudioPosMs);
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => AudioPlayerScreen(
            state: widget.state,
            playlist: [last],
            initialIndex: 0,
            initialPositionMs: widget.state.lastAudioPosMs,
            accentColor: widget.state.accentColor,
          ),
        ),
      );
    }
  }

  Future<void> _showQueueSheet() async {
    final accent = widget.state.accentColor;
    var queue = await NativeBridge.audioGetQueue();
    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(Icons.queue_music_rounded, color: accent),
                  const SizedBox(width: 8),
                  Expanded(child: Text('UP NEXT QUEUE (${queue.length})', style: TextStyle(color: accent, fontWeight: FontWeight.w900, letterSpacing: 1.2))),
                  if (queue.isNotEmpty)
                    TextButton(
                      onPressed: () async {
                        await NativeBridge.audioClearQueue();
                        queue = [];
                        setModal(() {});
                      },
                      child: const Text('CLEAR', style: TextStyle(color: Colors.white54, fontSize: 11)),
                    ),
                ],
              ),
              const Divider(color: Colors.white12),
              if (queue.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Text('Queue is empty. Tap ⋮ on any track to add it to Queue.', style: TextStyle(color: Colors.white54, fontSize: 12)),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: queue.length,
                    itemBuilder: (_, i) => ListTile(
                      dense: true,
                      leading: Text('${i + 1}', style: TextStyle(color: accent, fontWeight: FontWeight.bold)),
                      title: Text(p.basenameWithoutExtension(queue[i]), style: const TextStyle(color: Colors.white, fontSize: 13), overflow: TextOverflow.ellipsis),
                      trailing: IconButton(
                        icon: const Icon(Icons.close, color: Colors.white38, size: 18),
                        onPressed: () async {
                          await NativeBridge.audioRemoveFromQueue(i);
                          queue = await NativeBridge.audioGetQueue();
                          setModal(() {});
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.state.accentColor;
    final activePath = _nowPlaying['path'] as String?;
    final activePlaying = (_nowPlaying['isPlaying'] as bool?) ?? false;
    final queueSize = (_nowPlaying['queueSize'] as num?)?.toInt() ?? 0;
    final hasLast = widget.state.lastAudioPath != null && File(widget.state.lastAudioPath!).existsSync();
    final filtered = _filteredTracks;
    final favs = filtered.where((t) => widget.state.favoriteAudioPaths.contains(t.path)).toList();
    final byPath = {for (final t in filtered) t.path: t};
    final recents = widget.state.recentAudioPaths
        .where((path) => byPath.containsKey(path))
        .map((path) => byPath[path]!)
        .toList();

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
                decoration: const InputDecoration(hintText: 'Search music...', hintStyle: TextStyle(color: Colors.white38), border: InputBorder.none),
                onChanged: (v) => setState(() => _query = v.trim()),
              )
            : Text(
                _selectedFolder != null ? p.basename(_selectedFolder!) : 'VOID SOUND',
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
          IconButton(
            icon: Badge(
              isLabelVisible: queueSize > 0,
              label: Text('$queueSize'),
              backgroundColor: accent,
              child: const Icon(Icons.queue_music_rounded),
            ),
            tooltip: 'Up Next Queue',
            onPressed: _showQueueSheet,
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
              PopupMenuItem(value: 'name', child: Text('Sort: Name ${_sort == SortField.name ? (_asc ? "↑" : "↓") : ""}', style: const TextStyle(color: Colors.white))),
              PopupMenuItem(value: 'date', child: Text('Sort: Date ${_sort == SortField.date ? (_asc ? "↑" : "↓") : ""}', style: const TextStyle(color: Colors.white))),
              PopupMenuItem(value: 'size', child: Text('Sort: Size ${_sort == SortField.size ? (_asc ? "↑" : "↓") : ""}', style: const TextStyle(color: Colors.white))),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.create_new_folder_outlined),
            tooltip: 'Add / Manage Folders (SD Card)',
            onPressed: () async {
              final changed = await showMediaFolderManagerSheet(context, widget.state, isVideo: false);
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
                  Tab(text: 'ALL'),
                  Tab(text: 'RECENT'),
                  Tab(text: 'FAVORITES'),
                  Tab(text: 'ALBUMS'),
                ],
              )
            : null,
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? Center(child: CircularProgressIndicator(color: accent))
                : _selectedFolder != null
                    ? _buildTrackList(filtered.where((t) => p.dirname(t.path) == _selectedFolder).toList(), accent)
                    : TabBarView(
                        controller: _tabCtrl,
                        children: [
                          RefreshIndicator(color: accent, onRefresh: () => _loadFast(force: true), child: _buildTrackList(filtered, accent)),
                          RefreshIndicator(
                            color: accent,
                            onRefresh: () => _loadFast(force: true),
                            child: recents.isEmpty
                                ? ListView(
                                    physics: const AlwaysScrollableScrollPhysics(),
                                    children: const [SizedBox(height: 180), Center(child: Text('No recently played tracks yet.', style: TextStyle(color: Colors.white54)))],
                                  )
                                : _buildTrackList(recents, accent),
                          ),
                          RefreshIndicator(
                            color: accent,
                            onRefresh: () => _loadFast(force: true),
                            child: favs.isEmpty
                                ? ListView(
                                    physics: const AlwaysScrollableScrollPhysics(),
                                    children: const [SizedBox(height: 180), Center(child: Text('No favorite tracks yet. Tap ♥ on any song.', style: TextStyle(color: Colors.white54)))],
                                  )
                                : _buildTrackList(favs, accent),
                          ),
                          RefreshIndicator(color: accent, onRefresh: () => _loadFast(force: true), child: _buildFolderList(filtered, accent)),
                        ],
                      ),
          ),
          if (activePath != null)
            GestureDetector(
              onTap: () {
                final idx = _tracks.indexWhere((t) => t.path == activePath);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AudioPlayerScreen(
                      state: widget.state,
                      playlist: idx >= 0 ? _tracks.map((e) => e.path).toList() : [activePath],
                      initialIndex: idx >= 0 ? idx : 0,
                      attachToRunning: true,
                      accentColor: accent,
                    ),
                  ),
                );
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF13131E),
                  border: Border(top: BorderSide(color: accent.withOpacity(0.6))),
                ),
                child: Row(
                  children: [
                    Icon(Icons.album_rounded, color: accent, size: 28),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        p.basenameWithoutExtension(activePath),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                    IconButton(
                      icon: Icon(activePlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: accent),
                      onPressed: () async {
                        await NativeBridge.audioToggle();
                        _pollStatus();
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.skip_next_rounded, color: Colors.white70),
                      onPressed: () async {
                        await NativeBridge.audioNext();
                        _pollStatus();
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.stop_rounded, color: Colors.redAccent),
                      tooltip: 'Stop Background Playback',
                      onPressed: () async {
                        await NativeBridge.audioStop();
                        _pollStatus();
                      },
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: (activePath == null && hasLast)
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

  Widget _buildTrackList(List<FileEntry> list, Color accent) {
    if (list.isEmpty) {
      return const Center(child: Text('No audio files found.', style: TextStyle(color: Colors.white54)));
    }
    return FastScroll(color: accent, builder: (scroll) => ListView.separated(controller: scroll, 
      padding: const EdgeInsets.only(bottom: 84),
      itemCount: list.length,
      separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
      itemBuilder: (_, idx) {
        final t = list[idx];
        final isFav = widget.state.favoriteAudioPaths.contains(t.path);
        return ListTile(
          leading: CircleAvatar(
            backgroundColor: accent.withOpacity(0.18),
            child: Icon(Icons.music_note_rounded, color: accent, size: 20),
          ),
          title: Text(p.basenameWithoutExtension(t.name), style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
          subtitle: Text('${formatBytes(t.size)} • ${p.basename(p.dirname(t.path))}', style: const TextStyle(color: Colors.white38, fontSize: 11)),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: Icon(isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: isFav ? accent : Colors.white38, size: 19),
                onPressed: () => widget.state.toggleFavoriteAudio(t.path),
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert_rounded, color: Colors.white38, size: 19),
                color: const Color(0xFF14141F),
                onSelected: (v) async {
                  if (v == 'next') {
                    await NativeBridge.audioAddToQueue(t.path, playNext: true);
                    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Added to Play Next')));
                    _pollStatus();
                  } else if (v == 'queue') {
                    await NativeBridge.audioAddToQueue(t.path, playNext: false);
                    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Added to Queue')));
                    _pollStatus();
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'next', child: Row(children: [Icon(Icons.playlist_play_rounded, color: accent, size: 18), const SizedBox(width: 8), const Text('Play Next', style: TextStyle(color: Colors.white))])),
                  PopupMenuItem(value: 'queue', child: Row(children: [Icon(Icons.add_to_queue_rounded, color: accent, size: 18), const SizedBox(width: 8), const Text('Add to Queue', style: TextStyle(color: Colors.white))])),
                ],
              ),
            ],
          ),
          onTap: () => _openPlayer(list, idx),
        );
      },
    ));
  }

  Widget _buildFolderList(List<FileEntry> list, Color accent) {
    final map = <String, List<FileEntry>>{};
    for (final t in list) {
      map.putIfAbsent(p.dirname(t.path), () => []).add(t);
    }
    final dirs = map.keys.toList()..sort((a, b) => p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase()));
    if (dirs.isEmpty) {
      return const Center(child: Text('No audio folders found.', style: TextStyle(color: Colors.white54)));
    }
    return FastScroll(color: accent, builder: (scroll) => ListView.separated(controller: scroll, 
      itemCount: dirs.length,
      separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
      itemBuilder: (_, idx) {
        final dir = dirs[idx];
        return ListTile(
          leading: Icon(Icons.folder_rounded, color: accent, size: 30),
          title: Text(p.basename(dir), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
          subtitle: Text('${map[dir]!.length} track(s)', style: const TextStyle(color: Colors.white54, fontSize: 11)),
          trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
          onTap: () => setState(() => _selectedFolder = dir),
        );
      },
    ));
  }
}
