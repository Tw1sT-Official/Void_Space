import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../../engine/void_state.dart';
import '../widgets/void_subsystem_shell.dart';

class VoidNoteScreen extends StatefulWidget {
  final VoidState state;
  const VoidNoteScreen({super.key, required this.state});

  @override
  State<VoidNoteScreen> createState() => _VoidNoteScreenState();
}

class _VoidNoteScreenState extends State<VoidNoteScreen> {
  late TextEditingController _ctrl;
  Timer? _saveDebounce;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.state.voidNoteText);
  }

  @override
  void dispose() {
    _saveDebounce?.cancel();
    widget.state.saveVoidNote(_ctrl.text);
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged(String val) {
    if (!_saving) setState(() => _saving = true);
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 280), () {
      widget.state.saveVoidNote(val);
      if (mounted) setState(() => _saving = false);
    });
  }

  int _wordCount(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 0;
    return trimmed.split(RegExp(r'\s+')).length;
  }

  Future<void> _confirmClear() async {
    if (_ctrl.text.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101018),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.redAccent.withOpacity(0.6)),
        ),
        title: const Text('CLEAR NOTE', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
        content: const Text('Clear all text in Void Note?', style: TextStyle(color: Colors.white70, fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL', style: TextStyle(color: Colors.white54))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('CLEAR', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (ok == true) {
      _ctrl.clear();
      widget.state.saveVoidNote('');
      if (mounted) setState(() {});
    }
  }

  Future<void> _exportToTxt() async {
    if (_ctrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Note is empty.')));
      return;
    }
    try {
      final dir = Directory(widget.state.downloadsPath);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final ts = DateTime.now().millisecondsSinceEpoch;
      final outPath = p.join(dir.path, 'VoidNote_$ts.txt');
      await File(outPath).writeAsString(_ctrl.text);
      widget.state.recordRecentPath(outPath);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Exported to Download/${p.basename(outPath)}')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Export failed: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.state.accentColor;
    final text = _ctrl.text;
    final words = _wordCount(text);
    final chars = text.length;

    return VoidSubsystemShell(
      state: widget.state,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        backgroundColor: const Color(0xFF0E0E15),
        foregroundColor: Colors.white,
        title: Row(
          children: [
            Text('VOID NOTE', style: TextStyle(color: accent, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.4)),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: _saving ? Colors.amber.withOpacity(0.18) : const Color(0xFF22C55E).withOpacity(0.16),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                _saving ? 'Saving...' : 'Saved',
                style: TextStyle(
                  color: _saving ? Colors.amber : const Color(0xFF22C55E),
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.copy_all_rounded, color: Colors.white70, size: 20),
            tooltip: 'Copy All',
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _ctrl.text));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied note to clipboard')));
            },
          ),
          IconButton(
            icon: const Icon(Icons.file_download_outlined, color: Colors.white70, size: 20),
            tooltip: 'Export as .txt',
            onPressed: _exportToTxt,
          ),
          IconButton(
            icon: const Icon(Icons.delete_sweep_outlined, color: Colors.white70, size: 20),
            tooltip: 'Clear Note',
            onPressed: _confirmClear,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: TextField(
                controller: _ctrl,
                onChanged: _onChanged,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.55),
                cursorColor: accent,
                decoration: const InputDecoration(
                  hintText: 'Start typing your note... Everything saves automatically.',
                  hintStyle: TextStyle(color: Colors.white30, fontSize: 14),
                  border: InputBorder.none,
                ),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFF0E0E15),
              border: Border(top: BorderSide(color: Colors.white10)),
            ),
            child: Row(
              children: [
                Text('$words words  •  $chars characters', style: const TextStyle(color: Colors.white38, fontSize: 11)),
                const Spacer(),
                const Text('Auto-saved locally', style: TextStyle(color: Colors.white30, fontSize: 11)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
