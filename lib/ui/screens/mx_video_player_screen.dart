import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart';
import '../../engine/void_state.dart';
import '../../services/native_bridge.dart';

class _SubCue {
  final Duration start;
  final Duration end;
  final String text;
  const _SubCue(this.start, this.end, this.text);
}

enum _AspectMode { fit, crop, stretch, original }

enum _SubStyle { outline, box, solid, shadow, plain }

enum _DragAxis { none, horizontal, verticalLeft, verticalRight, pinch }

class MxVideoPlayerScreen extends StatefulWidget {
  final VoidState? state;
  final List<String> playlist;
  final int initialIndex;
  final int initialPositionMs;
  final Color accentColor;

  const MxVideoPlayerScreen({
    super.key,
    this.state,
    required this.playlist,
    required this.initialIndex,
    this.initialPositionMs = 0,
    required this.accentColor,
  });

  @override
  State<MxVideoPlayerScreen> createState() => _MxVideoPlayerScreenState();
}

class _MxVideoPlayerScreenState extends State<MxVideoPlayerScreen> {
  VideoPlayerController? _controller;
  late int _currentIndex;
  bool _isLoading = true;
  String? _error;

  bool _showControls = true;
  bool _isLocked = false;
  bool _inPipMode = false;
  bool _isPortraitVideo = false;
  bool _freePortraitEnabled = false;
  double _playbackSpeed = 1.0;
  _AspectMode _aspectMode = _AspectMode.fit;
  double _zoomScale = 1.0;
  double _pinchStartScale = 1.0;
  Timer? _hideTimer;
  Timer? _pauseAutoStopTimer;

  // MX Player-Style Audio Mode: HW (0-100%) vs HW+ (0-200% Software Loudness Boost)
  bool _hwPlusEnabled = false;
  bool _showBrightnessBar = false;
  bool _showVolumeBar = false;
  double _brightnessVal = 0.5;
  double _volumeVal = 0.5; // 0.0..1.0 (HW) or 0.0..2.0 (HW+)

  // Unified Gesture State (Pinch + MX Seek + Brightness + Volume)
  _DragAxis _dragAxis = _DragAxis.none;
  Offset _dragStartFocal = Offset.zero;
  String? _hudLabel;
  IconData? _hudIcon;
  double _dragAccumDx = 0.0;
  Duration _gestureStartPos = Duration.zero;
  Duration? _pendingSeekPos;
  DateTime _lastLiveSeekAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _liveSeekInFlight = false;

  // Playback Loop / Shuffle / Up Next Queue
  int _loopMode = 0; // 0 = Off, 1 = Loop All, 2 = Loop 1
  bool _shuffle = false;
  final List<int> _shuffleDeck = [];
  final List<String> _upNextQueue = [];
  bool _autoAdvancing = false;

  // Live Non-Blocking Subtitle Studio
  bool _showSubtitleStudio = false;
  List<_SubCue> _subtitles = [];
  String? _subtitleFileName;
  double _subFontSize = 17;
  int _subOffsetMs = 0; // positive = show later, negative = show earlier
  _SubStyle _subStyle = _SubStyle.outline;
  Color _subColor = Colors.white;

  String get _currentPath => widget.playlist[_currentIndex];

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, widget.playlist.length - 1);
    NativeBridge.registerCallbacks(
      onPipChanged: (inPip) {
        if (!mounted) return;
        setState(() {
          _inPipMode = inPip;
          if (inPip) {
            _showControls = false;
            _showSubtitleStudio = false;
          }
        });
      },
    );
    _loadVideo(_currentPath, seekMs: widget.initialPositionMs);
  }

  @override
  void dispose() {
    _pauseAutoStopTimer?.cancel();
    NativeBridge.setVideoPlayingState(false);
    NativeBridge.setKeepScreenOn(false);
    NativeBridge.setVideoAudioBoost(100);
    _saveResumeNow();
    _hideTimer?.cancel();
    _controller?.dispose();
    NativeBridge.resetBrightness();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    super.dispose();
  }

  void _syncPauseAutoStop(bool isPlaying) {
    NativeBridge.setVideoPlayingState(isPlaying);
    NativeBridge.setKeepScreenOn(isPlaying);
    if (isPlaying) {
      _pauseAutoStopTimer?.cancel();
      _pauseAutoStopTimer = null;
    } else {
      _pauseAutoStopTimer ??= Timer(const Duration(minutes: 5), () {
        if (mounted && !(_controller?.value.isPlaying ?? false)) {
          _stopAndExit();
        }
      });
    }
  }

  void _stopAndExit() {
    _pauseAutoStopTimer?.cancel();
    NativeBridge.setVideoPlayingState(false);
    NativeBridge.setKeepScreenOn(false);
    NativeBridge.setVideoAudioBoost(100);
    _saveResumeNow();
    _controller?.pause();
    if (mounted) Navigator.pop(context);
  }

  void _saveResumeNow() {
    final pos = _controller?.value.position.inMilliseconds ?? 0;
    widget.state?.saveVideoResume(_currentPath, pos);
  }

  Future<void> _loadVideo(String path, {int seekMs = 0}) async {
    setState(() {
      _isLoading = true;
      _error = null;
      _subtitles = [];
      _subtitleFileName = null;
      _subOffsetMs = 0;
      _zoomScale = 1.0;
    });
    await _controller?.dispose();
    try {
      final ctrl = VideoPlayerController.file(File(path));
      await ctrl.initialize();

      // Auto-detect Portrait vs Landscape based on actual video dimensions!
      final sz = ctrl.value.size;
      final isPortrait = sz.height > sz.width && sz.width > 0;
      _isPortraitVideo = isPortrait;
      if (isPortrait) {
        _freePortraitEnabled = true;
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
        ]);
      } else {
        _freePortraitEnabled = false;
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      }

      await ctrl.setPlaybackSpeed(_playbackSpeed);
      if (seekMs > 0 && seekMs < ctrl.value.duration.inMilliseconds) {
        await ctrl.seekTo(Duration(milliseconds: seekMs));
      }
      await ctrl.play();
      ctrl.addListener(_onTick);
      widget.state?.saveVideoResume(path, seekMs);
      if (!mounted) return;
      setState(() {
        _controller = ctrl;
        _isLoading = false;
      });
      _tryAutoLoadSubtitle(path);
      _scheduleHideControls();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = 'Unable to play video: $e';
      });
    }
  }

  void _toggleOrientationMode() {
    setState(() => _freePortraitEnabled = !_freePortraitEnabled);
    if (_freePortraitEnabled) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      _flashHud('Auto-Rotate (Portrait + Landscape)', Icons.screen_rotation_rounded);
    } else {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      _flashHud('Rotatable Landscape', Icons.stay_current_landscape_rounded);
    }
  }

  void _toggleHwPlusBoost() {
    setState(() {
      _hwPlusEnabled = !_hwPlusEnabled;
      if (!_hwPlusEnabled && _volumeVal > 1.0) {
        _volumeVal = 1.0;
        NativeBridge.setVideoAudioBoost(100);
      }
    });
    _flashHud(
      _hwPlusEnabled ? 'HW+ Audio Boost ON (up to 200%)' : 'HW Audio Mode (100% max)',
      Icons.surround_sound_rounded,
    );
  }

  void _tryAutoLoadSubtitle(String videoPath) {
    final base = p.withoutExtension(videoPath);
    for (final ext in ['.srt', '.vtt']) {
      final candidate = File('$base$ext');
      if (candidate.existsSync()) {
        _loadSubtitleFile(candidate.path);
        break;
      }
    }
  }

  Future<void> _loadSubtitleFile(String path) async {
    try {
      final raw = await File(path).readAsString();
      final cues = _parseSubtitles(raw);
      if (!mounted) return;
      setState(() {
        _subtitles = cues;
        _subtitleFileName = p.basename(path);
        _subOffsetMs = 0;
      });
    } catch (_) {}
  }

  List<_SubCue> _parseSubtitles(String raw) {
    final cues = <_SubCue>[];
    final blocks = raw.replaceAll('\r\n', '\n').split('\n\n');
    final timeRe = RegExp(r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{3})\s*-->\s*(\d{1,2}):(\d{2}):(\d{2})[,.](\d{3})');
    for (final block in blocks) {
      final lines = block.trim().split('\n');
      int timeIdx = -1;
      RegExpMatch? m;
      for (int i = 0; i < lines.length; i++) {
        final match = timeRe.firstMatch(lines[i]);
        if (match != null) {
          timeIdx = i;
          m = match;
          break;
        }
      }
      if (m != null && timeIdx >= 0 && timeIdx + 1 < lines.length) {
        final start = Duration(
          hours: int.parse(m.group(1)!),
          minutes: int.parse(m.group(2)!),
          seconds: int.parse(m.group(3)!),
          milliseconds: int.parse(m.group(4)!),
        );
        final end = Duration(
          hours: int.parse(m.group(5)!),
          minutes: int.parse(m.group(6)!),
          seconds: int.parse(m.group(7)!),
          milliseconds: int.parse(m.group(8)!),
        );
        final txt = lines.sublist(timeIdx + 1).join('\n').replaceAll(RegExp(r'<[^>]*>'), '').trim();
        if (txt.isNotEmpty) cues.add(_SubCue(start, end, txt));
      }
    }
    return cues;
  }

  String _activeSubtitleText() {
    final pos = _controller?.value.position;
    if (pos == null || _subtitles.isEmpty) return '';
    // Apply live timing offset so user can sync early/late subtitles while watching!
    final shiftedMs = pos.inMilliseconds - _subOffsetMs;
    if (shiftedMs < 0) return '';
    final shifted = Duration(milliseconds: shiftedMs);
    for (final c in _subtitles) {
      if (shifted >= c.start && shifted <= c.end) return c.text;
    }
    return '';
  }

  void _rebuildShuffleDeck() {
    _shuffleDeck.clear();
    if (widget.playlist.length <= 1) return;
    final idxs = [for (int i = 0; i < widget.playlist.length; i++) if (i != _currentIndex) i];
    idxs.shuffle();
    _shuffleDeck.addAll(idxs);
  }

  void _playNextVideo({bool autoAdvance = false}) {
    if (_upNextQueue.isNotEmpty) {
      final nextPath = _upNextQueue.removeAt(0);
      final idx = widget.playlist.indexOf(nextPath);
      if (idx >= 0) _currentIndex = idx;
      _loadVideo(nextPath);
      return;
    }
    if (widget.playlist.isEmpty) return;
    if (_shuffle && widget.playlist.length > 1) {
      if (_shuffleDeck.isEmpty) {
        if (autoAdvance && _loopMode == 0) return;
        _rebuildShuffleDeck();
      }
      if (_shuffleDeck.isNotEmpty) {
        _currentIndex = _shuffleDeck.removeAt(0);
        _loadVideo(_currentPath);
      }
      return;
    }
    if (_currentIndex + 1 < widget.playlist.length) {
      _currentIndex++;
      _loadVideo(_currentPath);
    } else if (_loopMode == 1 || !autoAdvance) {
      _currentIndex = 0;
      _loadVideo(_currentPath);
    }
  }

  void _playPrevVideo() {
    if (widget.playlist.isEmpty) return;
    _currentIndex = (_currentIndex - 1 + widget.playlist.length) % widget.playlist.length;
    _loadVideo(_currentPath);
  }

  void _cycleLoopMode() {
    setState(() => _loopMode = (_loopMode + 1) % 3);
    final label = _loopMode == 0 ? 'Loop: Off' : (_loopMode == 1 ? 'Loop: All Videos' : 'Loop: 1 Video');
    _flashHud(label, _loopMode == 2 ? Icons.repeat_one_rounded : Icons.repeat_rounded);
  }

  void _toggleShuffle() {
    setState(() {
      _shuffle = !_shuffle;
      if (_shuffle) _rebuildShuffleDeck();
    });
    _flashHud(_shuffle ? 'Shuffle: On' : 'Shuffle: Off', Icons.shuffle_rounded);
  }

  void _showVideoListSheet() {
    _hideTimer?.cancel();
    final accent = widget.accentColor;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => DefaultTabController(
          length: 2,
          child: SafeArea(
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.64,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 4),
                    child: Row(
                      children: [
                        Icon(Icons.playlist_play_rounded, color: accent, size: 22),
                        const SizedBox(width: 8),
                        Expanded(child: Text('VIDEOS & QUEUE', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2))),
                        if (_upNextQueue.isNotEmpty)
                          TextButton(
                            onPressed: () {
                              setState(() => _upNextQueue.clear());
                              setModal(() {});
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
                      Tab(text: 'VIDEOS (${widget.playlist.length})'),
                      Tab(text: 'QUEUE (${_upNextQueue.length})'),
                    ],
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        ListView.separated(
                          itemCount: widget.playlist.length,
                          separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
                          itemBuilder: (_, i) {
                            final path = widget.playlist[i];
                            final isNow = i == _currentIndex;
                            return ListTile(
                              dense: true,
                              leading: isNow
                                  ? Icon(Icons.play_arrow_rounded, color: accent, size: 22)
                                  : Text('${i + 1}', style: const TextStyle(color: Colors.white38, fontSize: 11)),
                              title: Text(p.basename(path), style: TextStyle(color: isNow ? accent : Colors.white, fontSize: 13, fontWeight: isNow ? FontWeight.bold : FontWeight.normal), overflow: TextOverflow.ellipsis),
                              trailing: isNow
                                  ? null
                                  : IconButton(
                                      tooltip: 'Add to Queue',
                                      icon: Icon(Icons.add_to_queue_rounded, color: accent, size: 19),
                                      onPressed: () {
                                        setState(() => _upNextQueue.add(path));
                                        setModal(() {});
                                        _flashHud('Queued: ${p.basename(path)}', Icons.playlist_add_check_rounded);
                                      },
                                    ),
                              onTap: () {
                                Navigator.pop(ctx);
                                _currentIndex = i;
                                _loadVideo(path);
                              },
                            );
                          },
                        ),
                        _upNextQueue.isEmpty
                            ? const Center(child: Text('Queue is empty.\nTap the queue icon on any video to add it.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white54, fontSize: 12)))
                            : ListView.separated(
                                itemCount: _upNextQueue.length,
                                separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
                                itemBuilder: (_, i) {
                                  final path = _upNextQueue[i];
                                  return ListTile(
                                    dense: true,
                                    leading: Text('${i + 1}', style: TextStyle(color: accent, fontWeight: FontWeight.bold)),
                                    title: Text(p.basename(path), style: const TextStyle(color: Colors.white, fontSize: 13), overflow: TextOverflow.ellipsis),
                                    trailing: IconButton(
                                      icon: const Icon(Icons.close, color: Colors.white38, size: 18),
                                      onPressed: () {
                                        setState(() => _upNextQueue.removeAt(i));
                                        setModal(() {});
                                      },
                                    ),
                                    onTap: () {
                                      Navigator.pop(ctx);
                                      _upNextQueue.removeAt(i);
                                      final idx = widget.playlist.indexOf(path);
                                      if (idx >= 0) _currentIndex = idx;
                                      _loadVideo(path);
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

  void _onTick() {
    final c = _controller;
    if (c == null) return;
    final v = c.value;
    _syncPauseAutoStop(v.isPlaying);
    if (v.isInitialized && v.duration > Duration.zero && v.position >= v.duration - const Duration(milliseconds: 250) && !v.isPlaying && !_autoAdvancing) {
      if (_loopMode == 2) {
        _autoAdvancing = true;
        c.seekTo(Duration.zero).then((_) => c.play()).whenComplete(() => _autoAdvancing = false);
      } else if (_loopMode == 1 || _upNextQueue.isNotEmpty || _shuffle || _currentIndex < widget.playlist.length - 1) {
        _autoAdvancing = true;
        _playNextVideo(autoAdvance: true);
        Future.delayed(const Duration(milliseconds: 600), () => _autoAdvancing = false);
      }
    }
    if (mounted) setState(() {});
  }

  void _scheduleHideControls() {
    _hideTimer?.cancel();
    if (_showSubtitleStudio) return;
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && (_controller?.value.isPlaying ?? false) && !_showSubtitleStudio) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _scheduleHideControls();
  }

  void _setAspectMode(_AspectMode mode) {
    setState(() {
      _aspectMode = mode;
      _zoomScale = 1.0;
    });
    _flashHud('Aspect: ${mode.name.toUpperCase()}', Icons.aspect_ratio_rounded);
  }

  void _setSpeed(double s) async {
    _playbackSpeed = s;
    await _controller?.setPlaybackSpeed(_playbackSpeed);
    if (mounted) setState(() {});
    _flashHud('Speed: ${_playbackSpeed}x', Icons.speed_rounded);
  }

  void _showMoreMenu() {
    _hideTimer?.cancel();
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
                    Icon(Icons.tune_rounded, color: widget.accentColor, size: 19),
                    const SizedBox(width: 8),
                    Text('PLAYER OPTIONS', style: TextStyle(color: widget.accentColor, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2)),
                  ],
                ),
              ),
              const Divider(color: Colors.white12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('ASPECT RATIO', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.1)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        (_AspectMode.fit, 'Fit'),
                        (_AspectMode.crop, 'Crop (Fill Screen)'),
                        (_AspectMode.stretch, 'Stretch'),
                        (_AspectMode.original, 'Original 100%'),
                      ].map((pair) {
                        final sel = _aspectMode == pair.$1;
                        return ChoiceChip(
                          selected: sel,
                          selectedColor: widget.accentColor,
                          backgroundColor: const Color(0xFF171724),
                          label: Text(pair.$2, style: TextStyle(color: sel ? Colors.white : Colors.white70, fontSize: 11, fontWeight: FontWeight.bold)),
                          onSelected: (_) {
                            Navigator.pop(ctx);
                            _setAspectMode(pair.$1);
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    const Text('PLAYBACK SPEED', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.1)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [0.5, 0.75, 1.0, 1.25, 1.5, 2.0].map((sp) {
                        final sel = (_playbackSpeed - sp).abs() < 0.01;
                        return ChoiceChip(
                          selected: sel,
                          selectedColor: widget.accentColor,
                          backgroundColor: const Color(0xFF171724),
                          label: Text('${sp}x', style: TextStyle(color: sel ? Colors.white : Colors.white70, fontSize: 12, fontWeight: FontWeight.bold)),
                          onSelected: (_) {
                            Navigator.pop(ctx);
                            _setSpeed(sp);
                          },
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              const Divider(color: Colors.white10),
              ListTile(
                dense: true,
                leading: Icon(Icons.surround_sound_rounded, color: _hwPlusEnabled ? widget.accentColor : Colors.white70),
                title: const Text('Audio Mode (HW / HW+ Boost)', style: TextStyle(color: Colors.white, fontSize: 13)),
                subtitle: Text(
                  _hwPlusEnabled ? 'HW+ Active — Volume swipe boosts up to 200%' : 'HW Standard (100% max) — Tap to enable HW+ Boost',
                  style: TextStyle(color: _hwPlusEnabled ? widget.accentColor : Colors.white38, fontSize: 11),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _toggleHwPlusBoost();
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.subtitles_rounded, color: Colors.white70),
                title: Text(_subtitleFileName != null ? 'Subtitles: $_subtitleFileName' : 'Subtitle Studio (.srt / .vtt)', style: const TextStyle(color: Colors.white, fontSize: 13)),
                subtitle: const Text('Live timing sync, text style, border & size over playing video', style: TextStyle(color: Colors.white38, fontSize: 11)),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() {
                    _showSubtitleStudio = true;
                    _showControls = false;
                  });
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.zoom_out_map_rounded, color: Colors.white70),
                title: Text('Reset Pinch Zoom (${(_zoomScale * 100).round()}%)', style: const TextStyle(color: Colors.white, fontSize: 13)),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _zoomScale = 1.0);
                  _flashHud('Zoom: 100%', Icons.zoom_in_rounded);
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white70),
                title: const Text('Floating Window (PiP)', style: TextStyle(color: Colors.white, fontSize: 13)),
                onTap: () async {
                  Navigator.pop(ctx);
                  setState(() => _showControls = false);
                  await NativeBridge.enterPip();
                },
              ),
              ListTile(
                dense: true,
                leading: Icon(_freePortraitEnabled ? Icons.screen_rotation_rounded : Icons.stay_current_landscape_rounded, color: Colors.white70),
                title: Text(_isPortraitVideo ? 'Orientation (Detected: Portrait)' : (_freePortraitEnabled ? 'Auto-Rotate (Portrait + Landscape)' : 'Rotatable Landscape'), style: const TextStyle(color: Colors.white, fontSize: 13)),
                onTap: () {
                  Navigator.pop(ctx);
                  _toggleOrientationMode();
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.stop_circle_outlined, color: Colors.redAccent),
                title: const Text('Stop & Close Player', style: TextStyle(color: Colors.redAccent, fontSize: 13, fontWeight: FontWeight.bold)),
                onTap: () {
                  Navigator.pop(ctx);
                  _stopAndExit();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _flashHud(String label, IconData icon) {
    setState(() {
      _hudLabel = label;
      _hudIcon = icon;
    });
    Future.delayed(const Duration(milliseconds: 900), () {
      if (mounted && _pendingSeekPos == null && _dragAxis == _DragAxis.none) {
        setState(() {
          _hudLabel = null;
          _hudIcon = null;
        });
      }
    });
  }

  void _handleDoubleTap(TapDownDetails details) {
    final ctrl = _controller;
    if (_isLocked || ctrl == null || !ctrl.value.isInitialized) return;
    final w = MediaQuery.of(context).size.width;
    final dx = details.globalPosition.dx;
    if (dx < w * 0.32) {
      final target = (ctrl.value.position.inMilliseconds - 10000).clamp(0, ctrl.value.duration.inMilliseconds);
      ctrl.seekTo(Duration(milliseconds: target));
      _saveResumeNow();
      _flashHud('-10s', Icons.fast_rewind_rounded);
    } else if (dx > w * 0.68) {
      final target = (ctrl.value.position.inMilliseconds + 10000).clamp(0, ctrl.value.duration.inMilliseconds);
      ctrl.seekTo(Duration(milliseconds: target));
      _saveResumeNow();
      _flashHud('+10s', Icons.fast_forward_rounded);
    } else {
      ctrl.value.isPlaying ? ctrl.pause() : ctrl.play();
      _saveResumeNow();
      setState(() {});
    }
  }

  List<File> _findFolderSubtitles() {
    final folder = Directory(p.dirname(_currentPath));
    final subs = <File>[];
    if (folder.existsSync()) {
      for (final e in folder.listSync(followLinks: false)) {
        if (e is File) {
          final ext = p.extension(e.path).toLowerCase();
          if (ext == '.srt' || ext == '.vtt') subs.add(e);
        }
      }
    }
    return subs;
  }

  String _fmtDur(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  void _onScaleStart(ScaleStartDetails details, VideoPlayerValue val) async {
    if (_isLocked) return;
    _dragStartFocal = details.focalPoint;
    _pinchStartScale = _zoomScale;
    _dragAccumDx = 0.0;
    _gestureStartPos = val.position;
    _pendingSeekPos = null;
    _lastLiveSeekAt = DateTime.fromMillisecondsSinceEpoch(0);

    if (details.pointerCount >= 2) {
      _dragAxis = _DragAxis.pinch;
    } else {
      _dragAxis = _DragAxis.none;
      _brightnessVal = await NativeBridge.getBrightness();
      final sysVol = await NativeBridge.getVolume();
      if (!_hwPlusEnabled || _volumeVal <= 1.0) {
        _volumeVal = sysVol;
      }
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails details, VideoPlayerController ctrl, VideoPlayerValue val) {
    if (_isLocked) return;
    final screenW = MediaQuery.of(context).size.width;

    // 2-Finger Pinch-to-Zoom (0.5x to 4.0x)
    if (details.pointerCount >= 2 || _dragAxis == _DragAxis.pinch) {
      _dragAxis = _DragAxis.pinch;
      final nextScale = (_pinchStartScale * details.scale).clamp(0.5, 4.0);
      setState(() {
        _zoomScale = nextScale;
        _hudIcon = Icons.zoom_in_rounded;
        _hudLabel = 'Zoom: ${(nextScale * 100).round()}%';
      });
      return;
    }

    // Determine single-finger axis once user moves > 8px
    final totalDelta = details.focalPoint - _dragStartFocal;
    if (_dragAxis == _DragAxis.none) {
      if (totalDelta.distance < 8.0) return;
      if (totalDelta.dx.abs() >= totalDelta.dy.abs()) {
        _dragAxis = _DragAxis.horizontal;
        _pendingSeekPos = _gestureStartPos;
      } else {
        if (_dragStartFocal.dx < screenW * 0.5) {
          _dragAxis = _DragAxis.verticalLeft;
          setState(() {
            _showBrightnessBar = true;
            _showVolumeBar = false;
          });
        } else {
          _dragAxis = _DragAxis.verticalRight;
          setState(() {
            _showVolumeBar = true;
            _showBrightnessBar = false;
          });
        }
      }
    }

    if (_dragAxis == _DragAxis.horizontal) {
      // MX Player-calibrated seek sensitivity: ~1s per 7px + live video frame scrubbing
      _dragAccumDx += details.focalPointDelta.dx;
      final totalMs = val.duration.inMilliseconds;
      final deltaMs = (_dragAccumDx * 145).round();
      final targetMs = (_gestureStartPos.inMilliseconds + deltaMs).clamp(0, totalMs);
      final next = Duration(milliseconds: targetMs);
      _pendingSeekPos = next;
      final diffSec = (next - _gestureStartPos).inSeconds;
      setState(() {
        _hudIcon = diffSec >= 0 ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded;
        _hudLabel = '${_fmtDur(next)}  (${diffSec >= 0 ? "+" : ""}${diffSec}s)';
      });
      final now = DateTime.now();
      if (!_liveSeekInFlight && now.difference(_lastLiveSeekAt).inMilliseconds >= 120) {
        _lastLiveSeekAt = now;
        _liveSeekInFlight = true;
        ctrl.seekTo(next).whenComplete(() => _liveSeekInFlight = false);
      }
    } else if (_dragAxis == _DragAxis.verticalLeft) {
      final delta = -details.focalPointDelta.dy / 220.0;
      _brightnessVal = (_brightnessVal + delta).clamp(0.01, 1.0);
      NativeBridge.setBrightness(_brightnessVal);
      setState(() {});
    } else if (_dragAxis == _DragAxis.verticalRight) {
      final maxVol = _hwPlusEnabled ? 2.0 : 1.0;
      final delta = -details.focalPointDelta.dy / (_hwPlusEnabled ? 170.0 : 220.0);
      _volumeVal = (_volumeVal + delta).clamp(0.0, maxVol);
      if (_volumeVal <= 1.0) {
        NativeBridge.setVolume(_volumeVal);
        NativeBridge.setVideoAudioBoost(100);
      } else {
        NativeBridge.setVolume(1.0);
        NativeBridge.setVideoAudioBoost((_volumeVal * 100).round().clamp(100, 200));
      }
      setState(() {});
    }
  }

  Future<void> _onScaleEnd(ScaleEndDetails details, VideoPlayerController ctrl) async {
    if (_isLocked) return;
    final axis = _dragAxis;
    _dragAxis = _DragAxis.none;

    if (axis == _DragAxis.horizontal && _pendingSeekPos != null) {
      final target = _pendingSeekPos!;
      _pendingSeekPos = null;
      await ctrl.seekTo(target);
      _saveResumeNow();
    }

    if (mounted) {
      setState(() {
        _showBrightnessBar = false;
        _showVolumeBar = false;
        _hudLabel = null;
        _hudIcon = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;
    final val = ctrl?.value;
    final subText = _activeSubtitleText();
    final screenSize = MediaQuery.of(context).size;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_isLoading)
            Center(child: CircularProgressIndicator(color: widget.accentColor))
          else if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.error_outline, color: widget.accentColor, size: 42),
                    const SizedBox(height: 12),
                    Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: widget.accentColor),
                      onPressed: () => NativeBridge.openWith(_currentPath),
                      child: const Text('Open with External Player'),
                    ),
                  ],
                ),
              ),
            )
          else if (ctrl != null && val != null && val.isInitialized)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleControls,
              onDoubleTapDown: _handleDoubleTap,
              onScaleStart: (d) => _onScaleStart(d, val),
              onScaleUpdate: (d) => _onScaleUpdate(d, ctrl, val),
              onScaleEnd: (d) => _onScaleEnd(d, ctrl),
              child: SizedBox(
                width: screenSize.width,
                height: screenSize.height,
                child: ClipRect(
                  child: Transform.scale(
                    scale: _zoomScale,
                    child: _buildFittedVideo(ctrl, val, screenSize),
                  ),
                ),
              ),
            ),

          if (_showBrightnessBar)
            Positioned(
              left: 22,
              top: 0,
              bottom: 0,
              child: Center(
                child: _buildEdgeVerticalBar(
                  icon: Icons.brightness_6_rounded,
                  value: _brightnessVal,
                  maxValue: 1.0,
                  label: '${(_brightnessVal * 100).round()}%',
                  accent: widget.accentColor,
                ),
              ),
            ),

          if (_showVolumeBar)
            Positioned(
              right: 22,
              top: 0,
              bottom: 0,
              child: Center(
                child: _buildEdgeVerticalBar(
                  icon: _volumeVal == 0 ? Icons.volume_off_rounded : (_volumeVal > 1.0 ? Icons.campaign_rounded : Icons.volume_up_rounded),
                  value: _volumeVal,
                  maxValue: _hwPlusEnabled ? 2.0 : 1.0,
                  label: _volumeVal > 1.0 ? 'HW+ ${(_volumeVal * 100).round()}%' : '${(_volumeVal * 100).round()}%',
                  accent: _volumeVal > 1.0 ? const Color(0xFFFF9800) : widget.accentColor,
                ),
              ),
            ),

          if (subText.isNotEmpty)
            Positioned(
              left: 18,
              right: 18,
              bottom: _showSubtitleStudio ? 205 : (_showControls ? 112 : 28),
              child: IgnorePointer(
                child: Center(child: _buildStyledSubtitle(subText)),
              ),
            ),

          if (_hudLabel != null)
            IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.78),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: widget.accentColor.withOpacity(0.6)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_hudIcon != null) Icon(_hudIcon, color: widget.accentColor, size: 30),
                      const SizedBox(height: 4),
                      Text(_hudLabel!, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                    ],
                  ),
                ),
              ),
            ),

          if (_showControls && !_inPipMode && !_showSubtitleStudio)
            _isLocked ? _buildLockedOverlay() : _buildFullControls(ctrl, val),

          // Live Non-Blocking Floating Subtitle Studio (keeps video playing & interactive!)
          if (_showSubtitleStudio && !_inPipMode)
            _buildFloatingSubtitleStudio(ctrl, val),
        ],
      ),
    );
  }

  Widget _buildStyledSubtitle(String text) {
    switch (_subStyle) {
      case _SubStyle.plain:
        return Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: _subColor, fontSize: _subFontSize, fontWeight: FontWeight.w600),
        );
      case _SubStyle.shadow:
        return Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: _subColor,
            fontSize: _subFontSize,
            fontWeight: FontWeight.bold,
            shadows: const [
              Shadow(color: Colors.black, blurRadius: 6, offset: Offset(1.5, 1.5)),
              Shadow(color: Colors.black, blurRadius: 10, offset: Offset(-1, -1)),
            ],
          ),
        );
      case _SubStyle.outline:
        return Stack(
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: _subFontSize,
                fontWeight: FontWeight.bold,
                foreground: Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 3.2
                  ..color = Colors.black,
              ),
            ),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: _subColor, fontSize: _subFontSize, fontWeight: FontWeight.bold),
            ),
          ],
        );
      case _SubStyle.box:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: Colors.black.withOpacity(0.58), borderRadius: BorderRadius.circular(8)),
          child: Text(text, textAlign: TextAlign.center, style: TextStyle(color: _subColor, fontSize: _subFontSize, fontWeight: FontWeight.w600)),
        );
      case _SubStyle.solid:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(6)),
          child: Text(text, textAlign: TextAlign.center, style: TextStyle(color: _subColor, fontSize: _subFontSize, fontWeight: FontWeight.w600)),
        );
    }
  }

  Widget _buildFloatingSubtitleStudio(VideoPlayerController? ctrl, VideoPlayerValue? val) {
    final accent = widget.accentColor;
    final subs = _findFolderSubtitles();
    final offsetSec = (_subOffsetMs / 1000.0).toStringAsFixed(1);
    final colors = [Colors.white, const Color(0xFFFFEB3B), const Color(0xFF00E5FF), const Color(0xFF69F0AE), accent];

    return Positioned(
      left: 10,
      right: 10,
      bottom: 10,
      child: SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          decoration: BoxDecoration(
            color: const Color(0xD90E0E17),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: accent.withOpacity(0.55)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.subtitles_rounded, color: accent, size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _subtitleFileName ?? 'SUBTITLE STUDIO (Live Preview)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 12, letterSpacing: 0.8),
                    ),
                  ),
                  if (ctrl != null && val != null) ...[
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      icon: const Icon(Icons.replay_5_rounded, color: Colors.white70, size: 19),
                      onPressed: () {
                        final t = (val.position.inMilliseconds - 5000).clamp(0, val.duration.inMilliseconds);
                        ctrl.seekTo(Duration(milliseconds: t));
                      },
                    ),
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      icon: Icon(val.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 22),
                      onPressed: () {
                        val.isPlaying ? ctrl.pause() : ctrl.play();
                        setState(() {});
                      },
                    ),
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      icon: const Icon(Icons.forward_5_rounded, color: Colors.white70, size: 19),
                      onPressed: () {
                        final t = (val.position.inMilliseconds + 5000).clamp(0, val.duration.inMilliseconds);
                        ctrl.seekTo(Duration(milliseconds: t));
                      },
                    ),
                  ],
                  TextButton(
                    style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: const Size(48, 30)),
                    onPressed: () => setState(() => _showSubtitleStudio = false),
                    child: Text('DONE', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 12)),
                  ),
                ],
              ),
              // Live Timing Offset Row
              Row(
                children: [
                  const Text('Timing', style: TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.bold)),
                  const SizedBox(width: 6),
                  _miniBtn('-0.5s', () => setState(() => _subOffsetMs -= 500)),
                  _miniBtn('-0.1s', () => setState(() => _subOffsetMs -= 100)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: GestureDetector(
                      onTap: () => setState(() => _subOffsetMs = 0),
                      child: Text(
                        '${_subOffsetMs >= 0 ? "+" : ""}${offsetSec}s',
                        style: TextStyle(color: _subOffsetMs == 0 ? Colors.white60 : accent, fontSize: 12, fontWeight: FontWeight.w900),
                      ),
                    ),
                  ),
                  _miniBtn('+0.1s', () => setState(() => _subOffsetMs += 100)),
                  _miniBtn('+0.5s', () => setState(() => _subOffsetMs += 500)),
                  const Spacer(),
                  if (subs.isNotEmpty)
                    PopupMenuButton<String>(
                      color: const Color(0xFF14141F),
                      tooltip: 'Choose Subtitle File',
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(8)),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.folder_open_rounded, color: Colors.white70, size: 14),
                            SizedBox(width: 4),
                            Text('FILE', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                      onSelected: (v) {
                        if (v == '__off__') {
                          setState(() {
                            _subtitles = [];
                            _subtitleFileName = null;
                          });
                        } else {
                          _loadSubtitleFile(v);
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: '__off__', child: Text('Off (Hide Subtitles)', style: TextStyle(color: Colors.redAccent))),
                        ...subs.map((f) => PopupMenuItem(value: f.path, child: Text(p.basename(f.path), style: const TextStyle(color: Colors.white)))),
                      ],
                    ),
                ],
              ),
              // Size + Color Row
              Row(
                children: [
                  const Text('Size', style: TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.bold)),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(trackHeight: 2.5, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6)),
                      child: Slider(
                        value: _subFontSize,
                        min: 12,
                        max: 32,
                        activeColor: accent,
                        onChanged: (v) => setState(() => _subFontSize = v),
                      ),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: colors.map((c) {
                      final sel = _subColor.value == c.value;
                      return GestureDetector(
                        onTap: () => setState(() => _subColor = c),
                        child: Container(
                          width: 20,
                          height: 20,
                          margin: const EdgeInsets.only(left: 5),
                          decoration: BoxDecoration(
                            color: c,
                            shape: BoxShape.circle,
                            border: Border.all(color: sel ? accent : Colors.white24, width: sel ? 2.4 : 1),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
              // Text Style Row (No BG / Outline / Box / Solid / Shadow)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    (_SubStyle.outline, 'Border / Outline'),
                    (_SubStyle.plain, 'No BG'),
                    (_SubStyle.box, 'Translucent Box'),
                    (_SubStyle.solid, 'Solid Box'),
                    (_SubStyle.shadow, 'Drop Shadow'),
                  ].map((pair) {
                    final sel = _subStyle == pair.$1;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        selected: sel,
                        selectedColor: accent,
                        backgroundColor: const Color(0xFF1A1A26),
                        label: Text(pair.$2, style: TextStyle(color: sel ? Colors.white : Colors.white70, fontSize: 10, fontWeight: FontWeight.bold)),
                        onSelected: (_) => setState(() => _subStyle = pair.$1),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniBtn(String label, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(6)),
          child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
        ),
      ),
    );
  }

  Widget _buildEdgeVerticalBar({
    required IconData icon,
    required double value,
    required double maxValue,
    required String label,
    required Color accent,
  }) {
    final ratio = (value / maxValue).clamp(0.0, 1.0);
    return Container(
      width: 48,
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.76),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent.withOpacity(0.65)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: accent, size: 18),
          const SizedBox(height: 8),
          Container(
            width: 8,
            height: 120,
            decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4)),
            alignment: Alignment.bottomCenter,
            child: FractionallySizedBox(
              heightFactor: ratio,
              child: Container(decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(4))),
            ),
          ),
          const SizedBox(height: 8),
          Text(label, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  Widget _buildFittedVideo(VideoPlayerController ctrl, VideoPlayerValue val, Size screenSize) {
    final vw = val.size.width > 0 ? val.size.width : 16.0;
    final vh = val.size.height > 0 ? val.size.height : 9.0;
    switch (_aspectMode) {
      case _AspectMode.fit:
        return Center(
          child: AspectRatio(aspectRatio: vw / vh, child: VideoPlayer(ctrl)),
        );
      case _AspectMode.crop:
        return SizedBox(
          width: screenSize.width,
          height: screenSize.height,
          child: FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(width: vw, height: vh, child: VideoPlayer(ctrl)),
          ),
        );
      case _AspectMode.stretch:
        return SizedBox(
          width: screenSize.width,
          height: screenSize.height,
          child: FittedBox(
            fit: BoxFit.fill,
            child: SizedBox(width: vw, height: vh, child: VideoPlayer(ctrl)),
          ),
        );
      case _AspectMode.original:
        return Center(
          child: SizedBox(
            width: (vw / MediaQuery.of(context).devicePixelRatio).clamp(120.0, screenSize.width),
            height: (vh / MediaQuery.of(context).devicePixelRatio).clamp(120.0, screenSize.height),
            child: AspectRatio(aspectRatio: vw / vh, child: VideoPlayer(ctrl)),
          ),
        );
    }
  }

  Widget _buildLockedOverlay() {
    return SafeArea(
      child: Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: IconButton(
            style: IconButton.styleFrom(backgroundColor: Colors.black54),
            icon: Icon(Icons.lock_rounded, color: widget.accentColor),
            onPressed: () => setState(() => _isLocked = false),
          ),
        ),
      ),
    );
  }

  Widget _buildFullControls(VideoPlayerController? ctrl, VideoPlayerValue? val) {
    final pos = val?.position ?? Duration.zero;
    final dur = val?.duration ?? Duration.zero;
    final sliderMax = dur.inMilliseconds > 0 ? dur.inMilliseconds.toDouble() : 1.0;

    return SafeArea(
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            decoration: const BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black87, Colors.transparent]),
            ),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                  onPressed: () {
                    _saveResumeNow();
                    Navigator.pop(context);
                  },
                ),
                Expanded(
                  child: Text(p.basename(_currentPath), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13), overflow: TextOverflow.ellipsis),
                ),
                // MX Player-style HW / HW+ quick toggle badge
                GestureDetector(
                  onTap: _toggleHwPlusBoost,
                  child: Container(
                    margin: const EdgeInsets.only(right: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: _hwPlusEnabled ? widget.accentColor.withOpacity(0.28) : Colors.white12,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: _hwPlusEnabled ? widget.accentColor : Colors.white24),
                    ),
                    child: Text(
                      _hwPlusEnabled ? 'HW+' : 'HW',
                      style: TextStyle(color: _hwPlusEnabled ? widget.accentColor : Colors.white70, fontSize: 10, fontWeight: FontWeight.w900),
                    ),
                  ),
                ),
                if (_playbackSpeed != 1.0)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: widget.accentColor.withOpacity(0.22), borderRadius: BorderRadius.circular(6)),
                      child: Text('${_playbackSpeed}x', style: TextStyle(color: widget.accentColor, fontSize: 11, fontWeight: FontWeight.bold)),
                    ),
                  ),
                IconButton(
                  icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
                  tooltip: 'More Options',
                  onPressed: _showMoreMenu,
                ),
              ],
            ),
          ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _toggleControls,
              child: const SizedBox.expand(),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 12),
            decoration: const BoxDecoration(
              gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Colors.black87, Colors.transparent]),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Text(_fmtDur(pos), style: const TextStyle(color: Colors.white, fontSize: 11)),
                    Expanded(
                      child: Slider(
                        value: pos.inMilliseconds.clamp(0, dur.inMilliseconds).toDouble(),
                        max: sliderMax,
                        activeColor: widget.accentColor,
                        inactiveColor: Colors.white24,
                        onChanged: ctrl == null ? null : (v) => ctrl.seekTo(Duration(milliseconds: v.round())),
                        onChangeEnd: (_) => _saveResumeNow(),
                      ),
                    ),
                    Text(_fmtDur(dur), style: const TextStyle(color: Colors.white70, fontSize: 11)),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.lock_open_rounded, color: Colors.white70, size: 20),
                          onPressed: () => setState(() => _isLocked = true),
                        ),
                        IconButton(
                          tooltip: _loopMode == 0 ? 'Loop: Off' : (_loopMode == 1 ? 'Loop: All' : 'Loop: 1'),
                          icon: Icon(
                            _loopMode == 2 ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                            color: _loopMode > 0 ? widget.accentColor : Colors.white70,
                            size: 20,
                          ),
                          onPressed: _cycleLoopMode,
                        ),
                        IconButton(
                          tooltip: _shuffle ? 'Shuffle: On' : 'Shuffle: Off',
                          icon: Icon(Icons.shuffle_rounded, color: _shuffle ? widget.accentColor : Colors.white70, size: 20),
                          onPressed: _toggleShuffle,
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 30),
                          onPressed: widget.playlist.length > 1 ? _playPrevVideo : null,
                        ),
                        const SizedBox(width: 10),
                        IconButton(
                          style: IconButton.styleFrom(backgroundColor: widget.accentColor, padding: const EdgeInsets.all(11)),
                          icon: Icon((val?.isPlaying ?? false) ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 30),
                          onPressed: ctrl == null
                              ? null
                              : () {
                                  val!.isPlaying ? ctrl.pause() : ctrl.play();
                                  _saveResumeNow();
                                  setState(() {});
                                },
                        ),
                        const SizedBox(width: 10),
                        IconButton(
                          icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 30),
                          onPressed: (widget.playlist.length > 1 || _upNextQueue.isNotEmpty) ? () => _playNextVideo() : null,
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Video List & Queue',
                          icon: Badge(
                            isLabelVisible: _upNextQueue.isNotEmpty,
                            label: Text('${_upNextQueue.length}'),
                            backgroundColor: widget.accentColor,
                            child: const Icon(Icons.queue_music_rounded, color: Colors.white70, size: 20),
                          ),
                          onPressed: _showVideoListSheet,
                        ),
                        IconButton(
                          icon: const Icon(Icons.subtitles_rounded, color: Colors.white70, size: 20),
                          tooltip: 'Subtitle Studio',
                          onPressed: () => setState(() {
                            _showSubtitleStudio = true;
                            _showControls = false;
                          }),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
