import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../models/void_models.dart';
import '../../services/native_bridge.dart';

class ImageViewerScreen extends StatefulWidget {
  final List<String> imagePaths;
  final int initialIndex;
  final Color accentColor;
  final ValueChanged<String>? onSetAsBackground;

  const ImageViewerScreen({
    super.key,
    required this.imagePaths,
    required this.initialIndex,
    required this.accentColor,
    this.onSetAsBackground,
  });

  @override
  State<ImageViewerScreen> createState() => _ImageViewerScreenState();
}

class _ImageViewerScreenState extends State<ImageViewerScreen> {
  late PageController _pageController;
  late int _currentIndex;
  bool _showOverlay = true;
  bool _checkerboard = false;
  int _quarterTurns = 0;

  String get _currentPath => widget.imagePaths[_currentIndex];

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, widget.imagePaths.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _showInfo() {
    final file = File(_currentPath);
    final stat = file.statSync();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101018),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: widget.accentColor)),
        title: const Text('IMAGE DETAILS', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _infoRow('Name', p.basename(_currentPath)),
            _infoRow('Size', formatBytes(stat.size)),
            _infoRow('Modified', formatDateShort(stat.modified)),
            _infoRow('Path', _currentPath),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('CLOSE', style: TextStyle(color: widget.accentColor))),
        ],
      ),
    );
  }

  Widget _infoRow(String k, String v) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: RichText(
          text: TextSpan(
            children: [
              TextSpan(text: '$k: ', style: const TextStyle(color: Colors.white54, fontSize: 12, fontWeight: FontWeight.bold)),
              TextSpan(text: v, style: const TextStyle(color: Colors.white, fontSize: 12)),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_checkerboard) CustomPaint(painter: _CheckerboardPainter()),
          PageView.builder(
            controller: _pageController,
            itemCount: widget.imagePaths.length,
            onPageChanged: (i) => setState(() {
              _currentIndex = i;
              _quarterTurns = 0;
            }),
            itemBuilder: (_, idx) {
              return GestureDetector(
                onTap: () => setState(() => _showOverlay = !_showOverlay),
                child: InteractiveViewer(
                  minScale: 0.6,
                  maxScale: 5.0,
                  child: Center(
                    child: RotatedBox(
                      quarterTurns: idx == _currentIndex ? _quarterTurns : 0,
                      child: Image.file(
                        File(widget.imagePaths[idx]),
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_rounded, color: Colors.white38, size: 64),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          if (_showOverlay)
            SafeArea(
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    color: Colors.black.withOpacity(0.65),
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                          onPressed: () => Navigator.pop(context),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                p.basename(_currentPath),
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                '${_currentIndex + 1} / ${widget.imagePaths.length}',
                                style: const TextStyle(color: Colors.white54, fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.info_outline_rounded, color: Colors.white70),
                          onPressed: _showInfo,
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                    color: Colors.black.withOpacity(0.72),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _actionBtn(Icons.rotate_right_rounded, 'Rotate', () => setState(() => _quarterTurns = (_quarterTurns + 1) % 4)),
                        _actionBtn(
                          Icons.grid_on_rounded,
                          'Alpha BG',
                          () => setState(() => _checkerboard = !_checkerboard),
                          active: _checkerboard,
                        ),
                        if (widget.onSetAsBackground != null)
                          _actionBtn(Icons.wallpaper_rounded, 'Set App BG', () {
                            widget.onSetAsBackground!(_currentPath);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Set as Void Space background!')),
                            );
                          }),
                        _actionBtn(Icons.open_in_new_rounded, 'Open With', () => NativeBridge.openWith(_currentPath)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _actionBtn(IconData icon, String label, VoidCallback onTap, {bool active = false}) {
    final c = active ? widget.accentColor : Colors.white;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: c, size: 20),
            const SizedBox(height: 3),
            Text(label, style: TextStyle(color: c, fontSize: 10)),
          ],
        ),
      ),
    );
  }
}

class _CheckerboardPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const cell = 18.0;
    final p1 = Paint()..color = const Color(0xFF262630);
    final p2 = Paint()..color = const Color(0xFF16161E);
    for (double y = 0; y < size.height; y += cell) {
      for (double x = 0; x < size.width; x += cell) {
        final isEven = (((x / cell).floor() + (y / cell).floor()) % 2) == 0;
        canvas.drawRect(Rect.fromLTWH(x, y, cell, cell), isEven ? p1 : p2);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
