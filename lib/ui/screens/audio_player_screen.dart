import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import '../../engine/void_state.dart';
import '../../models/void_models.dart';
import '../../services/native_bridge.dart';
import '../widgets/media_folder_picker.dart';

class AudioPlayerScreen extends StatefulWidget {
  final VoidState? state;
  final List<String> playlist;
  final int initialIndex;
  final int initialPositionMs;
  final bool attachToRunning;
  final Color accentColor;

  const AudioPlayerScreen({
    super.key,
    this.state,
    required this.playlist,
    required this.initialIndex,
    this.initialPositionMs = 0,
    this.attachToRunning = false,
    required this.accentColor,
  });

  @override
  State<AudioPlayerScreen> createState() => _AudioPlayerScreenState();
}

class _AudioPlayerScreenState extends State<AudioPlayerScreen> with SingleTickerProviderStateMixin {
  late AnimationController _discAnim;
  Timer? _statusTimer;
  StreamSubscription<List<double>>? _fftSub;

  bool _isPlaying = false;
  int _posMs = 0;
  int _durMs = 1;
  String _currentPath = '';
  int _loopMode = 0; // 0 = No Loop, 1 = Loop All, 2 = Loop 1 File
  bool _shuffle = false;
  int _queueSize = 0;
  List<String> _activePlaylist = [];
  List<String> _playedHistory = [];
  String? _embeddedArtPath;
  String? _embeddedArtForTrack;
  Timer? _sleepTimer;
  int _sleepRemainingSec = 0;

  // Real Native Audio FX State
  bool _eqEnabled = false;
  String _eqPreset = 'Flat';
  List<int> _eqBands = [0, 0, 0, 0, 0]; // 60Hz, 230Hz, 910Hz, 3.6kHz, 14kHz (-1500..1500 mB)
  int _bassBoost = 0; // 0..1000
  int _virtualizer = 0; // 0..1000

  static const Map<String, List<int>> _eqPresets = {
    'Flat': [0, 0, 0, 0, 0],
    'Bass Boost': [900, 650, 100, 0, 150],
    'Rock': [600, 250, -150, 350, 700],
    'Pop': [-150, 350, 550, 300, -100],
    'Jazz': [350, 150, -150, 250, 450],
    'Vocal': [-300, 150, 650, 550, 150],
    'Electronic': [750, 300, -100, 450, 800],
  };

  // 32 slim audio-reactive bands + peak caps
  final List<double> _fftBands = List<double>.filled(32, 0.04);
  final List<double> _peaks = List<double>.filled(32, 0.04);

  // 0=Equalizer, 1=Vinyl Disc, 2=Pulse Ring, 3=Album Art, 4=Lyrics
  late int _visMode;

  @override
  void initState() {
    super.initState();
    _visMode = (widget.state?.audioVisualizerMode ?? 0).clamp(0, 4);
    _discAnim = AnimationController(vsync: this, duration: const Duration(seconds: 5));
    _currentPath = widget.playlist[widget.initialIndex.clamp(0, widget.playlist.length - 1)];

    _initAudio();
    _loadEqState();
    _statusTimer = Timer.periodic(const Duration(milliseconds: 500), (_) => _syncStatus());
    _fftSub = NativeBridge.fftStream.listen((bands) {
      if (!mounted || bands.length != 32) return;
      for (int i = 0; i < 32; i++) {
        final smoothed = max(bands[i], _fftBands[i] * 0.72);
        _fftBands[i] = smoothed;
        if (smoothed >= _peaks[i]) {
          _peaks[i] = smoothed;
        } else {
          _peaks[i] = max(0.04, _peaks[i] - 0.025);
        }
      }
      if (_visMode == 0 || _visMode == 2) {
        setState(() {});
      }
    });
  }

  Future<void> _loadEqState() async {
    final m = await NativeBridge.audioGetEq();
    if (!mounted || m.isEmpty) return;
    setState(() {
      _eqEnabled = (m['enabled'] as bool?) ?? false;
      _eqPreset = (m['preset'] as String?) ?? 'Flat';
      final b = (m['bands'] as List?)?.map((e) => (e as num).toInt()).toList();
      if (b != null && b.length >= 5) _eqBands = b.sublist(0, 5);
      _bassBoost = (m['bassBoost'] as num?)?.toInt() ?? 0;
      _virtualizer = (m['virtualizer'] as num?)?.toInt() ?? 0;
    });
  }

  Future<void> _pushEq() async {
    await NativeBridge.audioSetEq(
      enabled: _eqEnabled,
      preset: _eqPreset,
      bands: _eqBands,
      bassBoost: _bassBoost,
      virtualizer: _virtualizer,
    );
  }

  Future<void> _initAudio() async {
    if (Platform.isAndroid) {
      await Permission.notification.request();
      await Permission.microphone.request();
    }
    if (!widget.attachToRunning) {
      await NativeBridge.audioPlay(widget.playlist, widget.initialIndex, seekMs: widget.initialPositionMs);
    }
    await _syncStatus();
  }

  Future<void> _syncStatus() async {
    final st = await NativeBridge.audioStatus();
    if (!mounted || st.isEmpty) return;
    final path = (st['path'] as String?) ?? _currentPath;
    final pos = (st['positionMs'] as num?)?.toInt() ?? 0;
    final dur = (st['durationMs'] as num?)?.toInt() ?? 1;
    final playing = (st['isPlaying'] as bool?) ?? false;

    if (playing && !_discAnim.isAnimating) {
      _discAnim.repeat();
    } else if (!playing && _discAnim.isAnimating) {
      _discAnim.stop();
    }

    if (path.isNotEmpty) {
      widget.state?.saveAudioResume(path, pos);
      if (_embeddedArtForTrack != path) {
        _embeddedArtForTrack = path;
        _embeddedArtPath = null;
        NativeBridge.audioGetEmbeddedArt(path).then((art) {
          if (mounted && _currentPath == path && art != null && art.isNotEmpty) {
            setState(() => _embeddedArtPath = art);
          }
        });
      }
    }

    final pl = (st['playlist'] as List?)?.map((e) => e.toString()).toList();
    final hist = (st['playedHistory'] as List?)?.map((e) => e.toString()).toList();

    setState(() {
      _currentPath = path;
      _posMs = pos;
      _durMs = dur > 0 ? dur : 1;
      _isPlaying = playing;
      _loopMode = (st['loopMode'] as num?)?.toInt() ?? _loopMode;
      _shuffle = (st['shuffle'] as bool?) ?? _shuffle;
      _queueSize = (st['queueSize'] as num?)?.toInt() ?? _queueSize;
      if (pl != null && pl.isNotEmpty) _activePlaylist = pl;
      if (hist != null) _playedHistory = hist;
    });
  }

  Future<void> _cycleLoopMode() async {
    final next = (_loopMode + 1) % 3;
    setState(() => _loopMode = next);
    await NativeBridge.audioSetModes(loopMode: next, shuffle: _shuffle);
    if (!mounted) return;
    final label = next == 0 ? 'Loop: Off' : (next == 1 ? 'Loop: All Files' : 'Loop: 1 File');
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(label), duration: const Duration(milliseconds: 900)));
  }

  Future<void> _showQueueAndPlaylistSheet() async {
    final accent = widget.accentColor;
    var queue = await NativeBridge.audioGetQueue();
    final playlist = _activePlaylist.isNotEmpty ? _activePlaylist : widget.playlist;
    final played = _playedHistory;
    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => DefaultTabController(
          length: 3,
          child: SafeArea(
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.62,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 4),
                    child: Row(
                      children: [
                        Icon(Icons.queue_music_rounded, color: accent, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text('QUEUE & PLAYLIST', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2)),
                        ),
                        if (queue.isNotEmpty)
                          TextButton(
                            onPressed: () async {
                              await NativeBridge.audioClearQueue();
                              queue = [];
                              setModal(() {});
                              _syncStatus();
                            },
                            child: const Text('CLEAR QUEUE', style: TextStyle(color: Colors.white54, fontSize: 11)),
                          ),
                      ],
                    ),
                  ),
                  TabBar(
                    indicatorColor: accent,
                    labelColor: accent,
                    unselectedLabelColor: Colors.white54,
                    tabs: [
                      Tab(text: 'QUEUE (${queue.length})'),
                      Tab(text: 'PLAYED (${played.length})'),
                      Tab(text: 'LIST (${playlist.length})'),
                    ],
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        // Queue
                        queue.isEmpty
                            ? const Center(child: Text('No queued songs yet.\nTap ⋮ on a song in Void Sound to queue it.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white54, fontSize: 12)))
                            : ListView.separated(
                                itemCount: queue.length,
                                separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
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
                                      _syncStatus();
                                    },
                                  ),
                                ),
                              ),
                        // Played History
                        played.isEmpty
                            ? const Center(child: Text('No played songs yet.', style: TextStyle(color: Colors.white54, fontSize: 12)))
                            : ListView.separated(
                                itemCount: played.length,
                                separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
                                itemBuilder: (_, i) {
                                  final track = played[i];
                                  final isNow = track == _currentPath;
                                  return ListTile(
                                    dense: true,
                                    leading: Icon(isNow ? Icons.graphic_eq_rounded : Icons.history_rounded, color: isNow ? accent : Colors.white38, size: 19),
                                    title: Text(p.basenameWithoutExtension(track), style: TextStyle(color: isNow ? accent : Colors.white, fontSize: 13, fontWeight: isNow ? FontWeight.bold : FontWeight.normal), overflow: TextOverflow.ellipsis),
                                    onTap: () async {
                                      Navigator.pop(ctx);
                                      final idx = playlist.indexOf(track);
                                      if (idx >= 0) {
                                        await NativeBridge.audioPlay(playlist, idx);
                                      } else {
                                        await NativeBridge.audioPlay([track], 0);
                                      }
                                      await _syncStatus();
                                    },
                                  );
                                },
                              ),
                        // Full Active Playlist
                        playlist.isEmpty
                            ? const Center(child: Text('Playlist is empty.', style: TextStyle(color: Colors.white54, fontSize: 12)))
                            : ListView.separated(
                                itemCount: playlist.length,
                                separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
                                itemBuilder: (_, i) {
                                  final track = playlist[i];
                                  final isNow = track == _currentPath;
                                  return ListTile(
                                    dense: true,
                                    leading: isNow
                                        ? Icon(Icons.play_arrow_rounded, color: accent, size: 20)
                                        : Text('${i + 1}', style: const TextStyle(color: Colors.white38, fontSize: 11)),
                                    title: Text(p.basenameWithoutExtension(track), style: TextStyle(color: isNow ? accent : Colors.white, fontSize: 13, fontWeight: isNow ? FontWeight.bold : FontWeight.normal), overflow: TextOverflow.ellipsis),
                                    onTap: () async {
                                      Navigator.pop(ctx);
                                      await NativeBridge.audioPlay(playlist, i);
                                      await _syncStatus();
                                    },
                                  );
                                },
                              ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _fftSub?.cancel();
    _statusTimer?.cancel();
    _discAnim.dispose();
    super.dispose();
  }

  void _setVisMode(int mode) {
    setState(() => _visMode = mode.clamp(0, 4));
    widget.state?.setAudioVisualizerMode(_visMode);
  }

  void _setSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    if (minutes <= 0) {
      setState(() => _sleepRemainingSec = 0);
      return;
    }
    setState(() => _sleepRemainingSec = minutes * 60);
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (t) async {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_sleepRemainingSec <= 1) {
        t.cancel();
        setState(() => _sleepRemainingSec = 0);
        await NativeBridge.audioStop();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sleep timer ended — playback stopped.')));
        }
      } else {
        setState(() => _sleepRemainingSec--);
      }
    });
  }

  void _showMoreMenu() {
    final accent = widget.accentColor;
    final isFav = widget.state?.favoriteAudioPaths.contains(_currentPath) ?? false;
    final visNames = ['Equalizer Bars', 'Vinyl Disc', 'Pulse Ring', 'Album Art', 'Lyrics'];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                child: Row(
                  children: [
                    Icon(Icons.music_note_rounded, color: accent, size: 19),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        p.basenameWithoutExtension(_currentPath),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.0),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(color: Colors.white12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('VISUALIZER STYLE', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.1)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: List.generate(5, (i) {
                        final sel = _visMode == i;
                        return ChoiceChip(
                          selected: sel,
                          selectedColor: accent,
                          backgroundColor: const Color(0xFF171724),
                          label: Text(visNames[i], style: TextStyle(color: sel ? Colors.white : Colors.white70, fontSize: 11, fontWeight: FontWeight.bold)),
                          onSelected: (_) {
                            Navigator.pop(ctx);
                            _setVisMode(i);
                          },
                        );
                      }),
                    ),
                  ],
                ),
              ),
              const Divider(color: Colors.white10),
              ListTile(
                dense: true,
                leading: Icon(Icons.equalizer_rounded, color: _eqEnabled ? accent : Colors.white70),
                title: const Text('Equalizer & Audio FX', style: TextStyle(color: Colors.white, fontSize: 13)),
                subtitle: Text(_eqEnabled ? 'Active • $_eqPreset' : 'Off (Tap to tune Bass / 5-Band EQ)', style: TextStyle(color: _eqEnabled ? accent : Colors.white38, fontSize: 11)),
                onTap: () {
                  Navigator.pop(ctx);
                  _showEqualizerSheet();
                },
              ),
              ListTile(
                dense: true,
                leading: Icon(isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: isFav ? accent : Colors.white70),
                title: Text(isFav ? 'Remove from Favorites' : 'Add to Favorites', style: const TextStyle(color: Colors.white, fontSize: 13)),
                onTap: () {
                  Navigator.pop(ctx);
                  widget.state?.toggleFavoriteAudio(_currentPath);
                  setState(() {});
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.lyrics_rounded, color: Colors.white70),
                title: const Text('Lyrics Manager', style: TextStyle(color: Colors.white, fontSize: 13)),
                onTap: () {
                  Navigator.pop(ctx);
                  _openLyricsEditor();
                },
              ),
              ListTile(
                dense: true,
                leading: Icon(Icons.bedtime_rounded, color: _sleepRemainingSec > 0 ? accent : Colors.white70),
                title: const Text('Sleep Timer', style: TextStyle(color: Colors.white, fontSize: 13)),
                subtitle: _sleepRemainingSec > 0
                    ? Text('${(_sleepRemainingSec / 60).ceil()} min remaining', style: TextStyle(color: accent, fontSize: 11))
                    : null,
                onTap: () {
                  Navigator.pop(ctx);
                  _showSleepTimerDialog();
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.image_rounded, color: Colors.white70),
                title: const Text('Edit Album Art', style: TextStyle(color: Colors.white, fontSize: 13)),
                onTap: () {
                  Navigator.pop(ctx);
                  _editAlbumArt();
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.drive_file_rename_outline_rounded, color: Colors.white70),
                title: const Text('Rename Track', style: TextStyle(color: Colors.white, fontSize: 13)),
                onTap: () {
                  Navigator.pop(ctx);
                  _renameCurrentTrack();
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.info_outline_rounded, color: Colors.white70),
                title: const Text('Track Details', style: TextStyle(color: Colors.white, fontSize: 13)),
                onTap: () {
                  Navigator.pop(ctx);
                  _showTrackDetails();
                },
              ),
              const Divider(color: Colors.white10),
              ListTile(
                dense: true,
                leading: const Icon(Icons.stop_circle_outlined, color: Colors.redAccent),
                title: const Text('Stop Playback', style: TextStyle(color: Colors.redAccent, fontSize: 13, fontWeight: FontWeight.bold)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await NativeBridge.audioStop();
                  if (mounted) Navigator.pop(context);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showEqualizerSheet() {
    final accent = widget.accentColor;
    const freqLabels = ['60Hz', '230Hz', '910Hz', '3.6kHz', '14kHz'];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.equalizer_rounded, color: accent, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('EQUALIZER & AUDIO FX', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2)),
                      ),
                      Switch(
                        value: _eqEnabled,
                        activeColor: accent,
                        onChanged: (v) {
                          setState(() => _eqEnabled = v);
                          setModal(() {});
                          _pushEq();
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _eqPresets.keys.map((presetName) {
                      final sel = _eqPreset == presetName;
                      return ChoiceChip(
                        selected: sel,
                        selectedColor: accent,
                        backgroundColor: const Color(0xFF171724),
                        label: Text(presetName, style: TextStyle(color: sel ? Colors.white : Colors.white70, fontSize: 11, fontWeight: FontWeight.bold)),
                        onSelected: (_) {
                          setState(() {
                            _eqEnabled = true;
                            _eqPreset = presetName;
                            _eqBands = List<int>.from(_eqPresets[presetName]!);
                          });
                          setModal(() {});
                          _pushEq();
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  for (int i = 0; i < 5; i++)
                    Row(
                      children: [
                        SizedBox(width: 46, child: Text(freqLabels[i], style: const TextStyle(color: Colors.white60, fontSize: 11))),
                        Expanded(
                          child: Slider(
                            value: _eqBands[i].toDouble().clamp(-1500, 1500),
                            min: -1500,
                            max: 1500,
                            activeColor: _eqEnabled ? accent : Colors.white24,
                            inactiveColor: Colors.white12,
                            onChanged: (v) {
                              setState(() {
                                _eqEnabled = true;
                                _eqPreset = 'Custom';
                                _eqBands[i] = v.round();
                              });
                              setModal(() {});
                              _pushEq();
                            },
                          ),
                        ),
                        SizedBox(
                          width: 44,
                          child: Text(
                            '${(_eqBands[i] / 100).toStringAsFixed(1)}dB',
                            textAlign: TextAlign.right,
                            style: const TextStyle(color: Colors.white70, fontSize: 10),
                          ),
                        ),
                      ],
                    ),
                  const Divider(color: Colors.white12, height: 16),
                  Row(
                    children: [
                      const SizedBox(width: 78, child: Text('Bass Boost', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold))),
                      Expanded(
                        child: Slider(
                          value: _bassBoost.toDouble(),
                          min: 0,
                          max: 1000,
                          activeColor: _eqEnabled ? accent : Colors.white24,
                          onChanged: (v) {
                            setState(() {
                              _eqEnabled = true;
                              _bassBoost = v.round();
                            });
                            setModal(() {});
                            _pushEq();
                          },
                        ),
                      ),
                      SizedBox(width: 38, child: Text('${(_bassBoost / 10).round()}%', textAlign: TextAlign.right, style: const TextStyle(color: Colors.white70, fontSize: 11))),
                    ],
                  ),
                  Row(
                    children: [
                      const SizedBox(width: 78, child: Text('3D Surround', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold))),
                      Expanded(
                        child: Slider(
                          value: _virtualizer.toDouble(),
                          min: 0,
                          max: 1000,
                          activeColor: _eqEnabled ? accent : Colors.white24,
                          onChanged: (v) {
                            setState(() {
                              _eqEnabled = true;
                              _virtualizer = v.round();
                            });
                            setModal(() {});
                            _pushEq();
                          },
                        ),
                      ),
                      SizedBox(width: 38, child: Text('${(_virtualizer / 10).round()}%', textAlign: TextAlign.right, style: const TextStyle(color: Colors.white70, fontSize: 11))),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _editAlbumArt() async {
    final s = widget.state;
    if (s == null || _currentPath.isEmpty) return;
    final existing = s.getAlbumArt(_currentPath);
    if (existing != null) {
      final action = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF101018),
          title: Text('ALBUM ART', style: TextStyle(color: widget.accentColor, fontWeight: FontWeight.w900, fontSize: 14)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Choose a new image or reset to default cover art?', style: TextStyle(color: Colors.white70, fontSize: 13)),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => Navigator.pop(ctx, 'clear'),
                icon: const Icon(Icons.restore_rounded, size: 18, color: Colors.redAccent),
                label: const Text('Reset to default', style: TextStyle(color: Colors.redAccent)),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL', style: TextStyle(color: Colors.white54))),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: widget.accentColor, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, 'pick'),
              child: const Text('CHANGE'),
            ),
          ],
        ),
      );
      if (action == 'clear') {
        s.setAlbumArt(_currentPath, null);
        if (mounted) setState(() {});
        return;
      }
      if (action != 'pick') return;
    }

    if (!mounted) return;
    final img = await showImageFilePickerDialog(context, s);
    if (img != null && mounted) {
      s.setAlbumArt(_currentPath, img);
      setState(() => _visMode = 3);
      s.setAudioVisualizerMode(3);
    }
  }

  Future<void> _renameCurrentTrack() async {
    if (_currentPath.isEmpty || !File(_currentPath).existsSync()) return;
    final accent = widget.accentColor;
    final ext = p.extension(_currentPath);
    final ctrl = TextEditingController(text: p.basenameWithoutExtension(_currentPath));

    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101018),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: accent.withOpacity(0.5))),
        title: Text('RENAME TRACK', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 14)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            suffixText: ext,
            suffixStyle: const TextStyle(color: Colors.white54),
            filled: true,
            fillColor: const Color(0xFF08080D),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL', style: TextStyle(color: Colors.white54))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('RENAME'),
          ),
        ],
      ),
    );

    if (newName == null || newName.isEmpty) return;
    final newPath = p.join(p.dirname(_currentPath), '$newName$ext');
    try {
      await File(_currentPath).rename(newPath);
      final oldArt = widget.state?.getAlbumArt(_currentPath);
      if (oldArt != null) {
        widget.state?.setAlbumArt(newPath, oldArt);
        widget.state?.setAlbumArt(_currentPath, null);
      }
      final oldLyrics = widget.state?.getLyrics(_currentPath) ?? '';
      if (oldLyrics.isNotEmpty) {
        widget.state?.saveLyrics(newPath, oldLyrics);
      }
      setState(() => _currentPath = newPath);
      widget.state?.getAudioFast(forceRefresh: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Renamed to ${p.basename(newPath)}')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Rename failed: $e')));
      }
    }
  }

  void _showTrackDetails() {
    if (_currentPath.isEmpty) return;
    final accent = widget.accentColor;
    final f = File(_currentPath);
    final stat = f.existsSync() ? f.statSync() : null;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101018),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: accent.withOpacity(0.5))),
        title: Text('TRACK DETAILS', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 14)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _detailRow('Name', p.basename(_currentPath)),
            _detailRow('Format', p.extension(_currentPath).replaceFirst('.', '').toUpperCase()),
            _detailRow('Duration', _fmt(_durMs)),
            if (stat != null) _detailRow('Size', formatBytes(stat.size)),
            if (stat != null) _detailRow('Modified', stat.modified.toLocal().toString().split('.').first),
            _detailRow('Folder', p.dirname(_currentPath)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('CLOSE', style: TextStyle(color: accent, fontWeight: FontWeight.bold))),
        ],
      ),
    );
  }

  Widget _detailRow(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k.toUpperCase(), style: const TextStyle(color: Colors.white38, fontSize: 10, fontWeight: FontWeight.bold)),
          const SizedBox(height: 2),
          SelectableText(v, style: const TextStyle(color: Colors.white, fontSize: 12)),
        ],
      ),
    );
  }

  void _showSleepTimerDialog() {
    final accent = widget.accentColor;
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
                  Icon(Icons.bedtime_rounded, color: accent, size: 19),
                  const SizedBox(width: 8),
                  Text('SLEEP TIMER', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2)),
                ],
              ),
            ),
            const Divider(color: Colors.white12),
            for (final mins in [0, 15, 30, 60])
              ListTile(
                dense: true,
                title: Text(mins == 0 ? 'Off' : '$mins minutes', style: const TextStyle(color: Colors.white, fontSize: 13)),
                onTap: () {
                  Navigator.pop(ctx);
                  _setSleepTimer(mins);
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openLyricsEditor() async {
    final accent = widget.accentColor;
    final existing = widget.state?.getLyrics(_currentPath) ?? '';
    final ctrl = TextEditingController(text: existing);

    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101018),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: accent.withOpacity(0.6)),
        ),
        title: Row(
          children: [
            Icon(Icons.lyrics_rounded, color: accent, size: 20),
            const SizedBox(width: 8),
            const Expanded(
              child: Text('SONG LYRICS', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
            ),
            TextButton.icon(
              onPressed: () async {
                final data = await Clipboard.getData('text/plain');
                if (data?.text != null && data!.text!.isNotEmpty) {
                  ctrl.text = data.text!;
                }
              },
              icon: Icon(Icons.content_paste_rounded, color: accent, size: 16),
              label: Text('PASTE', style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          height: 280,
          child: TextField(
            controller: ctrl,
            maxLines: null,
            expands: true,
            textAlignVertical: TextAlignVertical.top,
            style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.5),
            decoration: InputDecoration(
              hintText: 'Paste or type lyrics for this track...',
              hintStyle: const TextStyle(color: Colors.white38),
              filled: true,
              fillColor: const Color(0xFF08080D),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL', style: TextStyle(color: Colors.white54))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('SAVE', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (saved != null) {
      widget.state?.saveLyrics(_currentPath, saved);
      setState(() {});
    }
  }

  String _fmt(int ms) {
    final d = Duration(milliseconds: ms);
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.accentColor;

    return Scaffold(
      backgroundColor: const Color(0xFF08080D),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: Text('VOID SOUND', style: TextStyle(color: accent, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
        actions: [
          if (_sleepRemainingSec > 0)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(color: accent.withOpacity(0.18), borderRadius: BorderRadius.circular(8)),
                  child: Text('${(_sleepRemainingSec / 60).ceil()}m', style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.bold)),
                ),
              ),
            ),
          IconButton(
            icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
            tooltip: 'Player Menu',
            onPressed: _showMoreMenu,
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
          child: Column(
            children: [
              // Main Center Stage
              Expanded(
                child: Center(
                  child: _visMode == 4
                      ? _buildLyricsView(accent)
                      : AnimatedBuilder(
                          animation: _discAnim,
                          builder: (_, __) => _buildVisualizer(accent),
                        ),
                ),
              ),

              const SizedBox(height: 12),

              Text(
                _currentPath.isNotEmpty ? p.basenameWithoutExtension(_currentPath) : 'Void Sound',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3.5,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
                ),
                child: Slider(
                  value: _posMs.clamp(0, _durMs).toDouble(),
                  max: _durMs.toDouble(),
                  activeColor: accent,
                  inactiveColor: Colors.white12,
                  onChanged: (v) => setState(() => _posMs = v.round()),
                  onChangeEnd: (v) => NativeBridge.audioSeek(v.round()),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(_fmt(_posMs), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                    Text(_fmt(_durMs), style: const TextStyle(color: Colors.white54, fontSize: 11)),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              // Row above main controls: Loop (Off / All / 1), Shuffle, Queue & Playlist, Favorite, Stop
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF101018),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white10),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    // 3-state Loop button with explicit badge (Off / ALL / 1)
                    InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: _cycleLoopMode,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _loopMode == 2 ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                              color: _loopMode > 0 ? accent : Colors.white54,
                              size: 21,
                            ),
                            if (_loopMode > 0) ...[
                              const SizedBox(width: 2),
                              Text(
                                _loopMode == 1 ? 'ALL' : '1',
                                style: TextStyle(color: accent, fontSize: 10, fontWeight: FontWeight.w900),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    // True Non-Repeating Shuffle
                    IconButton(
                      tooltip: _shuffle ? 'Shuffle: On (All tracks before repeat)' : 'Shuffle: Off',
                      icon: Icon(Icons.shuffle_rounded, color: _shuffle ? accent : Colors.white54, size: 21),
                      onPressed: () {
                        setState(() => _shuffle = !_shuffle);
                        NativeBridge.audioSetModes(loopMode: _loopMode, shuffle: _shuffle);
                      },
                    ),
                    // Queue & Playlist Sheet
                    IconButton(
                      tooltip: 'Queue, Played & Playlist',
                      icon: Badge(
                        isLabelVisible: _queueSize > 0,
                        label: Text('$_queueSize'),
                        backgroundColor: accent,
                        child: const Icon(Icons.queue_music_rounded, color: Colors.white70, size: 21),
                      ),
                      onPressed: _showQueueAndPlaylistSheet,
                    ),
                    // Favorite toggle
                    Builder(builder: (_) {
                      final isFav = widget.state?.favoriteAudioPaths.contains(_currentPath) ?? false;
                      return IconButton(
                        tooltip: isFav ? 'Remove Favorite' : 'Add to Favorites',
                        icon: Icon(isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: isFav ? accent : Colors.white54, size: 21),
                        onPressed: () {
                          widget.state?.toggleFavoriteAudio(_currentPath);
                          setState(() {});
                        },
                      );
                    }),
                    // Stop Playback
                    IconButton(
                      tooltip: 'Stop Playback',
                      icon: const Icon(Icons.stop_circle_outlined, color: Colors.redAccent, size: 21),
                      onPressed: () async {
                        await NativeBridge.audioStop();
                        if (mounted) Navigator.pop(context);
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              // Main Transport Controls
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 36),
                    onPressed: () async {
                      await NativeBridge.audioPrev();
                      await _syncStatus();
                    },
                  ),
                  const SizedBox(width: 24),
                  IconButton(
                    style: IconButton.styleFrom(backgroundColor: accent, padding: const EdgeInsets.all(16)),
                    icon: Icon(_isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 32),
                    onPressed: () async {
                      await NativeBridge.audioToggle();
                      await _syncStatus();
                    },
                  ),
                  const SizedBox(width: 24),
                  IconButton(
                    icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 36),
                    onPressed: () async {
                      await NativeBridge.audioNext();
                      await _syncStatus();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLyricsView(Color accent) {
    final lyrics = widget.state?.getLyrics(_currentPath) ?? '';
    if (lyrics.isEmpty) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.lyrics_outlined, color: accent.withOpacity(0.55), size: 52),
          const SizedBox(height: 10),
          const Text('No lyrics saved for this song yet.', style: TextStyle(color: Colors.white54, fontSize: 13)),
          const SizedBox(height: 14),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('ADD / PASTE LYRICS', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
            onPressed: _openLyricsEditor,
          ),
        ],
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF101018),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white10),
      ),
      child: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.only(right: 28, top: 4, bottom: 16),
            child: SelectableText(
              lyrics,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.65),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              icon: Icon(Icons.edit_rounded, color: accent, size: 19),
              tooltip: 'Edit Lyrics',
              onPressed: _openLyricsEditor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVisualizer(Color accent) {
    final customArt = widget.state?.getAlbumArt(_currentPath);
    final artPath = customArt ?? ((_embeddedArtPath != null && File(_embeddedArtPath!).existsSync()) ? _embeddedArtPath : null);
    switch (_visMode) {
      case 0:
        return SizedBox(
          width: double.infinity,
          height: 220,
          child: CustomPaint(painter: _SlimEqPainter(bands: _fftBands, peaks: _peaks, accent: accent)),
        );
      case 1:
        return SizedBox(
          width: 240,
          height: 240,
          child: Transform.rotate(
            angle: _discAnim.value * 2 * pi,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox.expand(child: CustomPaint(painter: _VinylDiscPainter(accent: accent))),
                if (artPath != null)
                  ClipOval(
                    child: Image.file(
                      File(artPath),
                      width: 80,
                      height: 80,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
              ],
            ),
          ),
        );
      case 2:
        final avgEnergy = _fftBands.reduce((a, b) => a + b) / _fftBands.length;
        return SizedBox(
          width: 240,
          height: 240,
          child: CustomPaint(painter: _LivePulsePainter(energy: _isPlaying ? avgEnergy : 0.08, accent: accent)),
        );
      default:
        return Container(
          width: 240,
          height: 240,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [const Color(0xFF161624), accent.withOpacity(0.45)]),
            border: Border.all(color: accent, width: 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: artPath != null
              ? Image.file(File(artPath), fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.music_note_rounded, color: Colors.white, size: 88)))
              : const Center(child: Icon(Icons.music_note_rounded, color: Colors.white, size: 88)),
        );
    }
  }
}

class _SlimEqPainter extends CustomPainter {
  final List<double> bands;
  final List<double> peaks;
  final Color accent;
  _SlimEqPainter({required this.bands, required this.peaks, required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final n = bands.length;
    final slotW = size.width / n;
    final barW = (slotW * 0.44).clamp(2.5, 5.5);
    final barPaint = Paint()..color = accent;
    final peakPaint = Paint()..color = Colors.white.withOpacity(0.85);

    for (int i = 0; i < n; i++) {
      final cx = i * slotW + (slotW - barW) / 2;
      final h = (size.height * 0.85 * bands[i]).clamp(6.0, size.height * 0.88);
      final topY = size.height - h;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(cx, topY, barW, h), const Radius.circular(3)),
        barPaint,
      );
      final peakH = (size.height * 0.85 * peaks[i]).clamp(8.0, size.height * 0.92);
      final peakY = (size.height - peakH - 5).clamp(0.0, size.height - 4);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(cx, peakY, barW, 2.5), const Radius.circular(2)),
        peakPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SlimEqPainter oldDelegate) => true;
}

class _VinylDiscPainter extends CustomPainter {
  final Color accent;
  _VinylDiscPainter({required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 4;

    canvas.drawCircle(c, r, Paint()..color = const Color(0xFF111118));
    final sheenPaint = Paint()..color = Colors.white.withOpacity(0.11);
    canvas.drawArc(Rect.fromCircle(center: c, radius: r - 2), -0.35, 0.55, true, sheenPaint);
    canvas.drawArc(Rect.fromCircle(center: c, radius: r - 2), pi - 0.35, 0.55, true, sheenPaint);

    final groovePaint = Paint()
      ..color = Colors.white.withOpacity(0.18)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    for (final factor in [0.88, 0.76, 0.64, 0.52]) {
      canvas.drawCircle(c, r * factor, groovePaint);
    }

    canvas.drawCircle(c, r, Paint()..color = accent..style = PaintingStyle.stroke..strokeWidth = 3.2);
    final labelR = r * 0.34;
    canvas.drawCircle(c, labelR, Paint()..color = accent);
    canvas.drawArc(Rect.fromCircle(center: c, radius: labelR - 6), 0.2, 1.3, false, Paint()..color = Colors.black..style = PaintingStyle.stroke..strokeWidth = 4);
    canvas.drawCircle(Offset(c.dx + labelR * 0.55, c.dy), 4.5, Paint()..color = Colors.white);
    canvas.drawCircle(c, 9, Paint()..color = Colors.black);
  }

  @override
  bool shouldRepaint(covariant _VinylDiscPainter oldDelegate) => false;
}

class _LivePulsePainter extends CustomPainter {
  final double energy;
  final Color accent;
  _LivePulsePainter({required this.energy, required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final maxR = size.width / 2 - 6;
    final coreR = 36 + (maxR - 55) * energy;
    canvas.drawCircle(c, (coreR + 28).clamp(40, maxR), Paint()..color = accent.withOpacity(0.22)..style = PaintingStyle.stroke..strokeWidth = 3);
    canvas.drawCircle(c, (coreR + 12).clamp(38, maxR), Paint()..color = accent.withOpacity(0.55)..style = PaintingStyle.stroke..strokeWidth = 3);
    canvas.drawCircle(c, coreR.clamp(32, maxR - 10), Paint()..color = accent);
  }

  @override
  bool shouldRepaint(covariant _LivePulsePainter oldDelegate) => true;
}
