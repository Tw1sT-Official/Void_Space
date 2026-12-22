import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Drop-in Tw1sT Industrial-Tech Glitch Splash Screen for Flutter Apps.
///
/// Usage:
///   MaterialApp(
///     home: Tw1sTSplashScreen(
///       logoAssetPath: 'assets/Tw1sT Logo.png',
///       nextScreen: const HomeScreen(),
///     ),
///   );
class Tw1sTSplashScreen extends StatefulWidget {
  final String logoAssetPath;
  final Widget nextScreen;
  final Duration duration;
  final bool allowTapSkip;
  final VoidCallback? onStartAudio;
  final VoidCallback? onStopAudio;

  const Tw1sTSplashScreen({
    super.key,
    required this.logoAssetPath,
    required this.nextScreen,
    this.duration = const Duration(milliseconds: 3600),
    this.allowTapSkip = true,
    this.onStartAudio,
    this.onStopAudio,
  });

  @override
  State<Tw1sTSplashScreen> createState() => _Tw1sTSplashScreenState();
}

class _Tw1sTSplashScreenState extends State<Tw1sTSplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    widget.onStartAudio?.call();
    _controller = AnimationController(vsync: this, duration: widget.duration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _goNext();
        }
      })
      ..forward();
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
    _controller.dispose();
    super.dispose();
  }

  double _rand(int seed) {
    final x = math.sin(seed * 127.1 + 311.7) * 43758.5453123;
    return x - x.floorToDouble();
  }

  String _sealAsterisk(String target, double sealP) {
    final count = (sealP.clamp(0.0, 1.0) * target.length).floor();
    final buf = StringBuffer();
    for (int i = 0; i < target.length; i++) {
      final ch = target[i];
      if (ch == ' ' || ch == '·' || ch == '⟁' || ch == '■' || ch == '⌖') {
        buf.write(ch);
      } else if (i < count) {
        buf.write('*');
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
              final p = _controller.value;
              final size = MediaQuery.sizeOf(context);
              final minDim = math.min(size.width, size.height);
              final logoSize = minDim * 0.62;

              double gAmt = 0;
              if (p >= 0.36 && p <= 0.46) {
                gAmt = 1 - (p - 0.36) / 0.1;
              } else if (p >= 0.54 && p <= 0.62) {
                gAmt = 0.85;
              } else if (p >= 0.68 && p <= 0.74) {
                gAmt = 0.65;
              }

              final seed = (p * 160).floor();
              final slamP = ((p - 0.36) / 0.08).clamp(0.0, 1.0);
              final easeQuart = 1 - math.pow(1 - slamP, 4).toDouble();
              final scale = 1.28 - 0.28 * easeQuart;
              final glitchShift = gAmt * minDim * 0.02 * (_rand(seed) - 0.5);

              final stageIdx = p < 0.25 ? 0 : (p < 0.5 ? 1 : 2);
              final sealP = ((p - 0.74) / 0.12).clamp(0.0, 1.0);

              String corner(List<String> stages) {
                final txt = stages[stageIdx];
                return sealP > 0 ? _sealAsterisk(txt, sealP) : txt;
              }

              final tl = corner(['113014', '0x1B976', '⟁ XI · XXX · MMXIV']);
              final tr = corner(['TW1ST', '— ·—— ·———— ··· —', '⟁ ツイスト']);
              final bl = corner(['#FF0000 · #000000', '255.0.0 · 0.0.0', '■ #FF0000 · #000000']);
              final br = corner(['⌖ 12.8797°N · 121.7740°E', '⌖ 14.5176°N · 121.0509°E', '⌖ 12.87°N 121.77°E · 14.51°N 121.05°E']);

              final hudStyle = TextStyle(
                fontFamily: 'monospace',
                fontSize: math.max(9.5, minDim * 0.022),
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
              );

              return Stack(
                fit: StackFit.expand,
                children: [
                  CustomPaint(
                    painter: _Tw1sTIndustrialPainter(progress: p, logoSize: logoSize, glitchAmt: gAmt),
                  ),
                  if (p >= 0.36)
                    Center(
                      child: Transform.translate(
                        offset: Offset(glitchShift, 0),
                        child: Transform.scale(
                          scale: scale,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              if (gAmt > 0.05)
                                Transform.translate(
                                  offset: Offset(-minDim * 0.015 * gAmt, 0),
                                  child: Opacity(
                                    opacity: (0.75 * gAmt).clamp(0.0, 1.0),
                                    child: ColorFiltered(
                                      colorFilter: const ColorFilter.mode(
                                        Color(0xFFFF1A2E),
                                        BlendMode.srcATop,
                                      ),
                                      child: Image.asset(widget.logoAssetPath, width: logoSize, height: logoSize),
                                    ),
                                  ),
                                ),
                              if (gAmt > 0.05)
                                Transform.translate(
                                  offset: Offset(minDim * 0.015 * gAmt, 0),
                                  child: Opacity(
                                    opacity: (0.65 * gAmt).clamp(0.0, 1.0),
                                    child: ColorFiltered(
                                      colorFilter: const ColorFilter.mode(
                                        Color(0xFFC3E8FF),
                                        BlendMode.srcATop,
                                      ),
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
                  SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(tl, style: hudStyle.copyWith(color: const Color(0xCCDFE1E8))),
                              Text(tr, style: hudStyle.copyWith(color: const Color(0xEBFF1A2E))),
                            ],
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(bl, style: hudStyle.copyWith(color: const Color(0xD6FF1A2E))),
                              Flexible(
                                child: Text(
                                  br,
                                  textAlign: TextAlign.right,
                                  overflow: TextOverflow.ellipsis,
                                  style: hudStyle.copyWith(color: const Color(0xC2C3C6D0)),
                                ),
                              ),
                            ],
                          ),
                        ],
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

class _Tw1sTIndustrialPainter extends CustomPainter {
  final double progress;
  final double logoSize;
  final double glitchAmt;

  _Tw1sTIndustrialPainter({
    required this.progress,
    required this.logoSize,
    required this.glitchAmt,
  });

  double _easeOutExpo(double t) => t >= 1 ? 1 : 1 - math.pow(2, -10 * t).toDouble();
  double _easeOutQuart(double t) => 1 - math.pow(1 - t, 4).toDouble();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w * 0.5;
    final cy = h * 0.5;
    final lx = cx - logoSize * 0.5;
    final ly = cy - logoSize * 0.5;

    // Exact measured Tw1sT Logo.png triangle vertices
    final top = Offset(lx + logoSize * 0.5000, ly + logoSize * 0.0540);
    final bl = Offset(lx + logoSize * 0.0723, ly + logoSize * 0.7217);
    final br = Offset(lx + logoSize * 0.9265, ly + logoSize * 0.7217);
    final triMidY = (top.dy + bl.dy) * 0.52;

    // Corner brackets (plain pure black background — no grid lines)
    final pad = 14.0;
    final arm = 18.0;
    final bracketPaint = Paint()
      ..color = const Color(0x8CFF1A2E)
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

    // Boot scan bar (0.0 -> 0.36)
    if (progress < 0.36) {
      final scanY = pad + ((progress * 2.8) % 1.0) * (h - pad * 2);
      canvas.drawLine(
        Offset(pad, scanY),
        Offset(w - pad, scanY),
        Paint()
          ..color = const Color(0xAAFF1A2E)
          ..strokeWidth = 1.5,
      );
    }

    // Exact triangle laser trace (0.08 -> 0.42)
    if (progress < 0.42) {
      final fade = progress < 0.36 ? 1.0 : (1 - (progress - 0.36) / 0.06).clamp(0.0, 1.0);
      final vp = ((progress - 0.08) / 0.26).clamp(0.0, 1.0);
      final laserPaint = Paint()
        ..color = Color.fromRGBO(255, 26, 46, 0.95 * fade)
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round;

      void drawSeg(Offset a, Offset b, double t) {
        if (t <= 0) return;
        canvas.drawLine(a, Offset.lerp(a, b, t)!, laserPaint);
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

      if (progress > 0.28) {
        final bp = _easeOutExpo(((progress - 0.28) / 0.08).clamp(0.0, 1.0));
        final bladeEnd = Offset(top.dx, ly + logoSize * 0.975);
        canvas.drawLine(
          top,
          Offset.lerp(top, bladeEnd, bp)!,
          Paint()
            ..color = Color.fromRGBO(255, 255, 255, 0.9 * fade)
            ..strokeWidth = 2.0,
        );
      }
    }

    // Expanding triangle shockwave (0.36 -> 0.56)
    if (progress >= 0.36 && progress < 0.56) {
      final sp = (progress - 0.36) / 0.2;
      final sc = 1 + _easeOutExpo(sp) * 0.85;
      Offset expand(Offset pt) => Offset(cx + (pt.dx - cx) * sc, triMidY + (pt.dy - triMidY) * sc);
      final path = Path()
        ..moveTo(expand(top).dx, expand(top).dy)
        ..lineTo(expand(bl).dx, expand(bl).dy)
        ..lineTo(expand(br).dx, expand(br).dy)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..color = Color.fromRGBO(255, 26, 46, (1 - sp) * 0.7)
          ..strokeWidth = math.max(1.2, (1 - sp) * 5)
          ..style = PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _Tw1sTIndustrialPainter old) =>
      old.progress != progress || old.logoSize != logoSize;
}
