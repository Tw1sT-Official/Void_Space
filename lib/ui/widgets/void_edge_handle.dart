import 'package:flutter/material.dart';

/// Distinct Left-Side Void Space Edge Handle.
/// Visual black-triangle + crimson-border pull-tab that can be dragged vertically
/// along the left edge and tapped to open the sidebar (swiping anywhere from the
/// left edge also opens the sidebar via the Scaffold Drawer).
class VoidEdgeHandle extends StatefulWidget {
  final double yFraction;
  final Color accentColor;
  final ValueChanged<double> onYFractionChanged;
  final VoidCallback onTap;

  const VoidEdgeHandle({
    super.key,
    required this.yFraction,
    required this.accentColor,
    required this.onYFractionChanged,
    required this.onTap,
  });

  @override
  State<VoidEdgeHandle> createState() => _VoidEdgeHandleState();
}

class _VoidEdgeHandleState extends State<VoidEdgeHandle> {
  bool _isDragging = false;
  late double _localY;

  @override
  void initState() {
    super.initState();
    _localY = widget.yFraction;
  }

  @override
  void didUpdateWidget(covariant VoidEdgeHandle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isDragging) {
      _localY = widget.yFraction;
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.of(context).size.height;
    final topPx = (_localY * screenH).clamp(72.0, screenH - 120.0);

    return Positioned(
      left: 0,
      top: topPx,
      child: GestureDetector(
        onTap: widget.onTap,
        onHorizontalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) > 120) {
            widget.onTap();
          }
        },
        onVerticalDragStart: (_) => setState(() => _isDragging = true),
        onVerticalDragUpdate: (details) {
          setState(() {
            _localY = ((_localY * screenH + details.delta.dy) / screenH).clamp(0.14, 0.84);
          });
        },
        onVerticalDragEnd: (_) {
          setState(() => _isDragging = false);
          widget.onYFractionChanged(_localY);
        },
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 180),
          opacity: _isDragging ? 1.0 : 0.72,
          child: SizedBox(
            width: 24,
            height: 62,
            child: CustomPaint(
              painter: _VoidTriangleHandlePainter(
                accent: widget.accentColor,
                glowing: _isDragging,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VoidTriangleHandlePainter extends CustomPainter {
  final Color accent;
  final bool glowing;

  _VoidTriangleHandlePainter({required this.accent, required this.glowing});

  @override
  void paint(Canvas canvas, Size size) {
    // Sleek right-pointing Void Space triangular pull-tab anchored to left edge
    final path = Path()
      ..moveTo(0, 4)
      ..lineTo(size.width - 3, size.height * 0.5)
      ..lineTo(0, size.height - 4)
      ..close();

    if (glowing) {
      final glowPaint = Paint()
        ..color = accent.withOpacity(0.45)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
      canvas.drawPath(path, glowPaint);
    }

    final fillPaint = Paint()
      ..color = const Color(0xFF0A0A0F)
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, fillPaint);

    final borderPaint = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, borderPaint);

    // Subtle inner crimson dot/chevron
    final dotPaint = Paint()..color = accent.withOpacity(0.9);
    canvas.drawCircle(Offset(size.width * 0.34, size.height * 0.5), 2.5, dotPaint);
  }

  @override
  bool shouldRepaint(covariant _VoidTriangleHandlePainter oldDelegate) =>
      oldDelegate.accent != accent || oldDelegate.glowing != glowing;
}
