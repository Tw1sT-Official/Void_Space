import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Official Tw1sT 6.0-Second Industrial-Tech Glitch Splash Screen for Flutter Apps.
///
/// Timed millisecond-for-millisecond to match `assets/twist_intro_audio.wav` (6.0s):
///   - 0.00s - 2.15s : Boot scan bar, rotating reticle, exact triangle laser trace + center blade
///   - 2.15s         : Hard logo impact slam, triangle shockwave, data sparks, crimson flash
///   - 2.15s - 4.22s : Synced chromatic glitch bursts & 5-stage 4-corner morph
///   - 4.25s - 4.75s : Asterisk (*) redaction seal across all 4 corners
///   - 4.75s - 6.00s : Clean formal lock-in hold -> fade to nextScreen
class Tw1sTSplashScreen extends StatefulWidget {
  final String logoAssetPath;
  final Widget nextScreen;
  final Duration duration;
  final bool allowTapSkip;
  final Future<void> Function()? onStartAudio;
  final VoidCallback? onStopAudio;

  const Tw1sTSplashScreen({
    super.key,
    required this.logoAssetPath,
    required this.nextScreen,
    this.duration = const Duration(milliseconds: 6000),
    this.allowTapSkip = true,
    this.onStartAudio,
    this.onStopAudio,
  });

  @override
  State<Tw1sTSplashScreen> createState() => _Tw1sTSplashScreenState();
}

class _Tw1sTSplashScreenState extends State<Tw1sTSplashScreen>
    with SingleTickerProviderStateMixin {
  static const double _totalSec = 6.0;
  static const String _glyphs = '⟁◈⌑⌖ΞΨΩ∆░▒▓01';

  late final AnimationController _controller;
  late final List<_Spark> _sparks;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _sparks = _buildSparks();
    _controller = AnimationController(vsync: this, duration: widget.duration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _goNext();
        }
      });
    _start();
  }

  /// Waits for the first frame, then the audio, so both begin together.
  Future<void> _start() async {
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    if (!mounted || _navigated) return;
    try {
      await widget.onStartAudio?.call().timeout(const Duration(seconds: 1));
    } catch (e) {
      debugPrint('Intro audio did not start: $e');
    }
    if (mounted && !_navigated) _controller.forward();
  }

  List<_Spark> _buildSparks() {
    const count = 72;
    return List.generate(count, (i) {
      final angle = (math.pi * 2 * i) / count + (_rand(i * 3.1) - 0.5) * 0.25;
      final speed = 220 + _rand(i * 7.3) * 860;
      return _Spark(
        vx: math.cos(angle) * speed,
        vy: math.sin(angle) * speed,
        w: 2 + _rand(i * 11.7) * 7,
        h: 1.5 + _rand(i * 13.3) * 2.5,
        drag: 0.91 + _rand(i * 5.9) * 0.045,
        life: 0.8 + _rand(i * 17.1) * 2.2,
        white: _rand(i * 23.7) > 0.74,
        driftY: -(25 + _rand(i * 19.3) * 55),
      );
    });
  }

  void _goNext() {
    if (_navigated || !mounted) return;
    _navigated = true;
    widget.onStopAudio?.call();
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 420),
        pageBuilder: (_, __, ___) => widget.nextScreen,
        transitionsBuilder: (_, anim, __, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  @override
  void dispose() {
    widget.onStopAudio?.call();
    _controller.dispose();
    super.dispose();
  }

  double _rand(double seed) {
    final x = math.sin(seed * 127.1 + 311.7) * 43758.5453123;
    return x - x.floorToDouble();
  }

  double _glitchAt(double t) {
    const windows = [
      [0.65, 0.85, 0.65],
      [1.48, 1.66, 0.72],
      [2.15, 2.55, 1.00],
      [2.78, 3.05, 0.95],
      [3.38, 3.62, 0.85],
      [3.94, 4.22, 0.78],
    ];
    double g = 0;
    for (final w in windows) {
      if (t >= w[0] && t <= w[1]) {
        final local = 1 - (((t - w[0]) / (w[1] - w[0])) * 2 - 1).abs() * 0.35;
        g = math.max(g, w[2] * local);
      }
    }
    return g;
  }

  String _pickStage(double t, List<String> stages) {
    const cuts = [1.15, 2.15, 3.15, 3.95];
    int idx = 0;
    for (int i = 0; i < cuts.length; i++) {
      if (t >= cuts[i]) idx = i + 1;
    }
    return stages[idx];
  }

  double _transitionGlitch(double t) {
    const cuts = [1.15, 2.15, 3.15, 3.95];
    double g = 0;
    for (final c in cuts) {
      final d = (t - c).abs();
      if (d < 0.16) g = math.max(g, 1 - d / 0.16);
    }
    return g;
  }

  String _scramble(String target, double revealP, int seed, double gAmt) {
    final locked = (revealP.clamp(0.0, 1.0) * target.length).floor();
    final buf = StringBuffer();
    for (int i = 0; i < target.length; i++) {
      final ch = target[i];
      if (ch == ' ' || ch == '·' || ch == '/' || ch == '°') {
        buf.write(ch);
        continue;
      }
      final gl = gAmt > 0.2 && _rand(seed + i * 17.0) < gAmt * 0.55;
      if (i < locked && !gl) {
        buf.write(ch);
      } else {
        buf.write(_glyphs[(_rand(seed + i * 31.0) * _glyphs.length).floor()]);
      }
    }
    return buf.toString();
  }

  String _sealAsterisk(String target, double sealP, int seed) {
    final count = (sealP.clamp(0.0, 1.0) * target.length).floor();
    final buf = StringBuffer();
    for (int i = 0; i < target.length; i++) {
      final ch = target[i];
      if (ch == ' ' || ch == '·' || ch == '⟁' || ch == '■' || ch == '⌖') {
        buf.write(ch);
      } else if (i < count) {
        buf.write('*');
      } else if (i < count + 3 && sealP > 0 && sealP < 1) {
        buf.write(_glyphs[(_rand(seed + i * 37.0) * _glyphs.length).floor()]);
      } else {
        buf.write(ch);
      }
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.allowTapSkip ? _goNext : null,
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final t = _controller.value * _totalSec;
              final size = MediaQuery.sizeOf(context);
              final minDim = math.min(size.width, size.height);
              final logoSize = minDim * 0.64;

              final glitch = _glitchAt(t);
              final hudGlitch = t >= 4.75 ? 0.0 : math.max(glitch, _transitionGlitch(t) * 0.9);
              final seed = (t * 48).floor();

              // Exact camera impact shake (2.15s -> 2.58s)
              double shakeX = 0;
              double shakeY = 0;
              if (t >= 2.15 && t < 2.58) {
                final decay = 1 - (t - 2.15) / 0.43;
                final amp = minDim * 0.02 * decay * decay;
                shakeX = (_rand((t * 140).floorToDouble()) - 0.5) * 2 * amp;
                shakeY = (_rand((t * 140).floorToDouble() + 77) - 0.5) * 2 * amp;
              } else if (glitch > 0.65) {
                shakeX = (_rand((t * 90).floorToDouble()) - 0.5) * 2 * minDim * 0.005 * glitch;
              }

              final slamP = ((t - 2.14) / 0.22).clamp(0.0, 1.0);
              final easeQuart = 1 - math.pow(1 - slamP, 4).toDouble();
              final scale = slamP < 1 ? 1.32 - 0.32 * easeQuart : 1.0;

              final revealP = ((t - 0.12) / 0.85).clamp(0.0, 1.0);
              final sealP = ((t - 4.25) / 0.50).clamp(0.0, 1.0);

              String fmtCorner(List<String> stages, int sOff, int sealSeed) {
                final raw = _pickStage(t, stages);
                if (sealP > 0) return _sealAsterisk(raw, sealP, sealSeed);
                return _scramble(raw, revealP, seed + sOff, hudGlitch);
              }

              final tl = fmtCorner(
                ['113014', '11 · 30 · 2014', '0x1B976', '00011011 10010111 0110', '⟁ XI · XXX · MMXIV'],
                1, 101,
              );
              final tr = fmtCorner(
                ['TW1ST', '01010100 01010111 00110001', '— ·—— ·———— ··· —', '⟁ ◈ Ξ Ψ ⌑ · 無規則', '⟁ ツイスト'],
                47, 202,
              );
              final bl = fmtCorner(
                ['#FF0000 · #000000', '255.0.0 · 0.0.0', '0° 100% 50% · 0° 0% 0%', '0·100·100·0 · 0·0·0·100', '■ #FF0000 · #000000'],
                93, 303,
              );
              final br = fmtCorner(
                ['⌖ 12.8797°N · 121.7740°E', '⌖ 14.5176°N · 121.0509°E', '12°52\'N 121°46\'E', '12.88°N 121.77°E · 14.52°N 121.05°E', '⌖ 12.8797°N 121.7740°E · 14.5176°N 121.0509°E'],
                139, 404,
              );

              final hudAlpha = t < 0.35
                  ? t / 0.35
                  : (t > 5.2 ? (1 - (t - 5.2) / 0.6).clamp(0.58, 1.0) : 1.0);

              final hudStyle = TextStyle(
                fontFamily: 'monospace',
                fontSize: math.max(9.0, minDim * 0.02),
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
              );

              final dropout = glitch > 0.85 && _rand(seed + 11.0) > 0.86;
              final shiftX = minDim * 0.022 * glitch * (0.55 + _rand(seed.toDouble()) * 0.9);
              final flashAlpha = (t >= 2.15 && t < 2.27)
                  ? math.pow(1 - (t - 2.15) / 0.12, 2).toDouble() * 0.35
                  : 0.0;

              return Stack(
                fit: StackFit.expand,
                children: [
                  Transform.translate(
                    offset: Offset(shakeX, shakeY),
                    child: CustomPaint(
                      painter: _Tw1sTIndustrialPainter(
                        t: t,
                        logoSize: logoSize,
                        glitch: glitch,
                        sparks: _sparks,
                      ),
                    ),
                  ),
                  if (t >= 2.14)
                    Center(
                      child: Transform.translate(
                        offset: Offset(shakeX, shakeY),
                        child: Transform.scale(
                          scale: scale,
                          child: dropout
                              ? Opacity(
                                  opacity: 0.65,
                                  child: ColorFiltered(
                                    colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcATop),
                                    child: Image.asset(widget.logoAssetPath, width: logoSize, height: logoSize),
                                  ),
                                )
                              : Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    if (glitch > 0.04)
                                      Transform.translate(
                                        offset: Offset(-shiftX, 0),
                                        child: Opacity(
                                          opacity: (0.82 * glitch).clamp(0.0, 1.0),
                                          child: ColorFiltered(
                                            colorFilter: const ColorFilter.mode(Color(0xFFFF162E), BlendMode.srcATop),
                                            child: Image.asset(widget.logoAssetPath, width: logoSize, height: logoSize),
                                          ),
                                        ),
                                      ),
                                    if (glitch > 0.04)
                                      Transform.translate(
                                        offset: Offset(shiftX, 0),
                                        child: Opacity(
                                          opacity: (0.72 * glitch).clamp(0.0, 1.0),
                                          child: ColorFiltered(
                                            colorFilter: const ColorFilter.mode(Color(0xFFC3E8FF), BlendMode.srcATop),
                                            child: Image.asset(widget.logoAssetPath, width: logoSize, height: logoSize),
                                          ),
                                        ),
                                      ),
                                    Image.asset(widget.logoAssetPath, width: logoSize, height: logoSize),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  if (flashAlpha > 0)
                    IgnorePointer(
                      child: Container(color: Color.fromRGBO(255, 26, 46, flashAlpha)),
                    ),
                  SafeArea(
                    child: Opacity(
                      opacity: hudAlpha,
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(child: Text(tl, overflow: TextOverflow.ellipsis, style: hudStyle.copyWith(color: const Color(0xCCE1E2E8)))),
                                const SizedBox(width: 8),
                                Flexible(child: Text(tr, textAlign: TextAlign.right, overflow: TextOverflow.ellipsis, style: hudStyle.copyWith(color: const Color(0xEBFF1A2E)))),
                              ],
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(child: Text(bl, overflow: TextOverflow.ellipsis, style: hudStyle.copyWith(color: const Color(0xD6FF1A2E)))),
                                const SizedBox(width: 8),
                                Flexible(child: Text(br, textAlign: TextAlign.right, overflow: TextOverflow.ellipsis, style: hudStyle.copyWith(color: const Color(0xC2C3C6D0)))),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Spark {
  final double vx, vy, w, h, drag, life, driftY;
  final bool white;
  const _Spark({
    required this.vx,
    required this.vy,
    required this.w,
    required this.h,
    required this.drag,
    required this.life,
    required this.white,
    required this.driftY,
  });
}

class _Tw1sTIndustrialPainter extends CustomPainter {
  final double t;
  final double logoSize;
  final double glitch;
  final List<_Spark> sparks;

  _Tw1sTIndustrialPainter({
    required this.t,
    required this.logoSize,
    required this.glitch,
    required this.sparks,
  });

  double _easeOutExpo(double v) => v >= 1 ? 1 : 1 - math.pow(2, -10 * v).toDouble();
  double _easeOutQuart(double v) => 1 - math.pow(1 - v, 4).toDouble();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w * 0.5;
    final cy = h * 0.5;
    final minDim = math.min(w, h);
    final lx = cx - logoSize * 0.5;
    final ly = cy - logoSize * 0.5;

    // Exact measured Tw1sT Logo.png triangle vertices
    final top = Offset(lx + logoSize * 0.5000, ly + logoSize * 0.0540);
    final bl = Offset(lx + logoSize * 0.0723, ly + logoSize * 0.7217);
    final br = Offset(lx + logoSize * 0.9265, ly + logoSize * 0.7217);
    final triMidY = (top.dy + bl.dy) * 0.52;

    // Subtle crimson core glow after 2.15s impact (plain pure black background — no grid lines)
    if (t >= 2.15) {
      final glowA = t < 2.6 ? 0.24 - ((t - 2.15) / 0.45) * 0.12 : 0.12;
      final glowPaint = Paint()
        ..shader = RadialGradient(
          colors: [Color.fromRGBO(255, 20, 42, glowA), Colors.transparent],
        ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: logoSize * 0.65));
      canvas.drawRect(Offset.zero & size, glowPaint);
    }

    // 4 Corner brackets
    final pad = minDim * 0.04;
    final arm = minDim * 0.04;
    final hudAlpha = t < 0.35 ? t / 0.35 : 1.0;
    final bracketPaint = Paint()
      ..color = Color.fromRGBO(255, 26, 46, 0.55 * hudAlpha)
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke;
    for (final c in [
      [pad, pad, 1.0, 1.0],
      [w - pad, pad, -1.0, 1.0],
      [pad, h - pad, 1.0, -1.0],
      [w - pad, h - pad, -1.0, -1.0],
    ]) {
      final path = Path()
        ..moveTo(c[0], c[1] + c[3] * arm)
        ..lineTo(c[0], c[1])
        ..lineTo(c[0] + c[2] * arm, c[1]);
      canvas.drawPath(path, bracketPaint);
    }

    // Boot scan bar (0.00s -> 2.15s)
    if (t < 2.15) {
      final scanY = pad + ((t * 1.15) % 1.0) * (h - pad * 2);
      canvas.drawLine(
        Offset(pad, scanY),
        Offset(w - pad, scanY),
        Paint()
          ..color = const Color(0xB3FF1A2E)
          ..strokeWidth = 1.6,
      );
    }

    // Rotating segmented reticle & exact triangle laser trace (0.35s -> 2.45s)
    if (t >= 0.35 && t < 2.45) {
      final fade = t < 2.15 ? 1.0 : (1 - (t - 2.15) / 0.3).clamp(0.0, 1.0);
      final retP = _easeOutExpo(((t - 0.35) / 0.8).clamp(0.0, 1.0));
      final ringPaint = Paint()
        ..color = Color.fromRGBO(255, 255, 255, 0.18 * fade * retP)
        ..strokeWidth = 1.5
        ..style = PaintingStyle.stroke;
      final rad = logoSize * 0.48 * retP;
      const segs = 12;
      for (int i = 0; i < segs; i++) {
        final a0 = t * 0.45 + (math.pi * 2 * i) / segs;
        canvas.drawArc(
          Rect.fromCircle(center: Offset(cx, triMidY), radius: rad),
          a0,
          (math.pi * 2 / segs) * 0.55,
          false,
          ringPaint,
        );
      }

      if (t >= 1.05) {
        final vp = ((t - 1.05) / 0.9).clamp(0.0, 1.0);
        final laserPaint = Paint()
          ..color = Color.fromRGBO(255, 26, 46, 0.95 * fade)
          ..strokeWidth = 2.8
          ..strokeCap = StrokeCap.round;

        void drawSeg(Offset a, Offset b, double prog) {
          if (prog <= 0) return;
          canvas.drawLine(a, Offset.lerp(a, b, prog)!, laserPaint);
        }

        final sideP = _easeOutQuart((vp * 1.45).clamp(0.0, 1.0));
        final baseP = _easeOutQuart(((vp - 0.48) * 2.0).clamp(0.0, 1.0));
        drawSeg(top, bl, sideP);
        drawSeg(top, br, sideP);
        if (baseP > 0) {
          final mid = Offset(cx, bl.dy);
          drawSeg(bl, mid, baseP);
          drawSeg(br, mid, baseP);
        }

        if (t >= 1.82) {
          final bp = _easeOutExpo(((t - 1.82) / 0.3).clamp(0.0, 1.0));
          final bladeEnd = Offset(top.dx, ly + logoSize * 0.975);
          canvas.drawLine(
            top,
            Offset.lerp(top, bladeEnd, bp)!,
            Paint()
              ..color = Color.fromRGBO(255, 255, 255, 0.92 * fade)
              ..strokeWidth = 2.2,
          );
        }
      }
    }

    // Exact-aligned expanding triangle shockwave (2.15s -> 3.05s)
    if (t >= 2.15 && t < 3.05) {
      final sp = (t - 2.15) / 0.9;
      final sc = 1 + _easeOutExpo(sp) * 0.92;
      Offset expand(Offset pt) => Offset(cx + (pt.dx - cx) * sc, triMidY + (pt.dy - triMidY) * sc);
      final path = Path()
        ..moveTo(expand(top).dx, expand(top).dy)
        ..lineTo(expand(bl).dx, expand(bl).dy)
        ..lineTo(expand(br).dx, expand(br).dy)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..color = Color.fromRGBO(255, 26, 46, (1 - sp) * 0.72)
          ..strokeWidth = math.max(1.5, (1 - sp) * 6)
          ..style = PaintingStyle.stroke,
      );
    }

    // Rectangular industrial data-sparks (2.15s+)
    if (t >= 2.15) {
      final et = t - 2.15;
      final scale = minDim / 1080;
      for (final p in sparks) {
        if (et > p.life) continue;
        final lifeRatio = 1 - et / p.life;
        final damp = (1 - math.pow(p.drag, et * 60).toDouble()) / (1 - p.drag);
        final px = cx + (p.vx * damp) / 60 * scale;
        final py = cy + ((p.vy * damp) / 60 + p.driftY * et) * scale;
        final color = p.white
            ? Color.fromRGBO(235, 240, 248, lifeRatio * 0.85)
            : Color.fromRGBO(255, 26, 46, lifeRatio * 0.9);
        canvas.drawRect(Rect.fromLTWH(px, py, p.w * scale, p.h * scale), Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _Tw1sTIndustrialPainter old) =>
      old.t != t || old.logoSize != logoSize;
}
