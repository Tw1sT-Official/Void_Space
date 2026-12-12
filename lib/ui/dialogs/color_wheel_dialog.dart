import 'dart:math';
import 'package:flutter/material.dart';
import '../../models/void_models.dart';

class ColorWheelDialog extends StatefulWidget {
  final Color initialColor;
  final String title;

  const ColorWheelDialog({
    super.key,
    required this.initialColor,
    this.title = 'PICK COLOR',
  });

  @override
  State<ColorWheelDialog> createState() => _ColorWheelDialogState();
}

class _ColorWheelDialogState extends State<ColorWheelDialog> {
  late HSVColor _hsv;
  late TextEditingController _hexCtrl;

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.initialColor);
    _hexCtrl = TextEditingController(text: _toHex(widget.initialColor));
  }

  @override
  void dispose() {
    _hexCtrl.dispose();
    super.dispose();
  }

  Color get _color => _hsv.toColor();

  String _toHex(Color c) {
    final r = c.red.toRadixString(16).padLeft(2, '0');
    final g = c.green.toRadixString(16).padLeft(2, '0');
    final b = c.blue.toRadixString(16).padLeft(2, '0');
    return '#${(r + g + b).toUpperCase()}';
  }

  void _setFromColor(Color c, {bool updateHex = true}) {
    setState(() {
      _hsv = HSVColor.fromColor(c);
      if (updateHex) _hexCtrl.text = _toHex(c);
    });
  }

  void _onWheelTouch(Offset localPos, double size) {
    final center = Offset(size / 2, size / 2);
    final dx = localPos.dx - center.dx;
    final dy = localPos.dy - center.dy;
    final radius = size / 2;
    final dist = sqrt(dx * dx + dy * dy);
    final sat = (dist / radius).clamp(0.0, 1.0);
    double angle = atan2(dy, dx) * 180 / pi;
    if (angle < 0) angle += 360;
    setState(() {
      _hsv = HSVColor.fromAHSV(1.0, angle, sat, _hsv.value);
      _hexCtrl.text = _toHex(_color);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = _color;

    return Dialog(
      backgroundColor: const Color(0xFF101018),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: c.withOpacity(0.75), width: 1.5),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(widget.title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 14, letterSpacing: 1.2)),
                ),
                Text(_toHex(c), style: TextStyle(color: c, fontWeight: FontWeight.bold, fontSize: 12)),
              ],
            ),
            const SizedBox(height: 14),

            // Interactive HSV Color Wheel
            LayoutBuilder(
              builder: (_, __) {
                const wheelSize = 186.0;
                return GestureDetector(
                  onPanDown: (d) => _onWheelTouch(d.localPosition, wheelSize),
                  onPanUpdate: (d) => _onWheelTouch(d.localPosition, wheelSize),
                  child: SizedBox(
                    width: wheelSize,
                    height: wheelSize,
                    child: CustomPaint(
                      painter: _ColorWheelPainter(hsv: _hsv),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 10),

            // Brightness Slider
            _sliderRow('VAL', _hsv.value, 0, 1, c, (v) {
              setState(() {
                _hsv = _hsv.withValue(v);
                _hexCtrl.text = _toHex(_color);
              });
            }),

            // RGB Sliders
            _sliderRow('R', c.red.toDouble(), 0, 255, Colors.redAccent, (v) {
              _setFromColor(Color.fromARGB(255, v.round(), c.green, c.blue));
            }),
            _sliderRow('G', c.green.toDouble(), 0, 255, Colors.greenAccent, (v) {
              _setFromColor(Color.fromARGB(255, c.red, v.round(), c.blue));
            }),
            _sliderRow('B', c.blue.toDouble(), 0, 255, Colors.blueAccent, (v) {
              _setFromColor(Color.fromARGB(255, c.red, c.green, v.round()));
            }),

            const SizedBox(height: 8),
            // Hex Code Input
            TextField(
              controller: _hexCtrl,
              style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 13),
              decoration: InputDecoration(
                labelText: 'HEX (#RRGGBB)',
                labelStyle: const TextStyle(color: Colors.white54, fontSize: 11),
                filled: true,
                fillColor: const Color(0xFF161622),
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
              ),
              onChanged: (val) {
                final clean = val.trim().replaceFirst('#', '');
                if (clean.length == 6) {
                  final parsed = int.tryParse('FF$clean', radix: 16);
                  if (parsed != null) _setFromColor(Color(parsed), updateHex: false);
                }
              },
            ),

            const SizedBox(height: 10),
            // Quick Swatches
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: VoidIconCatalog.palette.map((sw) {
                return GestureDetector(
                  onTap: () => _setFromColor(sw),
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: sw,
                      shape: BoxShape.circle,
                      border: Border.all(color: sw.value == c.value ? Colors.white : Colors.white24, width: 1.5),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('CANCEL', style: TextStyle(color: Colors.white54))),
                const SizedBox(width: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: c, foregroundColor: c.computeLuminance() > 0.55 ? Colors.black : Colors.white),
                  onPressed: () => Navigator.pop(context, c),
                  child: const Text('APPLY', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _sliderRow(String label, double val, double min, double max, Color active, ValueChanged<double> onChanged) {
    return Row(
      children: [
        SizedBox(width: 30, child: Text(label, style: const TextStyle(color: Colors.white60, fontSize: 11, fontWeight: FontWeight.bold))),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(trackHeight: 3, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7)),
            child: Slider(value: val.clamp(min, max), min: min, max: max, activeColor: active, inactiveColor: Colors.white12, onChanged: onChanged),
          ),
        ),
        SizedBox(
          width: 32,
          child: Text(max == 1 ? '${(val * 100).round()}%' : '${val.round()}', textAlign: TextAlign.right, style: const TextStyle(color: Colors.white70, fontSize: 10)),
        ),
      ],
    );
  }
}

class _ColorWheelPainter extends CustomPainter {
  final HSVColor hsv;
  _ColorWheelPainter({required this.hsv});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    final sweep = SweepGradient(
      colors: List.generate(7, (i) => HSVColor.fromAHSV(1, (i * 60.0) % 360, 1, hsv.value).toColor()),
    );
    canvas.drawCircle(center, radius, Paint()..shader = sweep.createShader(Rect.fromCircle(center: center, radius: radius)));

    final radial = RadialGradient(
      colors: [HSVColor.fromAHSV(1, 0, 0, hsv.value).toColor(), Colors.transparent],
    );
    canvas.drawCircle(center, radius, Paint()..shader = radial.createShader(Rect.fromCircle(center: center, radius: radius)));

    // Selection thumb
    final radAngle = hsv.hue * pi / 180;
    final thumb = Offset(
      center.dx + cos(radAngle) * hsv.saturation * radius,
      center.dy + sin(radAngle) * hsv.saturation * radius,
    );
    canvas.drawCircle(thumb, 8, Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 2.5);
    canvas.drawCircle(thumb, 6, Paint()..color = hsv.toColor());
  }

  @override
  bool shouldRepaint(covariant _ColorWheelPainter oldDelegate) => oldDelegate.hsv != hsv;
}
