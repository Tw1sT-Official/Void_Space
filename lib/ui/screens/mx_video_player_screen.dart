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

enum _AspectMode { fit, fill, crop, stretch }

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
  // Default: rotatable landscape (both left & right), toggleable to free auto-rotate (including portrait!)
  bool _freePortraitEnabled = false;
  double _playbackSpeed = 1.0;
  _AspectMode _aspectMode = _AspectMode.fit;
  double _zoomScale = 1.0;
  Timer? _hideTimer;
  Timer? _pauseAutoStopTimer;

  // Gesture-only edge visual bars (Left = Brightness, Right = Volume)
  bool _showBrightnessBar = false;
  bool _showVolumeBar = false;
  double _brightnessVal = 0.5;
  double _volumeVal = 0.5;

  // MX Player-Style Smooth Horizontal Seek State + Live Frame Scrubbing
  String? _hudLabel;
  IconData? _hudIcon;
  double _dragAccumDx = 0.0;
  Duration _gestureStartPos = Duration.zero;
  Duration? _pendingSeekPos;
  DateTime _lastLiveSeekAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _liveSeekInFlight = false;

  // Subtitles
  List<_SubCue> _subtitles = [];
  String? _subtitleFileName;
  double _subFontSize = 16;
  final Color _subColor = Colors.white;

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
          if (inPip) _showControls = false;
        });
      },
    );
    // Start in rotatable landscape (supports both left & right landscape!)
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _loadVideo(_currentPath, seekMs: widget.initialPositionMs);
  }

  @override
  void dispose() {
    _pauseAutoStopTimer?.cancel();
    NativeBridge.setVideoPlayingState(false);
    NativeBridge.setKeepScreenOn(false);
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
    });
    await _controller?.dispose();
    try {
      final ctrl = VideoPlayerController.file(File(path));
      await ctrl.initialize();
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
      // Allow portrait + both landscapes freely!
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      _flashHud('Auto-Rotate (Portrait + Landscape)', Icons.screen_rotation_rounded);
    } else {
      // Sensor landscape (rotates smoothly between both landscape sides)
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      _flashHud('Rotatable Landscape', Icons.stay_current_landscape_rounded);
    }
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
    for (final c in _subtitles) {
      if (pos >= c.start && pos <= c.end) return c.text;
    }
    return '';
  }

  void _onTick() {
    final playing = _controller?.value.isPlaying ?? false;
    _syncPauseAutoStop(playing);
    if (mounted) setState(() {});
  }

  void _scheduleHideControls() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && (_controller?.value.isPlaying ?? false)) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _scheduleHideControls();
  }

  void _cycleAspect() {
    setState(() {
      _aspectMode = _AspectMode.values[(_aspectMode.index + 1) % _AspectMode.values.length];
      _zoomScale = 1.0;
    });
    _flashHud('Aspect: ${_aspectMode.name.toUpperCase()}', Icons.aspect_ratio_rounded);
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
                leading: const Icon(Icons.subtitles_rounded, color: Colors.white70),
                title: Text(_subtitleFileName ?? 'Subtitles (.srt / .vtt)', style: const TextStyle(color: Colors.white, fontSize: 13)),
                onTap: () {
                  Navigator.pop(ctx);
                  _openSubtitleMenu();
                },
              ),
              ListTile(
                dense: true,
                leading: Icon(_freePortraitEnabled ? Icons.screen_rotation_rounded : Icons.stay_current_landscape_rounded, color: Colors.white70),
                title: Text(_freePortraitEnabled ? 'Auto-Rotate (Portrait + Landscape)' : 'Rotatable Landscape', style: const TextStyle(color: Colors.white, fontSize: 13)),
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
    Future.delayed(const Duration(milliseconds: 850), () {
      if (mounted && _pendingSeekPos == null) {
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

  void _openSubtitleMenu() {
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

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('SUBTITLES', style: TextStyle(color: widget.accentColor, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
              const SizedBox(height: 8),
              Text(_subtitleFileName != null ? 'Loaded: $_subtitleFileName' : 'No subtitle loaded', style: const TextStyle(color: Colors.white70, fontSize: 12)),
              Row(
                children: [
                  const Text('Size', style: TextStyle(color: Colors.white60, fontSize: 12)),
                  Expanded(
                    child: Slider(
                      value: _subFontSize,
                      min: 12,
                      max: 28,
                      activeColor: widget.accentColor,
                      onChanged: (v) {
                        setState(() => _subFontSize = v);
                        setModal(() {});
                      },
                    ),
                  ),
                ],
              ),
              if (subs.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Text('No .srt or .vtt files in this video folder.', style: TextStyle(color: Colors.white54, fontSize: 12)),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: subs.length,
                    itemBuilder: (_, i) => ListTile(
                      dense: true,
                      leading: Icon(Icons.subtitles_rounded, color: widget.accentColor, size: 18),
                      title: Text(p.basename(subs[i].path), style: const TextStyle(color: Colors.white, fontSize: 13)),
                      onTap: () {
                        _loadSubtitleFile(subs[i].path);
                        Navigator.pop(ctx);
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _fmtDur(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;
    final val = ctrl?.value;
    final subText = _activeSubtitleText();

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
              onVerticalDragStart: _isLocked
                  ? null
                  : (details) async {
                      _brightnessVal = await NativeBridge.getBrightness();
                      _volumeVal = await NativeBridge.getVolume();
                      final w = MediaQuery.of(context).size.width;
                      if (!mounted) return;
                      setState(() {
                        if (details.globalPosition.dx < w * 0.5) {
                          _showBrightnessBar = true;
                          _showVolumeBar = false;
                        } else {
                          _showVolumeBar = true;
                          _showBrightnessBar = false;
                        }
                      });
                    },
              onVerticalDragUpdate: _isLocked
                  ? null
                  : (details) {
                      final delta = -details.delta.dy / 220.0;
                      if (_showBrightnessBar) {
                        _brightnessVal = (_brightnessVal + delta).clamp(0.01, 1.0);
                        NativeBridge.setBrightness(_brightnessVal);
                        setState(() {});
                      } else if (_showVolumeBar) {
                        _volumeVal = (_volumeVal + delta).clamp(0.0, 1.0);
                        NativeBridge.setVolume(_volumeVal);
                        setState(() {});
                      }
                    },
              onVerticalDragEnd: (_) {
                if (!_isLocked) {
                  setState(() {
                    _showBrightnessBar = false;
                    _showVolumeBar = false;
                  });
                }
              },
              onHorizontalDragStart: _isLocked
                  ? null
                  : (_) {
                      _dragAccumDx = 0.0;
                      _gestureStartPos = val.position;
                      _pendingSeekPos = _gestureStartPos;
                      _lastLiveSeekAt = DateTime.fromMillisecondsSinceEpoch(0);
                    },
              onHorizontalDragUpdate: _isLocked
                  ? null
                  : (details) {
                      // MX Player-calibrated seek sensitivity: ~1 second per ~7 logical pixels
                      // (~25-30 seconds for a half-screen swipe regardless of total movie length)
                      _dragAccumDx += details.delta.dx;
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
                      // Live video frame scrubbing while dragging (throttled ~120ms for smooth decoder preview)
                      final now = DateTime.now();
                      if (!_liveSeekInFlight && now.difference(_lastLiveSeekAt).inMilliseconds >= 120) {
                        _lastLiveSeekAt = now;
                        _liveSeekInFlight = true;
                        ctrl.seekTo(next).whenComplete(() {
                          _liveSeekInFlight = false;
                        });
                      }
                    },
              onHorizontalDragEnd: (_) async {
                if (!_isLocked && _pendingSeekPos != null) {
                  final target = _pendingSeekPos!;
                  _pendingSeekPos = null;
                  await ctrl.seekTo(target);
                  _saveResumeNow();
                  if (mounted) {
                    setState(() {
                      _hudLabel = null;
                      _hudIcon = null;
                    });
                  }
                }
              },
              child: InteractiveViewer(
                panEnabled: !_isLocked,
                scaleEnabled: !_isLocked,
                minScale: 0.8,
                maxScale: 3.0,
                onInteractionUpdate: (d) => _zoomScale = d.scale,
                child: Center(child: _buildFittedVideo(ctrl, val)),
              ),
            ),

          if (_showBrightnessBar)
            Positioned(
              left: 22,
              top: 0,
              bottom: 0,
              child: Center(
                child: _buildEdgeVerticalBar(icon: Icons.brightness_6_rounded, value: _brightnessVal, accent: widget.accentColor),
              ),
            ),

          if (_showVolumeBar)
            Positioned(
              right: 22,
              top: 0,
              bottom: 0,
              child: Center(
                child: _buildEdgeVerticalBar(
                  icon: _volumeVal == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  value: _volumeVal,
                  accent: widget.accentColor,
                ),
              ),
            ),

          if (subText.isNotEmpty)
            Positioned(
              left: 20,
              right: 20,
              bottom: _showControls ? 110 : 28,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(color: Colors.black.withOpacity(0.68), borderRadius: BorderRadius.circular(8)),
                  child: Text(subText, textAlign: TextAlign.center, style: TextStyle(color: _subColor, fontSize: _subFontSize, fontWeight: FontWeight.w600)),
                ),
              ),
            ),

          if (_hudLabel != null)
            Center(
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

          if (_showControls && !_inPipMode) _isLocked ? _buildLockedOverlay() : _buildFullControls(ctrl, val),
        ],
      ),
    );
  }

  Widget _buildEdgeVerticalBar({required IconData icon, required double value, required Color accent}) {
    return Container(
      width: 40,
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
              heightFactor: value.clamp(0.0, 1.0),
              child: Container(decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(4))),
            ),
          ),
          const SizedBox(height: 8),
          Text('${(value * 100).round()}%', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  Widget _buildFittedVideo(VideoPlayerController ctrl, VideoPlayerValue val) {
    final child = AspectRatio(aspectRatio: val.aspectRatio, child: VideoPlayer(ctrl));
    switch (_aspectMode) {
      case _AspectMode.fit:
        return Transform.scale(scale: _zoomScale, child: child);
      case _AspectMode.fill:
      case _AspectMode.crop:
        return SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(width: val.size.width, height: val.size.height, child: VideoPlayer(ctrl)),
          ),
        );
      case _AspectMode.stretch:
        return SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.fill,
            child: SizedBox(width: val.size.width, height: val.size.height, child: VideoPlayer(ctrl)),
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
                    IconButton(
                      icon: const Icon(Icons.lock_open_rounded, color: Colors.white70, size: 20),
                      onPressed: () => setState(() => _isLocked = true),
                    ),
                    // Clean controls without backward/forward buttons
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 30),
                          onPressed: _currentIndex > 0
                              ? () {
                                  _currentIndex--;
                                  _loadVideo(_currentPath);
                                }
                              : null,
                        ),
                        const SizedBox(width: 14),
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
                        const SizedBox(width: 14),
                        IconButton(
                          icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 30),
                          onPressed: _currentIndex < widget.playlist.length - 1
                              ? () {
                                  _currentIndex++;
                                  _loadVideo(_currentPath);
                                }
                              : null,
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.aspect_ratio_rounded, color: Colors.white70, size: 20),
                      onPressed: _cycleAspect,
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
