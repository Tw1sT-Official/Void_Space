import 'package:flutter/material.dart';
import '../../models/void_models.dart';
import 'color_wheel_dialog.dart';

class CustomIconDialog extends StatefulWidget {
  final String title;
  final CustomIconStyle? initialStyle;
  final Color accentColor;

  const CustomIconDialog({
    super.key,
    required this.title,
    this.initialStyle,
    required this.accentColor,
  });

  @override
  State<CustomIconDialog> createState() => _CustomIconDialogState();
}

class _CustomIconDialogState extends State<CustomIconDialog> {
  late String _selectedKey;
  late Color _selectedColor;

  @override
  void initState() {
    super.initState();
    _selectedKey = widget.initialStyle?.iconKey ?? 'folder';
    _selectedColor = widget.initialStyle?.color ?? widget.accentColor;
  }

  @override
  Widget build(BuildContext context) {
    final iconEntries = VoidIconCatalog.icons.entries.toList();

    return Dialog(
      backgroundColor: const Color(0xFF101018),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: _selectedColor.withOpacity(0.6)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 520),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: _selectedColor.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _selectedColor),
                    ),
                    child: Icon(VoidIconCatalog.iconFor(_selectedKey), color: _selectedColor, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Text('COLOR', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.2)),
                  const Spacer(),
                  GestureDetector(
                    onTap: () async {
                      final c = await showDialog<Color>(
                        context: context,
                        builder: (_) => ColorWheelDialog(initialColor: _selectedColor, title: 'ICON COLOR'),
                      );
                      if (c != null) setState(() => _selectedColor = c);
                    },
                    child: Text('COLOR WHEEL', style: TextStyle(color: _selectedColor, fontSize: 10, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: VoidIconCatalog.palette.map((c) {
                  final sel = c.value == _selectedColor.value;
                  return GestureDetector(
                    onTap: () => setState(() => _selectedColor = c),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(color: sel ? Colors.white : Colors.transparent, width: 2.5),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              const Text('ICON', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.2)),
              const SizedBox(height: 8),
              Expanded(
                child: GridView.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 6,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: iconEntries.length,
                  itemBuilder: (_, idx) {
                    final e = iconEntries[idx];
                    final sel = e.key == _selectedKey;
                    return InkWell(
                      onTap: () => setState(() => _selectedKey = e.key),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        decoration: BoxDecoration(
                          color: sel ? _selectedColor.withOpacity(0.22) : const Color(0xFF181824),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: sel ? _selectedColor : Colors.white10),
                        ),
                        child: Icon(e.value, color: sel ? _selectedColor : Colors.white70, size: 22),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, 'RESET'),
                    child: const Text('RESET', style: TextStyle(color: Colors.white54)),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('CANCEL', style: TextStyle(color: Colors.white54)),
                  ),
                  const SizedBox(width: 6),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: _selectedColor, foregroundColor: Colors.white),
                    onPressed: () => Navigator.pop(
                      context,
                      CustomIconStyle(iconKey: _selectedKey, colorValue: _selectedColor.value),
                    ),
                    child: const Text('SAVE', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
