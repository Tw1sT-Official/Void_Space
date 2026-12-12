import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../engine/void_state.dart';
import '../../services/native_bridge.dart';

class TextEditorScreen extends StatefulWidget {
  final String filePath;
  final Color accentColor;
  final VoidState? state;

  const TextEditorScreen({
    super.key,
    required this.filePath,
    required this.accentColor,
    this.state,
  });

  @override
  State<TextEditorScreen> createState() => _TextEditorScreenState();
}

class _TextEditorScreenState extends State<TextEditorScreen> {
  final _ctrl = TextEditingController();
  final _findCtrl = TextEditingController();
  final _replaceCtrl = TextEditingController();

  bool _loading = true;
  bool _dirty = false;
  bool _wordWrap = true;
  bool _showFind = false;
  double _fontSize = 13.0;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.state?.saveEditorRecent(widget.filePath);
    _loadFile();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadFile() async {
    try {
      final content = await File(widget.filePath).readAsString();
      _ctrl.text = content;
      setState(() => _loading = false);
    } catch (e) {
      setState(() {
        _loading = false;
        _error = 'Could not decode file as UTF-8 text: $e';
      });
    }
  }

  Future<void> _saveFile() async {
    try {
      await File(widget.filePath).writeAsString(_ctrl.text);
      setState(() => _dirty = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('File saved!'), duration: Duration(seconds: 1)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Save failed: $e')));
      }
    }
  }

  void _replaceAll() {
    final f = _findCtrl.text;
    if (f.isEmpty) return;
    final updated = _ctrl.text.replaceAll(f, _replaceCtrl.text);
    setState(() {
      _ctrl.text = updated;
      _dirty = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final lineCount = '\n'.allMatches(_ctrl.text).length + 1;
    final ext = p.extension(widget.filePath).replaceFirst('.', '').toUpperCase();

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A10),
      appBar: AppBar(
        backgroundColor: const Color(0xFF101018),
        foregroundColor: Colors.white,
        titleSpacing: 4,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Flexible(
                  child: Text(
                    p.basename(widget.filePath),
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (_dirty) Text(' •', style: TextStyle(color: widget.accentColor, fontSize: 18)),
              ],
            ),
            Text(
              '${ext.isEmpty ? "TEXT" : ext}  •  $lineCount lines',
              style: const TextStyle(color: Colors.white54, fontSize: 10),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.find_replace_rounded, color: _showFind ? widget.accentColor : Colors.white70),
            onPressed: () => setState(() => _showFind = !_showFind),
          ),
          IconButton(
            icon: Icon(Icons.wrap_text_rounded, color: _wordWrap ? widget.accentColor : Colors.white54),
            tooltip: 'Word Wrap',
            onPressed: () => setState(() => _wordWrap = !_wordWrap),
          ),
          IconButton(
            icon: Icon(Icons.save_rounded, color: _dirty ? widget.accentColor : Colors.white54),
            onPressed: _saveFile,
          ),
          PopupMenuButton<String>(
            color: const Color(0xFF161622),
            onSelected: (v) {
              if (v == 'inc') setState(() => _fontSize = (_fontSize + 1.5).clamp(10, 24));
              if (v == 'dec') setState(() => _fontSize = (_fontSize - 1.5).clamp(10, 24));
              if (v == 'open') NativeBridge.openWith(widget.filePath);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'inc', child: Text('Font Size +', style: TextStyle(color: Colors.white))),
              PopupMenuItem(value: 'dec', child: Text('Font Size -', style: TextStyle(color: Colors.white))),
              PopupMenuItem(value: 'open', child: Text('Open With...', style: TextStyle(color: Colors.white))),
            ],
          ),
        ],
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: widget.accentColor))
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_error!, style: const TextStyle(color: Colors.white70)),
                  ),
                )
              : Column(
                  children: [
                    if (_showFind)
                      Container(
                        padding: const EdgeInsets.all(10),
                        color: const Color(0xFF13131E),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _findCtrl,
                                style: const TextStyle(color: Colors.white, fontSize: 12),
                                decoration: const InputDecoration(
                                  hintText: 'Find...',
                                  hintStyle: TextStyle(color: Colors.white38),
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: TextField(
                                controller: _replaceCtrl,
                                style: const TextStyle(color: Colors.white, fontSize: 12),
                                decoration: const InputDecoration(
                                  hintText: 'Replace...',
                                  hintStyle: TextStyle(color: Colors.white38),
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(backgroundColor: widget.accentColor, foregroundColor: Colors.white),
                              onPressed: _replaceAll,
                              child: const Text('ALL', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                            ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(12),
                        child: SingleChildScrollView(
                          scrollDirection: _wordWrap ? Axis.vertical : Axis.horizontal,
                          child: SizedBox(
                            width: _wordWrap ? MediaQuery.of(context).size.width - 24 : 1400,
                            child: TextField(
                              controller: _ctrl,
                              maxLines: null,
                              style: TextStyle(
                                color: const Color(0xFFE6EDF3),
                                fontFamily: 'monospace',
                                fontSize: _fontSize,
                                height: 1.45,
                              ),
                              decoration: const InputDecoration(border: InputBorder.none),
                              onChanged: (_) {
                                if (!_dirty) setState(() => _dirty = true);
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }
}
