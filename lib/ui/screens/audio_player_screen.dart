import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import '../../engine/void_state.dart';
import '../../services/native_bridge.dart';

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
  bool _loop = false;
  bool _shuffle = false;
  Timer? _sleepTimer;
  int _sleepRemainingSec = 0;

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
    // Lightweight 500ms position/track sync; live FFT comes over EventChannel stream!
    _statusTimer = Timer.periodic(const Duration(milliseconds: 500), (_) => _syncStatus());
    _fftSub = NativeBridge.fftStream.listen((bands) {
      if (!mounted || bands.length != 32) return;
      for (int i = 0; i < 32; i++) {
        // Smooth decay for silky slim equalizer bars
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
    }

    setState(() {
      _currentPath = path;
      _posMs = pos;
      _durMs = dur > 0 ? dur : 1;
      _isPlaying = playing;
      _loop = (st['loop'] as bool?) ?? _loop;
      _shuffle = (st['shuffle'] as bool?) ?? _shuffle;
    });
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _fftSub?.cancel();
    _statusTimer?.cancel();
    _discAnim.dispose();
    super.dispose();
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

  void _setVisMode(int mode) {
    setState(() => _visMode = mode.clamp(0, 4));
    widget.state?.setAudioVisualizerMode(_visMode);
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
          if (existing.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(ctx, ''),
              child: const Text('CLEAR', style: TextStyle(color: Colors.redAccent)),
            ),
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
    final isFav = widget.state?.favoriteAudioPaths.contains(_currentPath) ?? false;

    return Scaffold(
      backgroundColor: const Color(0xFF08080D),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: Text('VOID SOUND', style: TextStyle(color: accent, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
        actions: [
          IconButton(
            icon: Icon(isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: isFav ? accent : Colors.white70),
            onPressed: () {
              widget.state?.toggleFavoriteAudio(_currentPath);
              setState(() {});
            },
          ),
          IconButton(
            icon: const Icon(Icons.stop_circle_outlined, color: Colors.redAccent),
            tooltip: 'Stop Playback',
            onPressed: () async {
              await NativeBridge.audioStop();
              if (mounted) Navigator.pop(context);
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
          child: Column(
            children: [
              // Clean Icon-Only 5-Mode Visual Switcher
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF11111A),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _modeIcon(0, Icons.graphic_eq_rounded, accent),
                    _modeIcon(1, Icons.album_rounded, accent),
                    _modeIcon(2, Icons.blur_circular_rounded, accent),
                    _modeIcon(3, Icons.music_note_rounded, accent),
                    _modeIcon(4, Icons.lyrics_rounded, accent),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Main Center Stage (Expands to fill middle space!)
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

              // Track Title + Bottom-Anchored Controls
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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    icon: Icon(Icons.shuffle_rounded, color: _shuffle ? accent : Colors.white54, size: 22),
                    onPressed: () {
                      setState(() => _shuffle = !_shuffle);
                      NativeBridge.audioSetModes(loop: _loop, shuffle: _shuffle);
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 32),
                    onPressed: () async {
                      await NativeBridge.audioPrev();
                      await _syncStatus();
                    },
                  ),
                  IconButton(
                    style: IconButton.styleFrom(backgroundColor: accent, padding: const EdgeInsets.all(15)),
                    icon: Icon(_isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 30),
                    onPressed: () async {
                      await NativeBridge.audioToggle();
                      await _syncStatus();
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 32),
                    onPressed: () async {
                      await NativeBridge.audioNext();
                      await _syncStatus();
                    },
                  ),
                  IconButton(
                    icon: Icon(Icons.repeat_rounded, color: _loop ? accent : Colors.white54, size: 22),
                    onPressed: () {
                      setState(() => _loop = !_loop);
                      NativeBridge.audioSetModes(loop: _loop, shuffle: _shuffle);
                    },
                  ),
                  InkWell(
                    onTap: _showSleepTimerDialog,
                    borderRadius: BorderRadius.circular(10),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.bedtime_rounded, color: _sleepRemainingSec > 0 ? accent : Colors.white54, size: 20),
                          if (_sleepRemainingSec > 0) ...[
                            const SizedBox(width: 3),
                            Text('${(_sleepRemainingSec / 60).ceil()}m', style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.bold)),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modeIcon(int mode, IconData icon, Color accent) {
    final active = _visMode == mode;
    return IconButton(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      constraints: const BoxConstraints(),
      icon: Icon(icon, color: active ? accent : Colors.white38, size: 20),
      onPressed: () => _setVisMode(mode),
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
    switch (_visMode) {
      case 0: // 32 Slim, Crisp Audio-Reactive Equalizer Bars with Peak Caps
        return SizedBox(
          width: double.infinity,
          height: 220,
          child: CustomPaint(painter: _SlimEqPainter(bands: _fftBands, peaks: _peaks, accent: accent)),
        );
      case 1: // Visibly Rotating Vinyl Disc
        return SizedBox(
          width: 235,
          height: 235,
          child: Transform.rotate(
            angle: _discAnim.value * 2 * pi,
            child: CustomPaint(painter: _VinylDiscPainter(accent: accent)),
          ),
        );
      case 2: // Live Pulse Ring
        final avgEnergy = _fftBands.reduce((a, b) => a + b) / _fftBands.length;
        return SizedBox(
          width: 235,
          height: 235,
          child: CustomPaint(painter: _LivePulsePainter(energy: _isPlaying ? avgEnergy : 0.08, accent: accent)),
        );
      default: // Album Cover Art
        return Container(
          width: 230,
          height: 230,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [const Color(0xFF161624), accent.withOpacity(0.45)]),
            border: Border.all(color: accent, width: 2),
          ),
          child: const Center(child: Icon(Icons.music_note_rounded, color: Colors.white, size: 88)),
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
