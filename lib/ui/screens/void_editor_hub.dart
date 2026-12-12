import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../engine/void_state.dart';
import '../widgets/void_subsystem_shell.dart';
import 'text_editor_screen.dart';

class VoidEditorHub extends StatefulWidget {
  final VoidState state;
  const VoidEditorHub({super.key, required this.state});

  @override
  State<VoidEditorHub> createState() => _VoidEditorHubState();
}

class _VoidEditorHubState extends State<VoidEditorHub> {
  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onUpdate);
  }

  @override
  void dispose() {
    widget.state.removeListener(_onUpdate);
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  void _openFile(String path) {
    widget.state.saveEditorRecent(path);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TextEditorScreen(
          filePath: path,
          accentColor: widget.state.accentColor,
          state: widget.state,
        ),
      ),
    );
  }

  Future<void> _createNewTextFile() async {
    final ctrl = TextEditingController(text: 'note.txt');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101018),
        title: const Text('New File in Downloads', style: TextStyle(color: Colors.white, fontSize: 15)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(hintText: 'e.g. script.js, notes.txt, index.html', hintStyle: TextStyle(color: Colors.white38)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: widget.state.accentColor),
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('CREATE'),
          ),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    final dir = Directory(widget.state.downloadsPath);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final file = File(p.join(dir.path, name.trim()));
    if (!file.existsSync()) await file.create(recursive: true);
    if (mounted) _openFile(file.path);
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.state.accentColor;
    final recents = widget.state.recentEditorPaths.where((f) => File(f).existsSync()).toList();
    final last = widget.state.lastEditorPath;
    final hasLast = last != null && File(last).existsSync();

    return VoidSubsystemShell(
      state: widget.state,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0E15),
        foregroundColor: Colors.white,
        title: Text('VOID EDITOR', style: TextStyle(color: accent, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
        actions: [
          IconButton(
            icon: Icon(Icons.note_add_rounded, color: accent),
            tooltip: 'New File',
            onPressed: _createNewTextFile,
          ),
        ],
      ),
      body: recents.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.code_rounded, color: accent.withOpacity(0.6), size: 54),
                  const SizedBox(height: 10),
                  const Text('No recent files in Void Editor yet.', style: TextStyle(color: Colors.white54)),
                  const SizedBox(height: 14),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('NEW FILE'),
                    onPressed: _createNewTextFile,
                  ),
                ],
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.only(bottom: 84),
              itemCount: recents.length,
              separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
              itemBuilder: (_, idx) {
                final path = recents[idx];
                return ListTile(
                  leading: Icon(Icons.description_rounded, color: accent),
                  title: Text(p.basename(path), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                  subtitle: Text(path, style: const TextStyle(color: Colors.white38, fontSize: 10), overflow: TextOverflow.ellipsis),
                  onTap: () => _openFile(path),
                );
              },
            ),
      floatingActionButton: hasLast
          ? FloatingActionButton.extended(
              backgroundColor: accent,
              foregroundColor: Colors.white,
              onPressed: () => _openFile(last),
              icon: const Icon(Icons.edit_rounded),
              label: const Text('RESUME', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1)),
            )
          : null,
    );
  }
}
