import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

/// Returns the new full name (with extension), or null if cancelled.
Future<String?> showRenameDialog(
  BuildContext context, {
  required String originalName,
  required bool isDirectory,
  required Color accentColor,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _RenameDialog(originalName: originalName, isDirectory: isDirectory, accentColor: accentColor),
  );
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.originalName, required this.isDirectory, required this.accentColor});

  final String originalName;
  final bool isDirectory;
  final Color accentColor;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  final _name = TextEditingController();
  final _ext = TextEditingController();
  final _nameFocus = FocusNode();

  String get _originalExt => widget.isDirectory ? '' : p.extension(widget.originalName);
  bool get _hasExt => _originalExt.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _restore();
    // Select the whole name again when returning from the type box.
    _nameFocus.addListener(() {
      if (!_nameFocus.hasFocus) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _selectName();
      });
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _ext.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _selectName() => _name.selection = TextSelection(baseOffset: 0, extentOffset: _name.text.length);

  void _restore() {
    _name.text = widget.originalName.substring(0, widget.originalName.length - _originalExt.length);
    _ext.text = _hasExt ? _originalExt.substring(1) : '';
    _selectName();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final ext = _ext.text.trim().replaceFirst(RegExp(r'^\.+'), '');
    Navigator.pop(context, _hasExt && ext.isNotEmpty ? '$name.$ext' : name);
  }

  InputDecoration _decoration(String label, {String? prefix}) => InputDecoration(
        labelText: label,
        prefixText: prefix,
        isDense: true,
        filled: true,
        fillColor: const Color(0xFF08080D),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
      );

  @override
  Widget build(BuildContext context) {
    final accent = widget.accentColor;
    return AlertDialog(
      backgroundColor: const Color(0xFF101018),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: accent.withOpacity(0.5))),
      title: Text('RENAME', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 14)),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Original (tap to restore)', style: TextStyle(color: Colors.white38, fontSize: 10)),
            InkWell(
              onTap: () => setState(_restore),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(widget.originalName, style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _name,
                    focusNode: _nameFocus,
                    autofocus: true,
                    onSubmitted: (_) => _submit(),
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: _decoration('Name'),
                  ),
                ),
                if (_hasExt) ...[
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 84,
                    child: TextField(
                      controller: _ext,
                      onSubmitted: (_) => _submit(),
                      style: const TextStyle(color: Colors.white70, fontSize: 14),
                      decoration: _decoration('Type', prefix: '.'),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('CANCEL', style: TextStyle(color: Colors.white54))),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
          onPressed: _submit,
          child: const Text('RENAME', style: TextStyle(fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}
