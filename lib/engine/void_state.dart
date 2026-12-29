import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:archive/archive_io.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/void_models.dart';
import '../services/native_bridge.dart';
import 'paste_job.dart';

enum BackgroundMode { twistDark, solidColor, gradient, image }

class VoidState extends ChangeNotifier {
  SharedPreferences? _prefs;

  // Storage roots & permissions
  bool initialized = false;
  bool hasStoragePermission = false;
  List<String> storageRoots = ['/storage/emulated/0'];
  StorageSpaceInfo primarySpace = const StorageSpaceInfo(totalBytes: 0, freeBytes: 0, usedBytes: 0);
  Map<String, StorageSpaceInfo> storageSpaces = {};
  String? _recycleBinDir;

  // Multi-Tab Explorer State
  final List<ExplorerTab> tabs = [ExplorerTab(id: 'tab_home', path: null)];
  int activeTabIndex = 0;
  int _tabCounter = 1;
  final List<ExplorerTab> closedTabHistory = [];

  // Void Note (auto-saved single-page scratchpad)
  String voidNoteText = '';

  // Live Recent Files & Folders (created, downloaded, or received)
  List<String> _recentTrackedPaths = [];
  List<FileEntry> recentEntries = [];

  // Folder Contents & Selection
  List<FileEntry> currentEntries = [];
  bool isLoadingDir = false;
  String? _loadedDirPath;
  String? dirError;
  final Set<String> selectedPaths = {};

  // Clipboard (Copy / Cut)
  List<String> clipboardPaths = [];
  bool clipboardIsCut = false;

  // Undo / Redo Stacks
  final List<UndoAction> _undoStack = [];
  final List<UndoAction> _redoStack = [];
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  String? get nextUndoLabel => _undoStack.isNotEmpty ? _undoStack.last.label : null;
  String? get nextRedoLabel => _redoStack.isNotEmpty ? _redoStack.last.label : null;

  // View & Sort Preferences
  ViewMode viewMode = ViewMode.list;
  int gridColumns = 3;
  SortField sortField = SortField.name;
  bool sortAscending = true;
  bool foldersFirst = true;
  bool showHiddenFiles = false;
  bool useRecycleBin = true;
  bool appLockEnabled = false;
  int appLockMode = 0; // 0 = Off, 1 = Every Launch, 2 = Once Per Day
  String appLockType = 'any'; // 'any' | 'biometric' | 'credential'
  String lastUnlockDate = '';

  // Customizable Home Layout
  List<String> homeSectionOrder = ['quick', 'features', 'tools', 'recent'];
  List<String> homeQuickTiles = ['images', 'videos', 'audio', 'documents', 'apks', 'downloads', 'note'];

  // Universal Resume / Recently Used State across ALL subsystems
  String? lastVideoPath;
  int lastVideoPosMs = 0;
  int videoJumpSeconds = 10; // 5..30 step 5

  String? lastAudioPath;
  int lastAudioPosMs = 0;
  int audioVisualizerMode = 0; // 0=Equalizer, 1=Disc, 2=Pulse, 3=Album, 4=Lyrics
  Map<String, String> songLyrics = {}; // audioPath -> plain text lyrics
  Map<String, String> customAlbumArt = {}; // audioPath -> imagePath
  List<String> customVideoFolders = [];
  List<String> customAudioFolders = [];

  String? lastReaderPath;
  Map<String, Map<String, dynamic>> readerLibrary = {}; // pdfPath -> {page, total, ts}

  String? lastEditorPath;
  List<String> recentEditorPaths = [];

  // Bookmarks, Recycle Bin & Audio Favorites
  List<String> bookmarks = [];
  List<RecycledItem> recycledItems = [];
  List<String> favoriteAudioPaths = [];
  List<String> recentAudioPaths = [];

  // Instant MediaStore Caches (Zero lag on opening Void Vision & Void Sound)
  List<FileEntry>? _cachedVideos;
  List<FileEntry>? _cachedAudio;

  // Sidebar Accordion Expansion State (ALL hidden/collapsed by default!)
  Map<String, bool> sidebarSections = {
    'storage': false,
    'bookmarks': false,
    'features': false,
    'tools': false,
    'customization': false,
  };

  // Left-side Void Space Handle vertical position (0.15 .. 0.85)
  double edgeHandleYFraction = 0.48;

  // Tw1sT Theme & Deep Customization
  Color accentColor = const Color(0xFFE51930); // Tw1sT Crimson Red
  BackgroundMode bgMode = BackgroundMode.twistDark;
  Color solidBgColor = const Color(0xFF08080C);
  Color gradientStart = const Color(0xFF0A0609);
  Color gradientEnd = const Color(0xFF1F070D);
  String? customBgImagePath;
  double bgBlur = 4.0;
  double bgDim = 0.62;

  // Custom Folder & File-Type Icons
  Map<String, CustomIconStyle> customFolderIcons = {}; // path -> style
  Map<String, CustomIconStyle> customExtIcons = {}; // extension -> style

  ExplorerTab get activeTab => tabs[activeTabIndex];
  String get primaryRoot => storageRoots.isNotEmpty ? storageRoots.first : '/storage/emulated/0';
  String get downloadsPath => p.join(primaryRoot, 'Download');

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _loadPreferences();

    if (Platform.isAndroid) {
      await checkAndRequestPermission(requestIfDenied: false);
      initialized = true;
      notifyListeners();
      refreshStorageRoots();
    } else {
      hasStoragePermission = true;
      storageRoots = [Directory.current.path];
      initialized = true;
      notifyListeners();
    }

    final appDir = await getApplicationDocumentsDirectory();
    final trash = Directory(p.join(appDir.path, 'void_recycle_bin'));
    if (!trash.existsSync()) {
      trash.createSync(recursive: true);
    }
    _recycleBinDir = trash.path;
    refreshRecentItems();
    notifyListeners();
  }

  Future<List<FileEntry>> getVideosFast({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedVideos != null) return List<FileEntry>.from(_cachedVideos!);
    final byPath = <String, FileEntry>{};
    if (Platform.isAndroid) {
      final raw = await NativeBridge.queryMediaVideos();
      for (final m in raw) {
        final path = m['path'] as String;
        final name = m['name'] as String;
        final ext = p.extension(name).toLowerCase().replaceFirst('.', '');
        byPath[path] = FileEntry(
          path: path,
          name: name,
          isDirectory: false,
          size: (m['size'] as num?)?.toInt() ?? 0,
          modified: DateTime.fromMillisecondsSinceEpoch((m['modifiedMs'] as num?)?.toInt() ?? 0),
          extension: ext,
          category: FileCategory.video,
        );
      }
    }
    // Always scan user-added custom folders (e.g. SD card / unindexed folders)
    for (final folder in customVideoFolders) {
      _scanFolderForCategory(folder, FileCategory.video, byPath);
    }
    if (byPath.isEmpty) {
      for (final e in await scanCategory(FileCategory.video, maxResults: 500)) {
        byPath[e.path] = e;
      }
    }
    _cachedVideos = byPath.values.toList();
    return List<FileEntry>.from(_cachedVideos!);
  }

  Future<List<FileEntry>> getAudioFast({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedAudio != null) return List<FileEntry>.from(_cachedAudio!);
    final byPath = <String, FileEntry>{};
    if (Platform.isAndroid) {
      final raw = await NativeBridge.queryMediaAudio();
      for (final m in raw) {
        final path = m['path'] as String;
        final name = m['name'] as String;
        final ext = p.extension(name).toLowerCase().replaceFirst('.', '');
        byPath[path] = FileEntry(
          path: path,
          name: name,
          isDirectory: false,
          size: (m['size'] as num?)?.toInt() ?? 0,
          modified: DateTime.fromMillisecondsSinceEpoch((m['modifiedMs'] as num?)?.toInt() ?? 0),
          extension: ext,
          category: FileCategory.audio,
        );
      }
    }
    // Always scan user-added custom folders (e.g. SD card / unindexed folders)
    for (final folder in customAudioFolders) {
      _scanFolderForCategory(folder, FileCategory.audio, byPath);
    }
    if (byPath.isEmpty) {
      for (final e in await scanCategory(FileCategory.audio, maxResults: 500)) {
        byPath[e.path] = e;
      }
    }
    _cachedAudio = byPath.values.toList();
    return List<FileEntry>.from(_cachedAudio!);
  }

  void _scanFolderForCategory(String rootPath, FileCategory cat, Map<String, FileEntry> out) {
    try {
      final root = Directory(rootPath);
      if (!root.existsSync()) return;
      final queue = <Directory>[root];
      int visited = 0;
      while (queue.isNotEmpty && visited < 4000) {
        final dir = queue.removeAt(0);
        try {
          for (final entity in dir.listSync(followLinks: false)) {
            visited++;
            if (entity is Directory) {
              if (!p.basename(entity.path).startsWith('.')) queue.add(entity);
            } else if (entity is File) {
              final ext = p.extension(entity.path).toLowerCase().replaceFirst('.', '');
              if (FileEntry.categorizeExtension(ext) == cat) {
                out.putIfAbsent(entity.path, () => FileEntry.fromEntity(entity));
              }
            }
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  void toggleFavoriteAudio(String path) {
    if (favoriteAudioPaths.contains(path)) {
      favoriteAudioPaths.remove(path);
    } else {
      favoriteAudioPaths.insert(0, path);
    }
    _savePrefs();
    notifyListeners();
  }

  Future<bool> checkAndRequestPermission({bool requestIfDenied = true}) async {
    if (!Platform.isAndroid) {
      hasStoragePermission = true;
      notifyListeners();
      return true;
    }

    var manage = await Permission.manageExternalStorage.status;
    var storage = await Permission.storage.status;

    if (manage.isGranted || storage.isGranted) {
      hasStoragePermission = true;
      primarySpace = await NativeBridge.getStorageInfo(primaryRoot);
      notifyListeners();
      return true;
    }

    if (requestIfDenied) {
      manage = await Permission.manageExternalStorage.request();
      if (!manage.isGranted) {
        storage = await Permission.storage.request();
      }
      hasStoragePermission = manage.isGranted || storage.isGranted;
      if (hasStoragePermission) {
        primarySpace = await NativeBridge.getStorageInfo(primaryRoot);
      }
      notifyListeners();
    }
    return hasStoragePermission;
  }

  void _loadPreferences() {
    final prefs = _prefs;
    if (prefs == null) return;

    viewMode = ViewMode.values[prefs.getInt('viewMode') ?? 0];
    gridColumns = (prefs.getInt('gridColumns') ?? 3).clamp(2, 4);
    sortField = SortField.values[prefs.getInt('sortField') ?? 0];
    sortAscending = prefs.getBool('sortAscending') ?? true;
    foldersFirst = prefs.getBool('foldersFirst') ?? true;
    showHiddenFiles = prefs.getBool('showHiddenFiles') ?? false;
    useRecycleBin = prefs.getBool('useRecycleBin') ?? true;
    appLockEnabled = prefs.getBool('appLockEnabled') ?? false;
    appLockMode = prefs.getInt('appLockMode') ?? (appLockEnabled ? 1 : 0);
    appLockType = prefs.getString('appLockType') ?? 'any';
    lastUnlockDate = prefs.getString('lastUnlockDate') ?? '';
    homeSectionOrder = prefs.getStringList('homeSectionOrder') ?? ['quick', 'features', 'tools', 'recent'];
    homeQuickTiles = prefs.getStringList('homeQuickTiles') ?? ['images', 'videos', 'audio', 'documents', 'apks', 'downloads', 'note'];
    if (!(prefs.getBool('v014_addedNoteTile') ?? false)) {
      if (!homeQuickTiles.contains('note')) {
        homeQuickTiles.add('note');
        prefs.setStringList('homeQuickTiles', homeQuickTiles);
      }
      prefs.setBool('v014_addedNoteTile', true);
    }
    edgeHandleYFraction = prefs.getDouble('edgeHandleYFraction') ?? 0.48;

    lastVideoPath = prefs.getString('lastVideoPath');
    lastVideoPosMs = prefs.getInt('lastVideoPosMs') ?? 0;
    videoJumpSeconds = (prefs.getInt('videoJumpSeconds') ?? 10).clamp(5, 30);

    lastAudioPath = prefs.getString('lastAudioPath');
    lastAudioPosMs = prefs.getInt('lastAudioPosMs') ?? 0;
    audioVisualizerMode = (prefs.getInt('audioVisualizerMode') ?? 0).clamp(0, 4);
    final lyricsRaw = prefs.getString('songLyrics');
    if (lyricsRaw != null) {
      try {
        songLyrics = Map<String, String>.from(jsonDecode(lyricsRaw) as Map);
      } catch (_) {}
    }
    final artRaw = prefs.getString('customAlbumArt');
    if (artRaw != null) {
      try {
        customAlbumArt = Map<String, String>.from(jsonDecode(artRaw) as Map);
      } catch (_) {}
    }
    customVideoFolders = prefs.getStringList('customVideoFolders') ?? [];
    customAudioFolders = prefs.getStringList('customAudioFolders') ?? [];

    lastReaderPath = prefs.getString('lastReaderPath');
    final rLibRaw = prefs.getString('readerLibrary');
    if (rLibRaw != null) {
      try {
        final m = jsonDecode(rLibRaw) as Map<String, dynamic>;
        readerLibrary = m.map((k, v) => MapEntry(k, Map<String, dynamic>.from(v as Map)));
      } catch (_) {}
    }

    lastEditorPath = prefs.getString('lastEditorPath');
    recentEditorPaths = prefs.getStringList('recentEditorPaths') ?? [];

    accentColor = Color(prefs.getInt('accentColor') ?? 0xFFE51930);
    bgMode = BackgroundMode.values[prefs.getInt('bgMode') ?? 0];
    solidBgColor = Color(prefs.getInt('solidBgColor') ?? 0xFF08080C);
    gradientStart = Color(prefs.getInt('gradientStart') ?? 0xFF0A0609);
    gradientEnd = Color(prefs.getInt('gradientEnd') ?? 0xFF1F070D);
    customBgImagePath = prefs.getString('customBgImagePath');
    bgBlur = prefs.getDouble('bgBlur') ?? 4.0;
    bgDim = prefs.getDouble('bgDim') ?? 0.62;

    bookmarks = prefs.getStringList('bookmarks') ?? [];
    favoriteAudioPaths = prefs.getStringList('favoriteAudioPaths') ?? [];
    recentAudioPaths = prefs.getStringList('recentAudioPaths') ?? [];
    voidNoteText = prefs.getString('voidNoteText') ?? '';
    _recentTrackedPaths = prefs.getStringList('recentTrackedPaths') ?? [];

    final closedRaw = prefs.getString('closedTabHistory');
    if (closedRaw != null) {
      try {
        final list = jsonDecode(closedRaw) as List<dynamic>;
        closedTabHistory
          ..clear()
          ..addAll(list.map((e) => ExplorerTab.fromJson(e as Map<String, dynamic>)));
      } catch (_) {}
    }

    final secRaw = prefs.getString('sidebarSections');
    if (secRaw != null) {
      try {
        final map = jsonDecode(secRaw) as Map<String, dynamic>;
        map.forEach((k, v) {
          if (sidebarSections.containsKey(k) && v is bool) {
            sidebarSections[k] = v;
          }
        });
      } catch (_) {}
    }

    final folderIconsRaw = prefs.getString('customFolderIcons');
    if (folderIconsRaw != null) {
      try {
        final map = jsonDecode(folderIconsRaw) as Map<String, dynamic>;
        customFolderIcons = map.map((k, v) => MapEntry(k, CustomIconStyle.fromJson(v as Map<String, dynamic>)));
      } catch (_) {}
    }

    final extIconsRaw = prefs.getString('customExtIcons');
    if (extIconsRaw != null) {
      try {
        final map = jsonDecode(extIconsRaw) as Map<String, dynamic>;
        customExtIcons = map.map((k, v) => MapEntry(k, CustomIconStyle.fromJson(v as Map<String, dynamic>)));
      } catch (_) {}
    }

    final trashRaw = prefs.getString('recycledItems');
    if (trashRaw != null) {
      try {
        final list = jsonDecode(trashRaw) as List<dynamic>;
        recycledItems = list
            .map((e) => RecycledItem.fromJson(e as Map<String, dynamic>))
            .where((item) => File(item.trashPath).existsSync() || Directory(item.trashPath).existsSync())
            .toList();
      } catch (_) {}
    }

    final pinnedRaw = prefs.getString('pinnedTabs');
    if (pinnedRaw != null) {
      try {
        final list = jsonDecode(pinnedRaw) as List<dynamic>;
        final restored = list.map((e) => ExplorerTab.fromJson(e as Map<String, dynamic>)).toList();
        if (restored.isNotEmpty) {
          for (final t in restored) {
            t.pinned = true;
            if (t.isHome) {
              tabs[0].pinned = true;
            } else {
              final exists = tabs.any((x) => x.kind == t.kind && x.path == t.path);
              if (!exists) tabs.add(t);
            }
          }
        }
      } catch (_) {}
    }
  }

  Future<void> _savePrefs() async {
    final prefs = _prefs;
    if (prefs == null) return;
    await prefs.setInt('viewMode', viewMode.index);
    await prefs.setInt('gridColumns', gridColumns);
    await prefs.setInt('sortField', sortField.index);
    await prefs.setBool('sortAscending', sortAscending);
    await prefs.setBool('foldersFirst', foldersFirst);
    await prefs.setBool('showHiddenFiles', showHiddenFiles);
    await prefs.setBool('useRecycleBin', useRecycleBin);
    await prefs.setBool('appLockEnabled', appLockMode > 0);
    await prefs.setInt('appLockMode', appLockMode);
    await prefs.setString('appLockType', appLockType);
    await prefs.setString('lastUnlockDate', lastUnlockDate);
    await prefs.setStringList('homeSectionOrder', homeSectionOrder);
    await prefs.setStringList('homeQuickTiles', homeQuickTiles);
    await prefs.setDouble('edgeHandleYFraction', edgeHandleYFraction);

    if (lastVideoPath != null) await prefs.setString('lastVideoPath', lastVideoPath!);
    await prefs.setInt('lastVideoPosMs', lastVideoPosMs);
    await prefs.setInt('videoJumpSeconds', videoJumpSeconds);

    if (lastAudioPath != null) await prefs.setString('lastAudioPath', lastAudioPath!);
    await prefs.setInt('lastAudioPosMs', lastAudioPosMs);
    await prefs.setInt('audioVisualizerMode', audioVisualizerMode);
    await prefs.setString('songLyrics', jsonEncode(songLyrics));
    await prefs.setString('customAlbumArt', jsonEncode(customAlbumArt));
    await prefs.setStringList('customVideoFolders', customVideoFolders);
    await prefs.setStringList('customAudioFolders', customAudioFolders);

    if (lastReaderPath != null) await prefs.setString('lastReaderPath', lastReaderPath!);
    await prefs.setString('readerLibrary', jsonEncode(readerLibrary));

    if (lastEditorPath != null) await prefs.setString('lastEditorPath', lastEditorPath!);
    await prefs.setStringList('recentEditorPaths', recentEditorPaths);

    await prefs.setInt('accentColor', accentColor.value);
    await prefs.setInt('bgMode', bgMode.index);
    await prefs.setInt('solidBgColor', solidBgColor.value);
    await prefs.setInt('gradientStart', gradientStart.value);
    await prefs.setInt('gradientEnd', gradientEnd.value);
    if (customBgImagePath != null) {
      await prefs.setString('customBgImagePath', customBgImagePath!);
    } else {
      await prefs.remove('customBgImagePath');
    }
    await prefs.setDouble('bgBlur', bgBlur);
    await prefs.setDouble('bgDim', bgDim);

    await prefs.setStringList('bookmarks', bookmarks);
    await prefs.setStringList('favoriteAudioPaths', favoriteAudioPaths);
    await prefs.setStringList('recentAudioPaths', recentAudioPaths);
    await prefs.setString('sidebarSections', jsonEncode(sidebarSections));
    await prefs.setString(
      'customFolderIcons',
      jsonEncode(customFolderIcons.map((k, v) => MapEntry(k, v.toJson()))),
    );
    await prefs.setString(
      'customExtIcons',
      jsonEncode(customExtIcons.map((k, v) => MapEntry(k, v.toJson()))),
    );
    await prefs.setString(
      'recycledItems',
      jsonEncode(recycledItems.map((e) => e.toJson()).toList()),
    );
    await prefs.setString(
      'pinnedTabs',
      jsonEncode(tabs.where((t) => t.pinned).map((t) => t.toJson()).toList()),
    );
    await prefs.setString('voidNoteText', voidNoteText);
    await prefs.setStringList('recentTrackedPaths', _recentTrackedPaths);
    await prefs.setString(
      'closedTabHistory',
      jsonEncode(closedTabHistory.map((t) => t.toJson()).toList()),
    );
  }

  void saveVoidNote(String text) {
    if (voidNoteText == text) return;
    voidNoteText = text;
    _prefs?.setString('voidNoteText', voidNoteText);
  }

  void recordRecentPath(String path) {
    _recentTrackedPaths.remove(path);
    _recentTrackedPaths.insert(0, path);
    if (_recentTrackedPaths.length > 25) {
      _recentTrackedPaths = _recentTrackedPaths.sublist(0, 25);
    }
    _savePrefs();
    refreshRecentItems();
  }

  /// The entries that selection acts on: Home's Recent list, or the open folder.
  List<FileEntry> get visibleEntries => activeTab.isHome ? recentEntries : currentEntries;

  void refreshRecentItems() {
    if (!hasStoragePermission) return;
    final seen = <String>{};
    final collected = <(FileEntry entry, DateTime latestTs)>[];

    void addIfValid(String path) {
      if (seen.contains(path)) return;
      try {
        final type = FileSystemEntity.typeSync(path, followLinks: false);
        if (type == FileSystemEntityType.notFound) return;
        final entity = type == FileSystemEntityType.directory ? Directory(path) : File(path);
        final name = p.basename(path);
        if (!showHiddenFiles && name.startsWith('.')) return;
        final stat = entity.statSync();
        // Compare changed & modified so PC-overwritten files (which keep old modified date) still surface at top!
        final latest = stat.changed.isAfter(stat.modified) ? stat.changed : stat.modified;
        seen.add(path);
        collected.add((FileEntry.fromEntity(entity), latest));
      } catch (_) {}
    }

    for (final tracked in _recentTrackedPaths) {
      addIfValid(tracked);
    }

    final scanDirs = [
      p.join(downloadsPath, 'VoidSpace_Received'),
      downloadsPath,
      p.join(primaryRoot, 'Documents'),
      p.join(primaryRoot, 'DCIM', 'Camera'),
      p.join(primaryRoot, 'Pictures'),
      primaryRoot,
    ];
    for (final dPath in scanDirs) {
      try {
        final d = Directory(dPath);
        if (!d.existsSync()) continue;
        for (final e in d.listSync(followLinks: false)) {
          if (dPath == primaryRoot && e is Directory) continue;
          addIfValid(e.path);
        }
      } catch (_) {}
    }

    collected.sort((a, b) => b.$2.compareTo(a.$2));
    recentEntries = collected.take(15).map((e) => e.$1).toList();
    if (activeTab.isHome) selectedPaths.retainAll(recentEntries.map((e) => e.path).toSet());
    notifyListeners();
  }

  // --- Customization & Settings ---
  void updateTheme({
    Color? accent,
    BackgroundMode? mode,
    Color? solid,
    Color? gradStart,
    Color? gradEnd,
    String? bgImagePath,
    bool clearBgImage = false,
    double? blur,
    double? dim,
  }) {
    if (accent != null) accentColor = accent;
    if (mode != null) bgMode = mode;
    if (solid != null) solidBgColor = solid;
    if (gradStart != null) gradientStart = gradStart;
    if (gradEnd != null) gradientEnd = gradEnd;
    if (clearBgImage) {
      customBgImagePath = null;
    } else if (bgImagePath != null) {
      customBgImagePath = bgImagePath;
      bgMode = BackgroundMode.image;
    }
    if (blur != null) bgBlur = blur;
    if (dim != null) bgDim = dim;
    _savePrefs();
    notifyListeners();
  }

  void resetToTw1sTTheme() {
    accentColor = const Color(0xFFE51930);
    bgMode = BackgroundMode.twistDark;
    solidBgColor = const Color(0xFF08080C);
    gradientStart = const Color(0xFF0A0609);
    gradientEnd = const Color(0xFF1F070D);
    customBgImagePath = null;
    bgBlur = 4.0;
    bgDim = 0.62;
    _savePrefs();
    notifyListeners();
  }

  void setCustomFolderIcon(String path, CustomIconStyle? style) {
    if (style == null) {
      customFolderIcons.remove(path);
    } else {
      customFolderIcons[path] = style;
    }
    _savePrefs();
    notifyListeners();
  }

  void setCustomExtIcon(String ext, CustomIconStyle? style) {
    final clean = ext.toLowerCase().replaceFirst('.', '');
    if (style == null) {
      customExtIcons.remove(clean);
    } else {
      customExtIcons[clean] = style;
    }
    _savePrefs();
    notifyListeners();
  }

  void toggleSidebarSection(String key) {
    sidebarSections[key] = !(sidebarSections[key] ?? false);
    _savePrefs();
    notifyListeners();
  }

  void setEdgeHandleY(double fraction) {
    edgeHandleYFraction = fraction.clamp(0.14, 0.84);
    _savePrefs();
    notifyListeners();
  }

  void setViewMode(ViewMode mode, {int? columns}) {
    viewMode = mode;
    if (columns != null) gridColumns = columns.clamp(2, 4);
    _savePrefs();
    notifyListeners();
  }

  void toggleFoldersFirst() {
    foldersFirst = !foldersFirst;
    _sortEntries();
    _savePrefs();
    notifyListeners();
  }

  Future<void> refreshStorageRoots() async {
    if (!Platform.isAndroid) return;
    storageRoots = await NativeBridge.getExternalRoots();
    final map = <String, StorageSpaceInfo>{};
    for (final r in storageRoots) {
      map[r] = await NativeBridge.getStorageInfo(r);
    }
    storageSpaces = map;
    primarySpace = map[primaryRoot] ?? const StorageSpaceInfo(totalBytes: 0, freeBytes: 0, usedBytes: 0);
    notifyListeners();
  }

  void setAppLockMode(int mode) {
    appLockMode = mode.clamp(0, 2);
    appLockEnabled = appLockMode > 0;
    _savePrefs();
    notifyListeners();
  }

  void setAppLockType(String type) {
    appLockType = type;
    _savePrefs();
    notifyListeners();
  }

  bool get shouldPromptLockNow {
    if (appLockMode == 0) return false;
    if (appLockMode == 1) return true;
    final today = _todayKey();
    return lastUnlockDate != today;
  }

  void markUnlockedToday() {
    lastUnlockDate = _todayKey();
    _savePrefs();
  }

  String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  void setHomeSectionOrder(List<String> order) {
    homeSectionOrder = List<String>.from(order);
    _savePrefs();
    notifyListeners();
  }

  void setHomeQuickTiles(List<String> tiles) {
    homeQuickTiles = List<String>.from(tiles);
    _savePrefs();
    notifyListeners();
  }

  bool isProtectedPath(String path) {
    final norm = path.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
    for (final r in storageRoots) {
      final rn = r.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
      if (norm == rn) return true;
      if (norm == '$rn/Android' || norm == '$rn/Android/data' || norm == '$rn/Android/obb') return true;
    }
    return false;
  }

  void openCategoryTab(String title, FileCategory cat) {
    final existingIdx = tabs.indexWhere((t) => t.kind == VoidTabKind.category && t.category == cat);
    if (existingIdx >= 0) {
      activeTabIndex = existingIdx;
      selectedPaths.clear();
      notifyListeners();
      return;
    }
    if (activeTab.isHome) {
      activeTab.kind = VoidTabKind.category;
      activeTab.category = cat;
      activeTab.customTitle = title;
      activeTab.path = null;
      activeTab.backStack.clear();
      if (activeTab.pinned) _savePrefs();
      selectedPaths.clear();
      notifyListeners();
      return;
    }
    _tabCounter++;
    tabs.add(ExplorerTab(id: 'tab_$_tabCounter', kind: VoidTabKind.category, category: cat, customTitle: title));
    activeTabIndex = tabs.length - 1;
    selectedPaths.clear();
    notifyListeners();
  }

  void setAppLockEnabled(bool enabled) {
    setAppLockMode(enabled ? 1 : 0);
  }

  // --- Universal Resume Setters ---
  void saveVideoResume(String path, int posMs) {
    lastVideoPath = path;
    lastVideoPosMs = posMs;
    _savePrefs();
    notifyListeners();
  }

  void setVideoJumpSeconds(int seconds) {
    videoJumpSeconds = seconds.clamp(5, 30);
    _savePrefs();
    notifyListeners();
  }

  void saveAudioResume(String path, int posMs) {
    final isNewTrack = lastAudioPath != path;
    lastAudioPath = path;
    lastAudioPosMs = posMs;
    if (isNewTrack || recentAudioPaths.isEmpty || recentAudioPaths.first != path) {
      recentAudioPaths.remove(path);
      recentAudioPaths.insert(0, path);
      if (recentAudioPaths.length > 50) {
        recentAudioPaths.removeLast();
      }
    }
    _savePrefs();
    notifyListeners();
  }

  void setAudioVisualizerMode(int mode) {
    audioVisualizerMode = mode.clamp(0, 4);
    _savePrefs();
    notifyListeners();
  }

  String getLyrics(String audioPath) => songLyrics[audioPath] ?? '';

  void saveLyrics(String audioPath, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      songLyrics.remove(audioPath);
    } else {
      songLyrics[audioPath] = trimmed;
    }
    _savePrefs();
    notifyListeners();
  }

  String? getAlbumArt(String audioPath) {
    final pth = customAlbumArt[audioPath];
    if (pth != null && File(pth).existsSync()) return pth;
    return null;
  }

  void setAlbumArt(String audioPath, String? imagePath) {
    if (imagePath == null || imagePath.isEmpty) {
      customAlbumArt.remove(audioPath);
    } else {
      customAlbumArt[audioPath] = imagePath;
    }
    _savePrefs();
    notifyListeners();
  }

  void addCustomVideoFolder(String path) {
    if (!customVideoFolders.contains(path)) {
      customVideoFolders.add(path);
      _cachedVideos = null;
      _savePrefs();
      notifyListeners();
    }
  }

  void removeCustomVideoFolder(String path) {
    customVideoFolders.remove(path);
    _cachedVideos = null;
    _savePrefs();
    notifyListeners();
  }

  void addCustomAudioFolder(String path) {
    if (!customAudioFolders.contains(path)) {
      customAudioFolders.add(path);
      _cachedAudio = null;
      _savePrefs();
      notifyListeners();
    }
  }

  void removeCustomAudioFolder(String path) {
    customAudioFolders.remove(path);
    _cachedAudio = null;
    _savePrefs();
    notifyListeners();
  }

  void saveReaderProgress(String path, int page, int totalPages) {
    lastReaderPath = path;
    readerLibrary[path] = {
      'page': page,
      'total': totalPages,
      'ts': DateTime.now().millisecondsSinceEpoch,
    };
    _savePrefs();
    notifyListeners();
  }

  void removeReaderBook(String path) {
    readerLibrary.remove(path);
    if (lastReaderPath == path) lastReaderPath = null;
    _savePrefs();
    notifyListeners();
  }

  void saveEditorRecent(String path) {
    lastEditorPath = path;
    recentEditorPaths.remove(path);
    recentEditorPaths.insert(0, path);
    if (recentEditorPaths.length > 25) recentEditorPaths.removeLast();
    _savePrefs();
    notifyListeners();
  }

  void setSort(SortField field, {bool? ascending}) {
    if (sortField == field && ascending == null) {
      sortAscending = !sortAscending;
    } else {
      sortField = field;
      if (ascending != null) sortAscending = ascending;
    }
    _sortEntries();
    _savePrefs();
    notifyListeners();
  }

  void toggleHiddenFiles() {
    showHiddenFiles = !showHiddenFiles;
    _savePrefs();
    refreshCurrentTab();
  }

  void toggleUseRecycleBin(bool value) {
    useRecycleBin = value;
    _savePrefs();
    notifyListeners();
  }

  void toggleBookmark(String path) {
    if (bookmarks.contains(path)) {
      bookmarks.remove(path);
    } else {
      bookmarks.add(path);
    }
    _savePrefs();
    notifyListeners();
  }

  // --- Multi-Tab Navigation ---
  List<String>? pendingTransferFiles;
  bool pendingTransferWebShare = false;

  void addTab([String? initialPath]) {
    _tabCounter++;
    tabs.add(ExplorerTab(id: 'tab_$_tabCounter', kind: VoidTabKind.folder, path: initialPath));
    activeTabIndex = tabs.length - 1;
    selectedPaths.clear();
    refreshCurrentTab();
  }

  void openFeatureTab(VoidTabKind kind, {List<String>? transferFiles, bool webShare = false}) {
    if (kind == VoidTabKind.transfer && transferFiles != null && transferFiles.isNotEmpty) {
      pendingTransferFiles = List<String>.from(transferFiles);
      pendingTransferWebShare = webShare;
    }
    final existingIdx = tabs.indexWhere((t) => t.kind == kind);
    if (existingIdx >= 0) {
      activeTabIndex = existingIdx;
      selectedPaths.clear();
      notifyListeners();
      return;
    }
    // Smart Home Tab Reuse: if active tab is empty (on Home screen), reuse it!
    if (activeTab.isHome) {
      activeTab.kind = kind;
      activeTab.path = null;
      activeTab.backStack.clear();
      if (activeTab.pinned) _savePrefs();
      selectedPaths.clear();
      notifyListeners();
      return;
    }
    _tabCounter++;
    tabs.add(ExplorerTab(id: 'tab_$_tabCounter', kind: kind));
    activeTabIndex = tabs.length - 1;
    selectedPaths.clear();
    notifyListeners();
  }

  void moveTab(int index, int delta) {
    final target = index + delta;
    if (index < 0 || index >= tabs.length || target < 0 || target >= tabs.length) return;
    final moved = tabs.removeAt(index);
    tabs.insert(target, moved);
    if (activeTabIndex == index) {
      activeTabIndex = target;
    } else if (activeTabIndex == target) {
      activeTabIndex = index;
    }
    _savePrefs();
    notifyListeners();
  }

  void _recordClosedTab(ExplorerTab tab) {
    if (tab.isHome) return;
    closedTabHistory.removeWhere((t) => t.kind == tab.kind && t.path == tab.path);
    closedTabHistory.insert(
      0,
      ExplorerTab(id: 'hist_${DateTime.now().microsecondsSinceEpoch}', kind: tab.kind, path: tab.path),
    );
    if (closedTabHistory.length > 25) closedTabHistory.removeLast();
    _savePrefs();
  }

  bool restoreLastClosedTab() {
    if (closedTabHistory.isEmpty) return false;
    reopenClosedTab(0);
    return true;
  }

  void reopenClosedTab(int historyIndex) {
    if (historyIndex < 0 || historyIndex >= closedTabHistory.length) return;
    final item = closedTabHistory.removeAt(historyIndex);
    _savePrefs();
    if (activeTab.isHome) {
      activeTab.kind = item.kind;
      activeTab.path = item.path;
      activeTab.backStack.clear();
    } else {
      _tabCounter++;
      tabs.add(ExplorerTab(id: 'tab_$_tabCounter', kind: item.kind, path: item.path));
      activeTabIndex = tabs.length - 1;
    }
    selectedPaths.clear();
    if (activeTab.isFolder) {
      refreshCurrentTab();
    } else {
      notifyListeners();
    }
  }

  void clearClosedTabHistory() {
    closedTabHistory.clear();
    _savePrefs();
    notifyListeners();
  }

  void togglePinTab(int index) {
    if (index < 0 || index >= tabs.length) return;
    tabs[index].pinned = !tabs[index].pinned;
    _savePrefs();
    notifyListeners();
  }

  void switchTab(int index) {
    if (index < 0 || index >= tabs.length) return;
    activeTabIndex = index;
    selectedPaths.clear();
    if (activeTab.isFolder) {
      refreshCurrentTab();
    } else {
      notifyListeners();
    }
  }

  void closeTab(int index) {
    if (index < 0 || index >= tabs.length) return;
    final closing = tabs[index];
    _recordClosedTab(closing);
    if (closing.pinned) {
      closing.pinned = false;
      _savePrefs();
    }
    if (tabs.length <= 1) {
      tabs[0].kind = VoidTabKind.folder;
      tabs[0].path = null;
      tabs[0].category = null;
      tabs[0].backStack.clear();
      selectedPaths.clear();
      refreshCurrentTab();
      return;
    }
    tabs.removeAt(index);
    if (activeTabIndex >= tabs.length) {
      activeTabIndex = tabs.length - 1;
    }
    selectedPaths.clear();
    if (activeTab.isFolder) {
      refreshCurrentTab();
    } else {
      notifyListeners();
    }
  }

  void navigateTo(String? targetPath, {bool pushHistory = true}) {
    if (!activeTab.isFolder) {
      final folderIdx = tabs.indexWhere((t) => t.isFolder);
      if (folderIdx >= 0) {
        activeTabIndex = folderIdx;
      } else {
        _tabCounter++;
        tabs.insert(0, ExplorerTab(id: 'tab_$_tabCounter', kind: VoidTabKind.folder, path: null));
        activeTabIndex = 0;
      }
    }
    if (pushHistory && activeTab.path != targetPath) {
      activeTab.backStack.add(activeTab.path);
    }
    activeTab.path = targetPath;
    if (activeTab.pinned) _savePrefs();
    selectedPaths.clear();
    refreshCurrentTab();
  }

  bool goBackInTab() {
    if (selectedPaths.isNotEmpty) {
      selectedPaths.clear();
      notifyListeners();
      return true;
    }
    if (!activeTab.isFolder) {
      final folderIdx = tabs.indexWhere((t) => t.isFolder);
      if (folderIdx >= 0) {
        switchTab(folderIdx);
        return true;
      }
      return false;
    }
    if (activeTab.backStack.isNotEmpty) {
      final prev = activeTab.backStack.removeLast();
      navigateTo(prev, pushHistory: false);
      return true;
    }
    if (activeTab.path != null) {
      final cur = activeTab.path!;
      if (storageRoots.contains(cur)) {
        navigateTo(null, pushHistory: false);
        return true;
      }
      final parent = p.dirname(cur);
      if (parent != cur && parent.isNotEmpty) {
        navigateTo(parent, pushHistory: false);
        return true;
      }
      navigateTo(null, pushHistory: false);
      return true;
    }
    return false;
  }

  Future<void> refreshCurrentTab() async {
    final path = activeTab.path;
    if (path == null) {
      currentEntries = [];
      _loadedDirPath = null;
      dirError = null;
      isLoadingDir = false;
      refreshRecentItems();
      if (Platform.isAndroid && hasStoragePermission) {
        primarySpace = await NativeBridge.getStorageInfo(primaryRoot);
      }
      notifyListeners();
      return;
    }

    isLoadingDir = path != _loadedDirPath;
    dirError = null;
    notifyListeners();

    try {
      final dir = Directory(path);
      if (!await dir.exists()) {
        dirError = 'Folder does not exist.';
        currentEntries = [];
      } else {
        final raw = dir.listSync(followLinks: false);
        final list = <FileEntry>[];
        for (final entity in raw) {
          final name = p.basename(entity.path);
          if (!showHiddenFiles && name.startsWith('.')) continue;
          try {
            list.add(FileEntry.fromEntity(entity));
          } catch (_) {}
        }
        currentEntries = list;
        _loadedDirPath = path;
        _sortEntries();
      }
    } catch (e) {
      dirError = 'Unable to open folder: $e';
      currentEntries = [];
    } finally {
      isLoadingDir = false;
      notifyListeners();
    }
  }

  void _sortEntries() {
    currentEntries.sort((a, b) {
      if (foldersFirst && a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      int cmp;
      switch (sortField) {
        case SortField.name:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          break;
        case SortField.date:
          cmp = a.modified.compareTo(b.modified);
          break;
        case SortField.size:
          cmp = a.size.compareTo(b.size);
          break;
        case SortField.type:
          cmp = a.extension.compareTo(b.extension);
          if (cmp == 0) cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          break;
      }
      return sortAscending ? cmp : -cmp;
    });
  }

  // --- Selection ---
  void toggleSelect(String path) {
    if (selectedPaths.contains(path)) {
      selectedPaths.remove(path);
    } else {
      selectedPaths.add(path);
    }
    notifyListeners();
  }

  void selectAll() {
    selectedPaths
      ..clear()
      ..addAll(visibleEntries.map((e) => e.path));
    notifyListeners();
  }

  void clearSelection() {
    selectedPaths.clear();
    notifyListeners();
  }

  // --- Clipboard ---
  void copySelected() {
    clipboardPaths = selectedPaths.toList();
    clipboardIsCut = false;
    selectedPaths.clear();
    notifyListeners();
  }

  void cutSelected() {
    clipboardPaths = selectedPaths.toList();
    clipboardIsCut = true;
    selectedPaths.clear();
    notifyListeners();
  }

  void clearClipboard() {
    clipboardPaths = [];
    clipboardIsCut = false;
    notifyListeners();
  }

  // --- File Operations + Undo/Redo ---
  void _pushUndo(UndoAction action) {
    _undoStack.add(action);
    if (_undoStack.length > 40) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  String _uniquePath(String destDir, String fileName) {
    String candidate = p.join(destDir, fileName);
    if (!File(candidate).existsSync() && !Directory(candidate).existsSync()) {
      return candidate;
    }
    final base = p.basenameWithoutExtension(fileName);
    final ext = p.extension(fileName);
    int i = 1;
    while (true) {
      candidate = p.join(destDir, '${base}_$i$ext');
      if (!File(candidate).existsSync() && !Directory(candidate).existsSync()) {
        return candidate;
      }
      i++;
    }
  }

  Future<String> createFolder(String name) async {
    final dirPath = activeTab.path;
    if (dirPath == null || name.trim().isEmpty) return 'Open a folder first.';
    final target = _uniquePath(dirPath, name.trim());
    await Directory(target).create(recursive: true);
    recordRecentPath(target);
    _pushUndo(UndoAction(
      type: UndoActionType.create,
      label: 'Create folder "$name"',
      pairs: [PathPair(target, target)],
      isDirectory: true,
    ));
    await refreshCurrentTab();
    return 'Created folder "${p.basename(target)}"';
  }

  Future<String> createFile(String name) async {
    final dirPath = activeTab.path;
    if (dirPath == null || name.trim().isEmpty) return 'Open a folder first.';
    final target = _uniquePath(dirPath, name.trim());
    await File(target).create(recursive: true);
    recordRecentPath(target);
    _pushUndo(UndoAction(
      type: UndoActionType.create,
      label: 'Create file "$name"',
      pairs: [PathPair(target, target)],
      isDirectory: false,
    ));
    await refreshCurrentTab();
    return 'Created file "${p.basename(target)}"';
  }

  Future<String> renameSingle(String oldPath, String newName) async {
    if (isProtectedPath(oldPath)) return 'Protected system/storage folder cannot be renamed.';
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return 'Invalid name.';
    if (RegExp(r'[\\/:*?"<>|]').hasMatch(trimmed)) {
      return 'Name cannot contain \\ / : * ? " < > |';
    }
    final newPath = p.join(p.dirname(oldPath), trimmed);
    if (oldPath == newPath) return 'Unchanged.';
    if (File(newPath).existsSync() || Directory(newPath).existsSync()) {
      return 'An item with that name already exists.';
    }
    try {
      await _renameEntity(oldPath, newPath);
    } catch (e) {
      return 'Rename failed: $e';
    }

    // Keep cached media, favorites, recents, and bookmarks in sync
    _cachedVideos = null;
    _cachedAudio = null;
    if (recentEntries.any((e) => e.path == oldPath)) recordRecentPath(newPath);
    final favIdx = favoriteAudioPaths.indexOf(oldPath);
    if (favIdx >= 0) favoriteAudioPaths[favIdx] = newPath;
    final recIdx = recentAudioPaths.indexOf(oldPath);
    if (recIdx >= 0) recentAudioPaths[recIdx] = newPath;
    final bmIdx = bookmarks.indexOf(oldPath);
    if (bmIdx >= 0) bookmarks[bmIdx] = newPath;
    if (lastAudioPath == oldPath) lastAudioPath = newPath;
    if (lastVideoPath == oldPath) lastVideoPath = newPath;
    if (lastReaderPath == oldPath) lastReaderPath = newPath;
    if (lastEditorPath == oldPath) lastEditorPath = newPath;
    final art = customAlbumArt.remove(oldPath);
    if (art != null) customAlbumArt[newPath] = art;
    final lyrics = songLyrics.remove(oldPath);
    if (lyrics != null) songLyrics[newPath] = lyrics;
    _savePrefs();

    _pushUndo(UndoAction(
      type: UndoActionType.rename,
      label: 'Rename to "$trimmed"',
      pairs: [PathPair(oldPath, newPath)],
    ));
    refreshRecentItems();
    await refreshCurrentTab();
    notifyListeners();
    return 'Renamed to "$trimmed"';
  }

  Future<String> applyBatchRename(List<PathPair> renamePairs) async {
    final completed = <PathPair>[];
    // Use temporary names first to avoid collisions during sequential renames
    final tempMap = <PathPair>[];
    final stamp = DateTime.now().millisecondsSinceEpoch;
    for (int i = 0; i < renamePairs.length; i++) {
      final pair = renamePairs[i];
      if (pair.from == pair.to) continue;
      final tmp = p.join(p.dirname(pair.from), '.void_tmp_${stamp}_$i');
      try {
        await _renameEntity(pair.from, tmp);
        tempMap.add(PathPair(tmp, pair.to));
        completed.add(pair);
      } catch (_) {}
    }
    for (final t in tempMap) {
      try {
        final finalDest = (File(t.to).existsSync() || Directory(t.to).existsSync())
            ? _uniquePath(p.dirname(t.to), p.basename(t.to))
            : t.to;
        await _renameEntity(t.from, finalDest);
      } catch (_) {}
    }

    if (completed.isNotEmpty) {
      _pushUndo(UndoAction(
        type: UndoActionType.rename,
        label: 'Batch rename (${completed.length} items)',
        pairs: completed,
      ));
    }
    selectedPaths.clear();
    await refreshCurrentTab();
    return 'Renamed ${completed.length} item(s).';
  }

  List<String> getClipboardConflicts() {
    final destDir = activeTab.path;
    if (destDir == null || clipboardPaths.isEmpty) return [];
    final conflicts = <String>[];
    for (final src in clipboardPaths) {
      final name = p.basename(src);
      final dest = p.join(destDir, name);
      if (src != dest && (File(dest).existsSync() || Directory(dest).existsSync())) {
        conflicts.add(name);
      }
    }
    return conflicts;
  }

  /// The copy/move in progress, or null.
  PasteJob? pasteJob;

  /// conflictMode: 'overwrite' | 'rename' (keep both) | 'skip'
  Future<String> pasteClipboard({String conflictMode = 'rename'}) async {
    final destDir = activeTab.path;
    if (pasteJob != null) return 'Another copy or move is still running.';
    if (destDir == null || clipboardPaths.isEmpty) return 'Nothing to paste.';

    final clipboard = clipboardPaths;
    final sources = List<String>.of(clipboard);
    final isCut = clipboardIsCut;
    final job = PasteJob(isCut: isCut, totalItems: sources.length);
    pasteJob = job;
    notifyListeners();

    final pairs = <PathPair>[];
    final remaining = List<String>.of(sources);
    int skipped = 0;
    int failed = 0;
    try {
      final sizes = <String, int>{};
      for (final src in sources) {
        sizes[src] = await PasteJob.sizeOf(src);
        job.totalBytes += sizes[src]!;
      }

      for (var i = 0; i < sources.length && !job.cancelRequested; i++) {
        final src = sources[i];
        final name = p.basename(src);
        job.startItem(i + 1, name);
        final sizeStart = job.doneBytes;
        var dest = p.join(destDir, name);
        var replace = false;

        if (!File(src).existsSync() && !Directory(src).existsSync()) {
          failed++;
          remaining.remove(src);
          continue;
        }
        if (p.equals(src, destDir) || p.isWithin(src, destDir)) {
          failed++; // a folder cannot be pasted into itself
          continue;
        }
        if (p.equals(src, dest)) {
          if (isCut) {
            remaining.remove(src);
            continue;
          }
          dest = _uniquePath(destDir, name);
        } else if (File(dest).existsSync() || Directory(dest).existsSync()) {
          if (conflictMode == 'skip') {
            skipped++;
            continue;
          }
          if (conflictMode == 'overwrite' && !p.isWithin(dest, src)) {
            replace = true;
          } else {
            dest = _uniquePath(destDir, name);
          }
        }

        // Copy under a temporary name so a cancel or error never damages
        // the source or the item being replaced.
        final temp = _uniquePath(destDir, '.$name.voidpart');
        try {
          var moved = false;
          if (isCut && !replace) {
            try {
              await _renameEntity(src, dest);
              moved = true;
            } on FileSystemException catch (_) {
              // Different storage volume: copy, then remove the source.
            }
          }
          if (!moved) {
            await job.copy(src, temp);
            if (replace) await _deleteEntity(dest);
            await _renameEntity(temp, dest);
          }
          pairs.add(PathPair(src, dest));
          remaining.remove(src);
          recordRecentPath(dest);
          if (isCut && !moved) await _deleteEntity(src);
        } on PasteCancelled {
          await _discardPartial(temp);
        } catch (e) {
          debugPrint('Paste failed for $src: $e');
          failed++;
          await _discardPartial(temp);
        }
        job.doneBytes = sizeStart + sizes[src]!;
      }

      if (pairs.isNotEmpty) {
        _pushUndo(UndoAction(
          type: isCut ? UndoActionType.move : UndoActionType.copy,
          label: '${isCut ? "Move" : "Copy"} ${pairs.length} item(s)',
          pairs: pairs,
        ));
      }
      // Keep unfinished items on the clipboard so a move can be retried.
      if (isCut && identical(clipboardPaths, clipboard)) {
        clipboardPaths = remaining;
        if (remaining.isEmpty) clipboardIsCut = false;
      }
    } finally {
      pasteJob = null;
      job.finish();
      await refreshCurrentTab();
      notifyListeners();
    }

    final parts = <String>['${pairs.length} item(s) ${isCut ? "moved" : "copied"}'];
    if (skipped > 0) parts.add('$skipped skipped');
    if (failed > 0) parts.add('$failed failed');
    if (job.cancelRequested) parts.add('cancelled');
    return '${parts.join(', ')}.';
  }

  Future<void> _discardPartial(String temp) async {
    try {
      await _deleteEntity(temp);
    } on FileSystemException catch (e) {
      debugPrint('Could not remove partial copy $temp: $e');
    }
  }

  Future<String> deletePaths(List<String> paths, {bool forcePermanent = false}) async {
    if (paths.isEmpty) return 'Nothing selected.';
    final allowed = paths.where((p) => !isProtectedPath(p)).toList();
    if (allowed.isEmpty) return 'Protected folder(s) cannot be deleted.';
    final useTrash = useRecycleBin && !forcePermanent && _recycleBinDir != null;
    final pairs = <PathPair>[];
    int count = 0;

    for (final path in allowed) {
      try {
        final isDir = Directory(path).existsSync();
        if (useTrash) {
          final stamp = DateTime.now().millisecondsSinceEpoch;
          final trashPath = p.join(_recycleBinDir!, '${stamp}_${p.basename(path)}');
          await _moveEntity(path, trashPath);
          recycledItems.insert(
            0,
            RecycledItem(
              originalPath: path,
              trashPath: trashPath,
              name: p.basename(path),
              isDirectory: isDir,
              deletedAtMs: stamp,
            ),
          );
          pairs.add(PathPair(path, trashPath));
          count++;
        } else {
          if (isDir) {
            await Directory(path).delete(recursive: true);
          } else if (File(path).existsSync()) {
            await File(path).delete();
          }
          count++;
        }
      } catch (_) {}
    }

    if (useTrash && pairs.isNotEmpty) {
      _pushUndo(UndoAction(
        type: UndoActionType.recycle,
        label: 'Move $count item(s) to Recycle Bin',
        pairs: pairs,
      ));
      await _savePrefs();
    }

    selectedPaths.clear();
    await refreshCurrentTab();
    return useTrash
        ? 'Moved $count item(s) to Recycle Bin.'
        : 'Permanently deleted $count item(s).';
  }

  Future<String> restoreRecycledItem(RecycledItem item) async {
    try {
      final parent = Directory(p.dirname(item.originalPath));
      if (!parent.existsSync()) parent.createSync(recursive: true);
      final dest = (File(item.originalPath).existsSync() || Directory(item.originalPath).existsSync())
          ? _uniquePath(parent.path, item.name)
          : item.originalPath;
      await _moveEntity(item.trashPath, dest);
      recycledItems.removeWhere((e) => e.trashPath == item.trashPath);
      await _savePrefs();
      await refreshCurrentTab();
      return 'Restored "${item.name}".';
    } catch (e) {
      return 'Restore failed: $e';
    }
  }

  Future<void> emptyRecycleBin() async {
    for (final item in List<RecycledItem>.from(recycledItems)) {
      try {
        if (Directory(item.trashPath).existsSync()) {
          await Directory(item.trashPath).delete(recursive: true);
        } else if (File(item.trashPath).existsSync()) {
          await File(item.trashPath).delete();
        }
      } catch (_) {}
    }
    recycledItems.clear();
    await _savePrefs();
    notifyListeners();
  }

  Future<String> undo() async {
    if (_undoStack.isEmpty) return 'Nothing to undo.';
    final action = _undoStack.removeLast();
    try {
      switch (action.type) {
        case UndoActionType.rename:
          for (final pair in action.pairs.reversed) {
            await _renameEntity(pair.to, pair.from);
          }
          break;
        case UndoActionType.move:
          for (final pair in action.pairs.reversed) {
            await _moveEntity(pair.to, pair.from);
          }
          break;
        case UndoActionType.copy:
          for (final pair in action.pairs.reversed) {
            await _deleteEntity(pair.to);
          }
          break;
        case UndoActionType.recycle:
          for (final pair in action.pairs.reversed) {
            await _moveEntity(pair.to, pair.from);
            recycledItems.removeWhere((e) => e.trashPath == pair.to);
          }
          await _savePrefs();
          break;
        case UndoActionType.create:
          for (final pair in action.pairs) {
            await _deleteEntity(pair.to);
          }
          break;
      }
      _redoStack.add(action);
      await refreshCurrentTab();
      return 'Undid: ${action.label}';
    } catch (e) {
      await refreshCurrentTab();
      return 'Undo partial/failed: $e';
    }
  }

  Future<String> redo() async {
    if (_redoStack.isEmpty) return 'Nothing to redo.';
    final action = _redoStack.removeLast();
    try {
      switch (action.type) {
        case UndoActionType.rename:
          for (final pair in action.pairs) {
            await _renameEntity(pair.from, pair.to);
          }
          break;
        case UndoActionType.move:
          for (final pair in action.pairs) {
            await _moveEntity(pair.from, pair.to);
          }
          break;
        case UndoActionType.copy:
          for (final pair in action.pairs) {
            await _copyEntity(pair.from, pair.to);
          }
          break;
        case UndoActionType.recycle:
          for (final pair in action.pairs) {
            final isDir = Directory(pair.from).existsSync();
            await _moveEntity(pair.from, pair.to);
            recycledItems.insert(
              0,
              RecycledItem(
                originalPath: pair.from,
                trashPath: pair.to,
                name: p.basename(pair.from),
                isDirectory: isDir,
                deletedAtMs: DateTime.now().millisecondsSinceEpoch,
              ),
            );
          }
          await _savePrefs();
          break;
        case UndoActionType.create:
          for (final pair in action.pairs) {
            if (action.isDirectory) {
              await Directory(pair.to).create(recursive: true);
            } else {
              await File(pair.to).create(recursive: true);
            }
          }
          break;
      }
      _undoStack.add(action);
      await refreshCurrentTab();
      return 'Redid: ${action.label}';
    } catch (e) {
      await refreshCurrentTab();
      return 'Redo partial/failed: $e';
    }
  }

  // --- Built-in ZIP / Unzip with Optional Password & Subfolder Default ---
  Future<String> compressToZip(List<String> paths, String zipName, {String? password}) async {
    if (paths.isEmpty) return 'Nothing selected to compress.';
    // From Home there is no open folder, so save next to the first item.
    final destDir = activeTab.path ?? p.dirname(paths.first);
    final cleanName = zipName.toLowerCase().endsWith('.zip') ? zipName : '$zipName.zip';
    final outPath = _uniquePath(destDir, cleanName);
    final pwd = (password != null && password.isNotEmpty) ? password : null;

    await Isolate.run(() async {
      final encoder = ZipFileEncoder(password: pwd);
      encoder.create(outPath);
      for (final src in paths) {
        if (Directory(src).existsSync()) {
          await encoder.addDirectory(Directory(src));
        } else if (File(src).existsSync()) {
          await encoder.addFile(File(src));
        }
      }
      encoder.close();
    });
    recordRecentPath(outPath);
    selectedPaths.clear();
    await refreshCurrentTab();
    return pwd != null ? 'Created encrypted "${p.basename(outPath)}"' : 'Created "${p.basename(outPath)}"';
  }

  bool isZipEncrypted(String zipPath) {
    try {
      final bytes = File(zipPath).readAsBytesSync();
      final archive = ZipDecoder().decodeBytes(bytes);
      for (final f in archive) {
        if (f.isFile) {
          // Accessing content triggers decryption check if encrypted
          final _ = f.content;
        }
      }
      return false;
    } catch (_) {
      return true;
    }
  }

  Future<String> extractZip(String zipPath, {String? customDestDir, String? password, bool intoSubfolder = true}) async {
    final baseName = p.basenameWithoutExtension(zipPath);
    final destDir = customDestDir ?? (intoSubfolder ? _uniquePath(p.dirname(zipPath), baseName) : p.dirname(zipPath));
    await Directory(destDir).create(recursive: true);
    final pwd = (password != null && password.isNotEmpty) ? password : null;

    try {
      await Isolate.run(() async {
        final bytes = File(zipPath).readAsBytesSync();
        final archive = ZipDecoder().decodeBytes(bytes, password: pwd);
        for (final file in archive) {
          final outPath = p.join(destDir, file.name);
          if (file.isFile) {
            final outFile = File(outPath);
            outFile.parent.createSync(recursive: true);
            outFile.writeAsBytesSync(file.content as List<int>);
          } else {
            Directory(outPath).createSync(recursive: true);
          }
        }
      });
      await refreshCurrentTab();
      return 'Extracted to "${p.basename(destDir)}"';
    } catch (e) {
      return 'Extract failed (wrong password or corrupt ZIP).';
    }
  }

  List<ArchiveFile> peekZip(String zipPath, {String? password}) {
    final bytes = File(zipPath).readAsBytesSync();
    final pwd = (password != null && password.isNotEmpty) ? password : null;
    return ZipDecoder().decodeBytes(bytes, password: pwd).files;
  }

  /// Async folder stats (total bytes, file count, subfolder count) for Details dialog.
  Future<({int totalBytes, int files, int folders})> computeFolderStats(String dirPath) async {
    return Isolate.run(() {
      int totalBytes = 0;
      int files = 0;
      int folders = 0;
      void walk(Directory d, int depth) {
        if (depth > 12) return;
        try {
          for (final e in d.listSync(followLinks: false)) {
            if (e is Directory) {
              folders++;
              walk(e, depth + 1);
            } else if (e is File) {
              files++;
              try {
                totalBytes += e.lengthSync();
              } catch (_) {}
            }
          }
        } catch (_) {}
      }
      walk(Directory(dirPath), 0);
      return (totalBytes: totalBytes, files: files, folders: folders);
    });
  }

  /// Safe Cleaner: scans empty folders (strictly skipping Android/hidden/system), leftover APKs, and Void Space cache.
  Future<({List<String> emptyDirs, List<FileEntry> leftoverApks, List<FileEntry> appCache})> scanSafeCleaner() async {
    final root = primaryRoot;
    final emptyDirs = <String>[];
    final apks = <FileEntry>[];
    final cacheFiles = <FileEntry>[];

    const protectedTop = {'Android', 'DCIM', 'Download', 'Documents', 'Pictures', 'Music', 'Movies', 'Notifications', 'Ringtones', 'Alarms', 'Podcasts'};

    void scan(Directory d, int depth) {
      if (depth > 5) return;
      final base = p.basename(d.path);
      if (base.startsWith('.') || (depth == 1 && base == 'Android')) return;
      try {
        final children = d.listSync(followLinks: false);
        if (children.isEmpty && depth >= 1 && !(depth == 1 && protectedTop.contains(base))) {
          emptyDirs.add(d.path);
          return;
        }
        for (final e in children) {
          final name = p.basename(e.path);
          if (name.startsWith('.')) continue;
          if (e is Directory) {
            scan(e, depth + 1);
          } else if (e is File && name.toLowerCase().endsWith('.apk')) {
            try {
              apks.add(FileEntry.fromEntity(e));
            } catch (_) {}
          }
        }
      } catch (_) {}
    }

    scan(Directory(root), 0);

    try {
      final tmp = await getTemporaryDirectory();
      if (tmp.existsSync()) {
        for (final e in tmp.listSync(recursive: true, followLinks: false)) {
          if (e is File) {
            try {
              cacheFiles.add(FileEntry.fromEntity(e));
            } catch (_) {}
          }
        }
      }
    } catch (_) {}

    return (emptyDirs: emptyDirs, leftoverApks: apks, appCache: cacheFiles);
  }

  // --- Fast Recursive Search & Category Scanner ---
  Future<List<FileEntry>> searchFiles(String query, {String? rootPath, int maxResults = 250}) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return [];
    final base = rootPath ?? activeTab.path ?? primaryRoot;
    final results = <FileEntry>[];
    await _walkDir(Directory(base), (entity) {
      final name = p.basename(entity.path);
      if (!showHiddenFiles && name.startsWith('.')) return;
      if (name.toLowerCase().contains(q)) {
        try {
          results.add(FileEntry.fromEntity(entity));
        } catch (_) {}
      }
    }, maxResults: maxResults, currentCount: () => results.length);
    return results;
  }

  Future<List<FileEntry>> scanCategory(FileCategory category, {int maxResults = 400}) async {
    final results = <FileEntry>[];
    await _walkDir(Directory(primaryRoot), (entity) {
      if (entity is! File) return;
      final name = p.basename(entity.path);
      if (!showHiddenFiles && name.startsWith('.')) return;
      final ext = p.extension(name).toLowerCase().replaceFirst('.', '');
      if (FileEntry.categorizeExtension(ext) == category) {
        try {
          results.add(FileEntry.fromEntity(entity));
        } catch (_) {}
      }
    }, maxResults: maxResults, currentCount: () => results.length);
    results.sort((a, b) => b.modified.compareTo(a.modified));
    return results;
  }

  Future<void> _walkDir(
    Directory dir,
    void Function(FileSystemEntity) onEntity, {
    required int maxResults,
    required int Function() currentCount,
    int depth = 0,
  }) async {
    if (depth > 8 || currentCount() >= maxResults) return;
    final name = p.basename(dir.path);
    if (name == 'Android' && depth == 1) return; // Skip protected /Android/data trees
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (currentCount() >= maxResults) break;
        onEntity(entity);
        if (entity is Directory) {
          final subName = p.basename(entity.path);
          if (!showHiddenFiles && subName.startsWith('.')) continue;
          await _walkDir(entity, onEntity, maxResults: maxResults, currentCount: currentCount, depth: depth + 1);
        }
      }
    } catch (_) {}
  }

  // --- Low-level FS helpers ---
  Future<void> _renameEntity(String from, String to) async {
    if (Directory(from).existsSync()) {
      await Directory(from).rename(to);
    } else if (File(from).existsSync()) {
      await File(from).rename(to);
    }
  }

  Future<void> _moveEntity(String from, String to) async {
    try {
      await _renameEntity(from, to);
    } catch (_) {
      await _copyEntity(from, to);
      await _deleteEntity(from);
    }
  }

  Future<void> _copyEntity(String from, String to) async {
    if (Directory(from).existsSync()) {
      await Directory(to).create(recursive: true);
      await for (final entity in Directory(from).list(followLinks: false)) {
        final childDest = p.join(to, p.basename(entity.path));
        await _copyEntity(entity.path, childDest);
      }
    } else if (File(from).existsSync()) {
      await File(from).copy(to);
    }
  }

  Future<void> _deleteEntity(String path) async {
    if (Directory(path).existsSync()) {
      await Directory(path).delete(recursive: true);
    } else if (File(path).existsSync()) {
      await File(path).delete();
    }
  }
}
