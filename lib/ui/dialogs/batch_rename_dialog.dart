import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../models/void_models.dart';

class BatchRenameDialog extends StatefulWidget {
  final List<FileEntry> entries;
  final Color accentColor;

  const BatchRenameDialog({
    super.key,
    required this.entries,
    required this.accentColor,
  });

  @override
  State<BatchRenameDialog> createState() => _BatchRenameDialogState();
}

class _BatchRenameDialogState extends State<BatchRenameDialog> {
  // Modes: 0 = Continued Sequence, 1 = Prefix/Suffix, 2 = Find & Replace, 3 = Change Extension
  int _mode = 0;

  final _baseNameCtrl = TextEditingController(text: 'File_');
  final _startNumCtrl = TextEditingController(text: '1');
  int _zeroPad = 2;

  final _prefixCtrl = TextEditingController();
  final _suffixCtrl = TextEditingController();

  final _findCtrl = TextEditingController();
  final _replaceCtrl = TextEditingController();

  final _extCtrl = TextEditingController();

  @override
  void dispose() {
    _baseNameCtrl.dispose();
    _startNumCtrl.dispose();
    _prefixCtrl.dispose();
    _suffixCtrl.dispose();
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    _extCtrl.dispose();
    super.dispose();
  }

  List<PathPair> _computePairs() {
    final start = int.tryParse(_startNumCtrl.text.trim()) ?? 1;
    final pairs = <PathPair>[];

    for (int i = 0; i < widget.entries.length; i++) {
      final entry = widget.entries[i];
      final dir = p.dirname(entry.path);
      final base = entry.isDirectory ? entry.name : p.basenameWithoutExtension(entry.name);
      final ext = entry.isDirectory ? '' : p.extension(entry.name);

      String newName = entry.name;
      switch (_mode) {
        case 0: // Continued Sequence
          final numStr = (start + i).toString().padLeft(_zeroPad, '0');
          newName = '${_baseNameCtrl.text}$numStr$ext';
          break;
        case 1: // Prefix / Suffix
          newName = '${_prefixCtrl.text}$base${_suffixCtrl.text}$ext';
          break;
        case 2: // Find & Replace
          final find = _findCtrl.text;
          newName = find.isEmpty ? entry.name : entry.name.replaceAll(find, _replaceCtrl.text);
          break;
        case 3: // Change Extension
          if (!entry.isDirectory) {
            final cleanExt = _extCtrl.text.trim().replaceFirst('.', '');
            newName = cleanExt.isEmpty ? base : '$base.$cleanExt';
          }
          break;
      }

      newName = newName.trim().isEmpty ? entry.name : newName.trim();
      pairs.add(PathPair(entry.path, p.join(dir, newName)));
    }
    return pairs;
  }

  @override
  Widget build(BuildContext context) {
    final pairs = _computePairs();
    final accent = widget.accentColor;

    return Dialog(
      backgroundColor: const Color(0xFF101018),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: accent.withOpacity(0.55)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 580),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.drive_file_rename_outline, color: accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'BATCH RENAME (${widget.entries.length})',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white54, size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _modeChip(0, 'Sequence'),
                    const SizedBox(width: 6),
                    _modeChip(1, 'Prefix/Suffix'),
                    const SizedBox(width: 6),
                    _modeChip(2, 'Find/Replace'),
                    const SizedBox(width: 6),
                    _modeChip(3, 'Extension'),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _buildModeInputs(accent),
              const SizedBox(height: 12),
              const Text(
                'LIVE PREVIEW',
                style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.2),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF08080D),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: ListView.separated(
                    padding: const EdgeInsets.all(8),
                    itemCount: pairs.length,
                    separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 10),
                    itemBuilder: (_, idx) {
                      final oldName = p.basename(pairs[idx].from);
                      final newName = p.basename(pairs[idx].to);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(oldName, style: const TextStyle(color: Colors.white38, fontSize: 11), overflow: TextOverflow.ellipsis),
                          Row(
                            children: [
                              Icon(Icons.subdirectory_arrow_right, color: accent, size: 13),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  newName,
                                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('CANCEL', style: TextStyle(color: Colors.white54)),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () => Navigator.pop(context, pairs),
                    child: const Text('APPLY RENAME', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modeChip(int index, String label) {
    final active = _mode == index;
    return ChoiceChip(
      label: Text(label, style: TextStyle(color: active ? Colors.white : Colors.white60, fontSize: 11, fontWeight: FontWeight.bold)),
      selected: active,
      selectedColor: widget.accentColor,
      backgroundColor: const Color(0xFF1A1A26),
      side: BorderSide(color: active ? widget.accentColor : Colors.white12),
      onSelected: (_) => setState(() => _mode = index),
    );
  }

  Widget _buildModeInputs(Color accent) {
    InputDecoration dec(String label) => InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(color: Colors.white54, fontSize: 12),
          filled: true,
          fillColor: const Color(0xFF161622),
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: accent)),
        );

    switch (_mode) {
      case 0:
        return Column(
          children: [
            TextField(
              controller: _baseNameCtrl,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: dec('Base Name (e.g. Photo_)'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _startNumCtrl,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: dec('Start #'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 10),
                const Text('Digits:', style: TextStyle(color: Colors.white70, fontSize: 12)),
                const SizedBox(width: 6),
                DropdownButton<int>(
                  value: _zeroPad,
                  dropdownColor: const Color(0xFF181824),
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  underline: const SizedBox.shrink(),
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('1 (1, 2)')),
                    DropdownMenuItem(value: 2, child: Text('2 (01, 02)')),
                    DropdownMenuItem(value: 3, child: Text('3 (001, 002)')),
                    DropdownMenuItem(value: 4, child: Text('4 (0001)')),
                  ],
                  onChanged: (v) => setState(() => _zeroPad = v ?? 2),
                ),
              ],
            ),
          ],
        );
      case 1:
        return Row(
          children: [
            Expanded(
              child: TextField(
                controller: _prefixCtrl,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: dec('Prefix'),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _suffixCtrl,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: dec('Suffix'),
                onChanged: (_) => setState(() {}),
              ),
            ),
          ],
        );
      case 2:
        return Row(
          children: [
            Expanded(
              child: TextField(
                controller: _findCtrl,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: dec('Find text'),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _replaceCtrl,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: dec('Replace with'),
                onChanged: (_) => setState(() {}),
              ),
            ),
          ],
        );
      default:
        return TextField(
          controller: _extCtrl,
          style: const TextStyle(color: Colors.white, fontSize: 13),
          decoration: dec('New extension (e.g. txt, png, mp4)'),
          onChanged: (_) => setState(() {}),
        );
    }
  }
}
