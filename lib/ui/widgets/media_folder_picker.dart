import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../engine/void_state.dart';
import '../../models/void_models.dart';
import '../../services/native_bridge.dart';
import 'fast_scroll.dart';

/// Shows a sheet to manage custom folders (Internal Storage & SD Card) for Void Vision or Void Sound.
Future<bool> showMediaFolderManagerSheet(
  BuildContext context,
  VoidState state, {
  required bool isVideo,
}) async {
  final accent = state.accentColor;
  bool changed = false;

  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF101018),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModal) {
        final folders = isVideo ? state.customVideoFolders : state.customAudioFolders;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.folder_special_rounded, color: accent, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isVideo ? 'VIDEO FOLDERS (SD / CUSTOM)' : 'AUDIO FOLDERS (SD / CUSTOM)',
                        style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.1),
                      ),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      ),
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('ADD FOLDER', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      onPressed: () async {
                        final picked = await showDirectoryPickerDialog(ctx, state);
                        if (picked != null && picked.isNotEmpty) {
                          if (isVideo) {
                            state.addCustomVideoFolder(picked);
                          } else {
                            state.addCustomAudioFolder(picked);
                          }
                          changed = true;
                          setModal(() {});
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Add any folder from Internal Storage or SD Card so Void Space always scans and displays your media.',
                  style: TextStyle(color: Colors.white54, fontSize: 11),
                ),
                const Divider(color: Colors.white12, height: 18),
                if (folders.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 18),
                    child: Center(
                      child: Text(
                        'No custom folders added yet.\nTap "ADD FOLDER" to pick a folder from Internal or SD Card.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white38, fontSize: 12),
                      ),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: folders.length,
                      separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
                      itemBuilder: (_, i) {
                        final dir = folders[i];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.sd_storage_rounded, color: accent, size: 20),
                          title: Text(p.basename(dir), style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                          subtitle: Text(dir, style: const TextStyle(color: Colors.white38, fontSize: 10), maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 19),
                            onPressed: () {
                              if (isVideo) {
                                state.removeCustomVideoFolder(dir);
                              } else {
                                state.removeCustomAudioFolder(dir);
                              }
                              changed = true;
                              setModal(() {});
                            },
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );

  return changed;
}

/// Interactive folder browser supporting Internal Storage and External SD Cards.
Future<String?> showDirectoryPickerDialog(BuildContext context, VoidState state) async {
  final accent = state.accentColor;
  final roots = await NativeBridge.getExternalRoots();
  if (!context.mounted) return null;
  String? currentPath = roots.length == 1 ? roots.first : null;

  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlg) {
        List<Directory> dirs = [];
        if (currentPath != null) {
          try {
            final d = Directory(currentPath!);
            if (d.existsSync()) {
              dirs = d
                  .listSync(followLinks: false)
                  .whereType<Directory>()
                  .where((e) => !p.basename(e.path).startsWith('.'))
                  .toList()
                ..sort((a, b) => p.basename(a.path).toLowerCase().compareTo(p.basename(b.path).toLowerCase()));
            }
          } catch (_) {}
        }

        return AlertDialog(
          backgroundColor: const Color(0xFF101018),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: accent.withOpacity(0.5)),
          ),
          title: Row(
            children: [
              if (currentPath != null)
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  icon: const Icon(Icons.arrow_back_rounded, color: Colors.white70, size: 20),
                  onPressed: () {
                    setDlg(() {
                      if (roots.contains(currentPath)) {
                        currentPath = null;
                      } else {
                        final parent = p.dirname(currentPath!);
                        currentPath = parent == currentPath ? null : parent;
                      }
                    });
                  },
                ),
              if (currentPath != null) const SizedBox(width: 8),
              Expanded(
                child: Text(
                  currentPath == null ? 'SELECT STORAGE' : p.basename(currentPath!),
                  style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 14, letterSpacing: 1.1),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            height: 320,
            child: currentPath == null
                ? FastScroll(key: ValueKey(currentPath), color: accent, builder: (scroll) => ListView.separated(controller: scroll, 
                    itemCount: roots.length,
                    separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
                    itemBuilder: (_, i) {
                      final r = roots[i];
                      final isInternal = r.contains('/emulated/0');
                      return ListTile(
                        dense: true,
                        leading: Icon(isInternal ? Icons.phone_android_rounded : Icons.sd_card_rounded, color: accent),
                        title: Text(isInternal ? 'Internal Storage' : 'SD Card (${p.basename(r)})', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                        subtitle: Text(r, style: const TextStyle(color: Colors.white38, fontSize: 10)),
                        trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
                        onTap: () => setDlg(() => currentPath = r),
                      );
                    },
                  ))
                : dirs.isEmpty
                    ? Center(
                        child: Text(
                          'No subfolders here.\nTap "SELECT" to add:\n$currentPath',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                      )
                    : ListView.separated(
                        itemCount: dirs.length,
                        separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
                        itemBuilder: (_, i) {
                          final d = dirs[i];
                          return ListTile(
                            dense: true,
                            leading: Icon(Icons.folder_rounded, color: accent, size: 22),
                            title: Text(p.basename(d.path), style: const TextStyle(color: Colors.white, fontSize: 13), overflow: TextOverflow.ellipsis),
                            trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38, size: 18),
                            onTap: () => setDlg(() => currentPath = d.path),
                          );
                        },
                      ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL', style: TextStyle(color: Colors.white54))),
            if (currentPath != null)
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
                onPressed: () => Navigator.pop(ctx, currentPath),
                child: const Text('SELECT', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
              ),
          ],
        );
      },
    ),
  );
}

/// Lets the user pick an image file from storage (e.g. for custom Album Art in Void Sound).
Future<String?> showImageFilePickerDialog(BuildContext context, VoidState state) async {
  final accent = state.accentColor;
  final images = await state.scanCategory(FileCategory.image, maxResults: 300);
  if (!context.mounted) return null;

  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF101018),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: accent.withOpacity(0.5)),
      ),
      title: Text('CHOOSE ALBUM ART', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 14, letterSpacing: 1.1)),
      content: SizedBox(
        width: double.maxFinite,
        height: 340,
        child: images.isEmpty
            ? const Center(child: Text('No images found on device.', style: TextStyle(color: Colors.white54, fontSize: 12)))
            : GridView.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 6, mainAxisSpacing: 6),
                itemCount: images.length,
                itemBuilder: (_, i) {
                  final img = images[i];
                  return GestureDetector(
                    onTap: () => Navigator.pop(ctx, img.path),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.file(
                        File(img.path),
                        fit: BoxFit.cover,
                        cacheWidth: 200,
                        errorBuilder: (_, __, ___) => Container(color: const Color(0xFF1A1A26), child: Icon(Icons.broken_image, color: accent)),
                      ),
                    ),
                  );
                },
              ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL', style: TextStyle(color: Colors.white54))),
      ],
    ),
  );
}
