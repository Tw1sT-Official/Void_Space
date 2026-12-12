import 'dart:io';
import 'package:flutter/material.dart';
import '../../services/native_bridge.dart';

class ApkIconBox extends StatefulWidget {
  final String apkPath;
  final double size;

  const ApkIconBox({super.key, required this.apkPath, this.size = 30});

  @override
  State<ApkIconBox> createState() => _ApkIconBoxState();
}

class _ApkIconBoxState extends State<ApkIconBox> {
  String? _iconPath;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await NativeBridge.getApkIcon(widget.apkPath);
    if (mounted && p != null) setState(() => _iconPath = p);
  }

  @override
  Widget build(BuildContext context) {
    if (_iconPath != null && File(_iconPath!).existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.file(
          File(_iconPath!),
          width: widget.size,
          height: widget.size,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => Icon(Icons.android_rounded, color: const Color(0xFF22C55E), size: widget.size),
        ),
      );
    }
    return Icon(Icons.android_rounded, color: const Color(0xFF22C55E), size: widget.size);
  }
}
