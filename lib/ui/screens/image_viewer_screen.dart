import 'dart:io';
import 'dart:ui' as ui;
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
  late List<String> _paths;
  late int _currentIndex;
  bool _showOverlay = true;
  bool _checkerboard = false;
  int _quarterTurns = 0;

  String get _currentPath => _paths[_currentIndex];

  @override
  void initState() {
    super.initState();
    _paths = List<String>.from(widget.imagePaths);
    _currentIndex = widget.initialIndex.clamp(0, (_paths.length - 1).clamp(0, 999999));
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _showInfo() {
    final file = File(_currentPath);
    if (!file.existsSync()) return;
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

  Future<void> _confirmDelete() async {
    final path = _currentPath;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101018),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: Colors.redAccent.withOpacity(0.6))),
        title: const Text('DELETE IMAGE', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
        content: Text('Permanently delete "${p.basename(path)}"?', style: const TextStyle(color: Colors.white70, fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL', style: TextStyle(color: Colors.white54))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await File(path).delete();
      if (!mounted) return;
      _paths.removeAt(_currentIndex);
      if (_paths.isEmpty) {
        Navigator.pop(context);
        return;
      }
      if (_currentIndex >= _paths.length) _currentIndex = _paths.length - 1;
      setState(() => _quarterTurns = 0);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Image deleted.')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Delete failed: $e')));
      }
    }
  }

  Future<void> _openCropSheet() async {
    final path = _currentPath;
    final file = File(path);
    if (!file.existsSync()) return;
    final accent = widget.accentColor;

    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('CROP IMAGE', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2)),
              const SizedBox(height: 6),
              const Text('Saves a cropped copy next to the original image.', style: TextStyle(color: Colors.white54, fontSize: 11)),
              const Divider(color: Colors.white12, height: 18),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ('1:1', 'Square 1:1', Icons.crop_square_rounded),
                  ('4:3', '4:3 Landscape', Icons.crop_landscape_rounded),
                  ('16:9', '16:9 Wide', Icons.crop_16_9_rounded),
                  ('9:16', '9:16 Portrait', Icons.crop_portrait_rounded),
                ].map((opt) => ActionChip(
                      backgroundColor: const Color(0xFF171724),
                      side: BorderSide(color: accent.withOpacity(0.5)),
                      avatar: Icon(opt.$3, color: accent, size: 17),
                      label: Text(opt.$2, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                      onPressed: () => Navigator.pop(ctx, opt.$1),
                    )).toList(),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected == null) return;

    try {
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final src = frame.image;
      final sw = src.width.toDouble();
      final sh = src.height.toDouble();

      double targetRatio = 1.0;
      if (selected == '4:3') targetRatio = 4 / 3;
      if (selected == '16:9') targetRatio = 16 / 9;
      if (selected == '9:16') targetRatio = 9 / 16;

      double cw = sw;
      double ch = sh;
      if (sw / sh > targetRatio) {
        cw = sh * targetRatio;
      } else {
        ch = sw / targetRatio;
      }
      final left = (sw - cw) / 2;
      final top = (sh - ch) / 2;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        src,
        Rect.fromLTWH(left, top, cw, ch),
        Rect.fromLTWH(0, 0, cw, ch),
        Paint(),
      );
      final cropped = await recorder.endRecording().toImage(cw.round(), ch.round());
      final pngData = await cropped.toByteData(format: ui.ImageByteFormat.png);
      if (pngData == null) return;

      final dir = p.dirname(path);
      final base = p.basenameWithoutExtension(path);
      final tag = selected.replaceAll(':', 'x');
      final outPath = p.join(dir, '${base}_crop_$tag.png');
      await File(outPath).writeAsBytes(pngData.buffer.asUint8List());

      if (!mounted) return;
      setState(() {
        _paths.insert(_currentIndex + 1, outPath);
        _currentIndex++;
      });
      _pageController.jumpToPage(_currentIndex);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Saved: ${p.basename(outPath)}')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Crop failed: $e')));
      }
    }
  }

  void _showMoreMenu() {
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
                  Icon(Icons.image_rounded, color: accent, size: 19),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      p.basename(_currentPath),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.0),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white12),
            ListTile(
              dense: true,
              leading: const Icon(Icons.info_outline_rounded, color: Colors.white70),
              title: const Text('About / Image Details', style: TextStyle(color: Colors.white, fontSize: 13)),
              onTap: () {
                Navigator.pop(ctx);
                _showInfo();
              },
            ),
            ListTile(
              dense: true,
              leading: Icon(Icons.grid_on_rounded, color: _checkerboard ? accent : Colors.white70),
              title: Text(_checkerboard ? 'Hide Transparent BG Grid' : 'Show Transparent BG Grid', style: const TextStyle(color: Colors.white, fontSize: 13)),
              onTap: () {
                Navigator.pop(ctx);
                setState(() => _checkerboard = !_checkerboard);
              },
            ),
            if (widget.onSetAsBackground != null)
              ListTile(
                dense: true,
                leading: const Icon(Icons.wallpaper_rounded, color: Colors.white70),
                title: const Text('Set Image As (App Background)', style: TextStyle(color: Colors.white, fontSize: 13)),
                onTap: () {
                  Navigator.pop(ctx);
                  widget.onSetAsBackground!(_currentPath);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Set as Void Space background!')),
                  );
                },
              ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.open_in_new_rounded, color: Colors.white70),
              title: const Text('Open With...', style: TextStyle(color: Colors.white, fontSize: 13)),
              onTap: () {
                Navigator.pop(ctx);
                NativeBridge.openWith(_currentPath);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_paths.isEmpty) {
      return const Scaffold(backgroundColor: Colors.black, body: Center(child: Text('No images', style: TextStyle(color: Colors.white54))));
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_checkerboard) CustomPaint(painter: _CheckerboardPainter()),
          PageView.builder(
            controller: _pageController,
            itemCount: _paths.length,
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
                        File(_paths[idx]),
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
                                '${_currentIndex + 1} / ${_paths.length}',
                                style: const TextStyle(color: Colors.white54, fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.rotate_right_rounded, color: Colors.white),
                          tooltip: 'Rotate',
                          onPressed: () => setState(() => _quarterTurns = (_quarterTurns + 1) % 4),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                    color: Colors.black.withOpacity(0.75),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _actionBtn(Icons.share_rounded, 'Share', () => NativeBridge.shareFile(_currentPath)),
                        _actionBtn(Icons.crop_rounded, 'Crop', _openCropSheet),
                        _actionBtn(Icons.delete_outline_rounded, 'Delete', _confirmDelete, color: Colors.redAccent),
                        _actionBtn(Icons.more_vert_rounded, 'More', _showMoreMenu),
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

  Widget _actionBtn(IconData icon, String label, VoidCallback onTap, {Color? color}) {
    final c = color ?? Colors.white;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: c, size: 21),
            const SizedBox(height: 3),
            Text(label, style: TextStyle(color: c, fontSize: 10, fontWeight: FontWeight.w600)),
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
