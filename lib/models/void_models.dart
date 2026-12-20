import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

enum ViewMode { list, compact, grid }

enum SortField { name, date, size, type }

enum FileCategory {
  folder,
  image,
  video,
  audio,
  archive,
  apk,
  textCode,
  document,
  other,
}

class FileEntry {
  final String path;
  final String name;
  final bool isDirectory;
  final int size;
  final DateTime modified;
  final String extension;
  final FileCategory category;

  const FileEntry({
    required this.path,
    required this.name,
    required this.isDirectory,
    required this.size,
    required this.modified,
    required this.extension,
    required this.category,
  });

  static FileEntry fromEntity(FileSystemEntity entity) {
    final isDir = entity is Directory;
    final stat = entity.statSync();
    final name = p.basename(entity.path);
    final ext = isDir ? '' : p.extension(name).toLowerCase().replaceFirst('.', '');
    return FileEntry(
      path: entity.path,
      name: name,
      isDirectory: isDir,
      size: isDir ? 0 : stat.size,
      modified: stat.modified,
      extension: ext,
      category: isDir ? FileCategory.folder : categorizeExtension(ext),
    );
  }

  static FileCategory categorizeExtension(String ext) {
    const images = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'heic', 'ico'};
    const videos = {'mp4', 'mkv', 'avi', 'mov', 'webm', '3gp', 'flv', 'm4v', 'ts'};
    const audio = {'mp3', 'wav', 'flac', 'aac', 'ogg', 'm4a', 'opus', 'wma'};
    const archives = {'zip', 'rar', '7z', 'tar', 'gz', 'bz2'};
    const textCode = {
      'txt', 'md', 'json', 'xml', 'html', 'htm', 'css', 'js', 'ts', 'jsx', 'tsx',
      'java', 'kt', 'kts', 'dart', 'py', 'c', 'cpp', 'h', 'hpp', 'cs', 'go', 'rs',
      'php', 'rb', 'sh', 'bat', 'ps1', 'yaml', 'yml', 'toml', 'ini', 'cfg', 'conf',
      'log', 'csv', 'sql', 'gradle', 'properties', 'env', 'srt', 'vtt', 'svg',
    };
    const docs = {'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx'};

    if (ext == 'apk') return FileCategory.apk;
    if (images.contains(ext)) return FileCategory.image;
    if (videos.contains(ext)) return FileCategory.video;
    if (audio.contains(ext)) return FileCategory.audio;
    if (archives.contains(ext)) return FileCategory.archive;
    if (textCode.contains(ext)) return FileCategory.textCode;
    if (docs.contains(ext)) return FileCategory.document;
    return FileCategory.other;
  }
}

enum VoidTabKind {
  folder, // path == null means Home Dashboard
  category, // File category browser tab (Images, Videos, Audio, Documents, APKs)
  vision,
  sound,
  reader,
  transfer,
  editor,
  note,
  downloader,
  duplicateFinder,
  storageAnalyzer,
  safeCleaner,
  apkManager,
  recycleBin,
  themeCustomizer,
  iconsManager,
  settings,
}

class ExplorerTab {
  final String id;
  VoidTabKind kind;
  String? path; // for VoidTabKind.folder: null means Home Dashboard
  FileCategory? category; // for VoidTabKind.category
  String? customTitle; // for VoidTabKind.category
  bool pinned;
  final List<String?> backStack = [];

  ExplorerTab({
    required this.id,
    this.kind = VoidTabKind.folder,
    this.path,
    this.category,
    this.customTitle,
    this.pinned = false,
  });

  bool get isHome => kind == VoidTabKind.folder && path == null;
  bool get isFolder => kind == VoidTabKind.folder;

  String get title {
    switch (kind) {
      case VoidTabKind.folder:
        if (path == null) return 'Home';
        final base = p.basename(path!);
        if (base == '0' || base.isEmpty) return 'Internal';
        return base;
      case VoidTabKind.category:
        return customTitle ?? 'Category';
      case VoidTabKind.vision:
        return 'Void Vision';
      case VoidTabKind.sound:
        return 'Void Sound';
      case VoidTabKind.reader:
        return 'Void Reader';
      case VoidTabKind.transfer:
        return 'Void Transfer';
      case VoidTabKind.editor:
        return 'Void Editor';
      case VoidTabKind.note:
        return 'Void Note';
      case VoidTabKind.downloader:
        return 'Downloader';
      case VoidTabKind.duplicateFinder:
        return 'Duplicates';
      case VoidTabKind.storageAnalyzer:
        return 'Analyzer';
      case VoidTabKind.safeCleaner:
        return 'Cleaner';
      case VoidTabKind.apkManager:
        return 'APK Manager';
      case VoidTabKind.recycleBin:
        return 'Recycle Bin';
      case VoidTabKind.themeCustomizer:
        return 'Theme';
      case VoidTabKind.iconsManager:
        return 'Icons';
      case VoidTabKind.settings:
        return 'Settings';
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'path': path,
        'category': category?.name,
        'customTitle': customTitle,
        'pinned': pinned,
      };

  factory ExplorerTab.fromJson(Map<String, dynamic> json) {
    final kindStr = json['kind'] as String? ?? 'folder';
    final k = VoidTabKind.values.firstWhere(
      (e) => e.name == kindStr,
      orElse: () => VoidTabKind.folder,
    );
    final catStr = json['category'] as String?;
    final cat = catStr == null
        ? null
        : FileCategory.values.firstWhere((e) => e.name == catStr, orElse: () => FileCategory.other);
    return ExplorerTab(
      id: json['id'] as String? ?? 'tab_${DateTime.now().microsecondsSinceEpoch}',
      kind: k,
      path: json['path'] as String?,
      category: cat,
      customTitle: json['customTitle'] as String?,
      pinned: json['pinned'] as bool? ?? false,
    );
  }
}

class CustomIconStyle {
  final String iconKey;
  final int colorValue;

  const CustomIconStyle({required this.iconKey, required this.colorValue});

  Color get color => Color(colorValue);

  Map<String, dynamic> toJson() => {'iconKey': iconKey, 'colorValue': colorValue};

  factory CustomIconStyle.fromJson(Map<String, dynamic> json) => CustomIconStyle(
        iconKey: json['iconKey'] as String? ?? 'folder',
        colorValue: json['colorValue'] as int? ?? 0xFFE51930,
      );
}

class VoidIconCatalog {
  static const Map<String, IconData> icons = {
    'folder': Icons.folder_rounded,
    'folder_open': Icons.folder_open_rounded,
    'folder_special': Icons.folder_special_rounded,
    'star': Icons.star_rounded,
    'favorite': Icons.favorite_rounded,
    'bolt': Icons.bolt_rounded,
    'videogame': Icons.sports_esports_rounded,
    'movie': Icons.movie_rounded,
    'music': Icons.music_note_rounded,
    'image': Icons.image_rounded,
    'code': Icons.code_rounded,
    'terminal': Icons.terminal_rounded,
    'archive': Icons.folder_zip_rounded,
    'android': Icons.android_rounded,
    'download': Icons.download_rounded,
    'lock': Icons.lock_rounded,
    'shield': Icons.shield_rounded,
    'rocket': Icons.rocket_launch_rounded,
    'fire': Icons.local_fire_department_rounded,
    'diamond': Icons.diamond_rounded,
    'camera': Icons.camera_alt_rounded,
    'book': Icons.menu_book_rounded,
    'work': Icons.work_rounded,
    'cloud': Icons.cloud_rounded,
    'wifi': Icons.wifi_rounded,
    'memory': Icons.memory_rounded,
    'palette': Icons.palette_rounded,
    'build': Icons.build_rounded,
    'bug': Icons.bug_report_rounded,
    'science': Icons.science_rounded,
    'public': Icons.public_rounded,
    'description': Icons.description_rounded,
  };

  static const List<Color> palette = [
    Color(0xFFE51930), // Tw1sT Crimson
    Color(0xFFFF4D6D), // Neon Rose
    Color(0xFFFF7B00), // Blaze Orange
    Color(0xFFFFD166), // Gold
    Color(0xFF06D6A0), // Cyber Mint
    Color(0xFF00E5FF), // Electric Cyan
    Color(0xFF3A86FF), // Cobalt Blue
    Color(0xFF8338EC), // Void Purple
    Color(0xFFFF006E), // Magenta
    Color(0xFFE2E8F0), // Silver White
    Color(0xFF94A3B8), // Slate
    Color(0xFF22C55E), // Emerald
  ];

  static IconData iconFor(String key) => icons[key] ?? Icons.folder_rounded;
}

enum UndoActionType { rename, move, copy, recycle, create }

class PathPair {
  final String from;
  final String to;
  const PathPair(this.from, this.to);
}

class UndoAction {
  final UndoActionType type;
  final String label;
  final List<PathPair> pairs;
  final bool isDirectory;

  const UndoAction({
    required this.type,
    required this.label,
    required this.pairs,
    this.isDirectory = false,
  });
}

class RecycledItem {
  final String originalPath;
  final String trashPath;
  final String name;
  final bool isDirectory;
  final int deletedAtMs;

  const RecycledItem({
    required this.originalPath,
    required this.trashPath,
    required this.name,
    required this.isDirectory,
    required this.deletedAtMs,
  });

  Map<String, dynamic> toJson() => {
        'originalPath': originalPath,
        'trashPath': trashPath,
        'name': name,
        'isDirectory': isDirectory,
        'deletedAtMs': deletedAtMs,
      };

  factory RecycledItem.fromJson(Map<String, dynamic> json) => RecycledItem(
        originalPath: json['originalPath'] as String,
        trashPath: json['trashPath'] as String,
        name: json['name'] as String,
        isDirectory: json['isDirectory'] as bool? ?? false,
        deletedAtMs: json['deletedAtMs'] as int? ?? 0,
      );
}

class TransferRecord {
  final String fileName;
  final int sizeBytes;
  final bool isSent;
  final String peerName;
  final String savedPath;
  final int timestampMs;

  const TransferRecord({
    required this.fileName,
    required this.sizeBytes,
    required this.isSent,
    required this.peerName,
    required this.savedPath,
    required this.timestampMs,
  });

  Map<String, dynamic> toJson() => {
        'fileName': fileName,
        'sizeBytes': sizeBytes,
        'isSent': isSent,
        'peerName': peerName,
        'savedPath': savedPath,
        'timestampMs': timestampMs,
      };

  factory TransferRecord.fromJson(Map<String, dynamic> json) => TransferRecord(
        fileName: json['fileName'] as String,
        sizeBytes: json['sizeBytes'] as int? ?? 0,
        isSent: json['isSent'] as bool? ?? false,
        peerName: json['peerName'] as String? ?? 'Device',
        savedPath: json['savedPath'] as String? ?? '',
        timestampMs: json['timestampMs'] as int? ?? 0,
      );
}

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  double val = bytes.toDouble();
  int idx = 0;
  while (val >= 1024 && idx < units.length - 1) {
    val /= 1024;
    idx++;
  }
  return idx == 0 ? '${val.toInt()} B' : '${val.toStringAsFixed(val >= 100 ? 0 : 1)} ${units[idx]}';
}

String formatDateShort(DateTime dt) {
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '${dt.year}-$m-$d $hh:$mm';
}
