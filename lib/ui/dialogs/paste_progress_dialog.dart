import 'package:flutter/material.dart';
import '../../engine/paste_job.dart';

/// Closing this dialog only minimizes it; the job keeps running.
class PasteProgressDialog extends StatefulWidget {
  const PasteProgressDialog({super.key, required this.job, required this.accentColor});

  final PasteJob job;
  final Color accentColor;

  @override
  State<PasteProgressDialog> createState() => _PasteProgressDialogState();
}

class _PasteProgressDialogState extends State<PasteProgressDialog> {
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    widget.job.addListener(_onJob);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onJob());
  }

  @override
  void dispose() {
    widget.job.removeListener(_onJob);
    super.dispose();
  }

  void _onJob() {
    if (!mounted || _closed) return;
    if (widget.job.finished) {
      _closed = true;
      final route = ModalRoute.of(context);
      if (route != null) Navigator.of(context).removeRoute(route);
      return;
    }
    setState(() {});
  }

  static String _size(int bytes) {
    if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(2)} GB';
    if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final accent = widget.accentColor;
    return AlertDialog(
      backgroundColor: const Color(0xFF101018),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: accent.withOpacity(0.6))),
      title: Text(job.isCut ? 'MOVING' : 'COPYING', style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(job.currentName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 13)),
          const SizedBox(height: 10),
          LinearProgressIndicator(value: job.fraction, color: accent, backgroundColor: Colors.white12),
          const SizedBox(height: 8),
          Text(
            job.cancelRequested
                ? 'Cancelling...'
                : 'Item ${job.itemIndex} of ${job.totalItems}  •  ${_size(job.doneBytes)} of ${_size(job.totalBytes)}',
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: job.cancelRequested ? null : job.cancel,
          child: const Text('CANCEL', style: TextStyle(color: Colors.redAccent)),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(context),
          child: const Text('MINIMIZE'),
        ),
      ],
    );
  }
}
