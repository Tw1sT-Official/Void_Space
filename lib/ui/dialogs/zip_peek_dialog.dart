import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../models/void_models.dart';

class ZipPeekDialog extends StatelessWidget {
  final String zipPath;
  final List<ArchiveFile> files;
  final Color accentColor;
  final VoidCallback onExtract;

  const ZipPeekDialog({
    super.key,
    required this.zipPath,
    required this.files,
    required this.accentColor,
    required this.onExtract,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF101018),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: accentColor.withOpacity(0.55)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 520),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.folder_zip_rounded, color: accentColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      p.basename(zipPath),
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white54, size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              Text(
                '${files.length} entry(s) inside archive',
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF08080D),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: ListView.separated(
                    padding: const EdgeInsets.all(8),
                    itemCount: files.length,
                    separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 8),
                    itemBuilder: (_, idx) {
                      final f = files[idx];
                      return Row(
                        children: [
                          Icon(
                            f.isFile ? Icons.insert_drive_file_outlined : Icons.folder_rounded,
                            color: f.isFile ? Colors.white60 : accentColor,
                            size: 16,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              f.name,
                              style: const TextStyle(color: Colors.white, fontSize: 12),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (f.isFile)
                            Text(
                              formatBytes(f.size),
                              style: const TextStyle(color: Colors.white38, fontSize: 11),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accentColor,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.unarchive_rounded, size: 18),
                  label: const Text('EXTRACT HERE', style: TextStyle(fontWeight: FontWeight.bold)),
                  onPressed: () {
                    Navigator.pop(context);
                    onExtract();
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
