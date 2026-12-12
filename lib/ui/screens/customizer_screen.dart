import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../engine/void_state.dart';
import '../../models/void_models.dart';
import '../dialogs/color_wheel_dialog.dart';
import '../dialogs/custom_icon_dialog.dart';
import '../widgets/void_subsystem_shell.dart';

class CustomizerScreen extends StatefulWidget {
  final VoidState state;
  final int initialTab;

  const CustomizerScreen({super.key, required this.state, this.initialTab = 0});

  @override
  State<CustomizerScreen> createState() => _CustomizerScreenState();
}

class _CustomizerScreenState extends State<CustomizerScreen> with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;

  static const List<(String, String, IconData)> _commonFileTypes = [
    ('mp4', 'Video (MP4)', Icons.movie_rounded),
    ('mkv', 'Video (MKV)', Icons.movie_rounded),
    ('mp3', 'Audio (MP3)', Icons.music_note_rounded),
    ('wav', 'Audio (WAV)', Icons.music_note_rounded),
    ('png', 'Image (PNG)', Icons.image_rounded),
    ('jpg', 'Image (JPG)', Icons.image_rounded),
    ('gif', 'Image (GIF)', Icons.gif_box_rounded),
    ('webp', 'Image (WEBP)', Icons.image_rounded),
    ('pdf', 'PDF Document', Icons.picture_as_pdf_rounded),
    ('zip', 'ZIP Archive', Icons.folder_zip_rounded),
    ('rar', 'RAR Archive', Icons.folder_zip_rounded),
    ('apk', 'Android APK', Icons.android_rounded),
    ('txt', 'Plain Text', Icons.description_rounded),
    ('html', 'HTML Web', Icons.code_rounded),
    ('js', 'JavaScript', Icons.code_rounded),
    ('css', 'CSS Stylesheet', Icons.code_rounded),
    ('json', 'JSON Data', Icons.data_object_rounded),
    ('dart', 'Dart Source', Icons.code_rounded),
    ('py', 'Python Script', Icons.terminal_rounded),
    ('docx', 'Word Document', Icons.article_rounded),
    ('xlsx', 'Excel Sheet', Icons.table_chart_rounded),
    ('pptx', 'PowerPoint', Icons.slideshow_rounded),
  ];

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this, initialIndex: widget.initialTab);
    widget.state.addListener(_onUpdate);
  }

  @override
  void dispose() {
    widget.state.removeListener(_onUpdate);
    _tabCtrl.dispose();
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  Future<void> _pickColorWheel(String title, Color current, ValueChanged<Color> onPicked) async {
    final picked = await showDialog<Color>(
      context: context,
      builder: (_) => ColorWheelDialog(initialColor: current, title: title),
    );
    if (picked != null) onPicked(picked);
  }

  Future<void> _pickWallpaperFromStorage() async {
    final images = await widget.state.scanCategory(FileCategory.image, maxResults: 120);
    if (!mounted) return;
    if (images.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No images found on storage.')));
      return;
    }

    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF101018),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.72,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text('PICK WALLPAPER IMAGE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.all(10),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 8, mainAxisSpacing: 8),
                itemCount: images.length,
                itemBuilder: (_, idx) => GestureDetector(
                  onTap: () => Navigator.pop(ctx, images[idx].path),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.file(File(images[idx].path), fit: BoxFit.cover, cacheWidth: 240),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (picked != null) widget.state.updateTheme(bgImagePath: picked);
  }

  Future<void> _editExtensionIcon(String ext) async {
    final clean = ext.trim().toLowerCase().replaceFirst('.', '');
    final res = await showDialog<dynamic>(
      context: context,
      builder: (_) => CustomIconDialog(
        title: 'Icon for .$clean files',
        initialStyle: widget.state.customExtIcons[clean],
        accentColor: widget.state.accentColor,
      ),
    );
    if (res == 'RESET') {
      widget.state.setCustomExtIcon(clean, null);
    } else if (res is CustomIconStyle) {
      widget.state.setCustomExtIcon(clean, res);
    }
  }

  Future<void> _addUncommonFileType() async {
    final extCtrl = TextEditingController();
    final ext = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101018),
        title: const Text('Uncommon File Extension', style: TextStyle(color: Colors.white, fontSize: 15)),
        content: TextField(
          controller: extCtrl,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(hintText: 'e.g. iso, lua, cfg, srt, bin', hintStyle: TextStyle(color: Colors.white38)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: widget.state.accentColor),
            onPressed: () => Navigator.pop(ctx, extCtrl.text),
            child: const Text('NEXT'),
          ),
        ],
      ),
    );
    if (ext != null && ext.trim().isNotEmpty && mounted) {
      await _editExtensionIcon(ext);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final accent = s.accentColor;

    return VoidSubsystemShell(
      state: widget.state,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0E15),
        foregroundColor: Colors.white,
        title: Text('CUSTOMIZATION', style: TextStyle(color: accent, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
        actions: [
          TextButton(
            onPressed: () {
              s.resetToTw1sTTheme();
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Reset to Tw1sT Default Theme')));
            },
            child: Text('RESET', style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.bold)),
          ),
        ],
        bottom: TabBar(
          controller: _tabCtrl,
          indicatorColor: accent,
          labelColor: accent,
          unselectedLabelColor: Colors.white54,
          tabs: const [
            Tab(icon: Icon(Icons.palette_rounded, size: 18), text: 'Theme & Color'),
            Tab(icon: Icon(Icons.grid_view_rounded, size: 18), text: 'Custom Icons'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabCtrl,
        children: [
          _buildThemeTab(s, accent),
          _buildIconsTab(s, accent),
        ],
      ),
    );
  }

  Widget _buildThemeTab(VoidState s, Color accent) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('ACCENT COLOR', style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.2)),
        const SizedBox(height: 10),
        ListTile(
          tileColor: const Color(0xFF12121B),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: accent.withOpacity(0.5))),
          leading: CircleAvatar(backgroundColor: accent, radius: 16),
          title: const Text('Open Color Wheel / RGB / Hex', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
          subtitle: Text(
            '#${accent.value.toRadixString(16).substring(2).toUpperCase()}',
            style: TextStyle(color: accent, fontSize: 11, fontFamily: 'monospace'),
          ),
          trailing: const Icon(Icons.colorize_rounded, color: Colors.white70),
          onTap: () => _pickColorWheel('ACCENT COLOR', accent, (c) => s.updateTheme(accent: c)),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: VoidIconCatalog.palette.map((c) {
            final sel = c.value == accent.value;
            return GestureDetector(
              onTap: () => s.updateTheme(accent: c),
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: c,
                  shape: BoxShape.circle,
                  border: Border.all(color: sel ? Colors.white : Colors.transparent, width: 2.5),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 22),
        const Text('BACKGROUND MODE', style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.2)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _bgModeChip(s, BackgroundMode.twistDark, 'Tw1sT Void'),
            _bgModeChip(s, BackgroundMode.solidColor, 'Solid Color'),
            _bgModeChip(s, BackgroundMode.gradient, 'Gradient'),
            _bgModeChip(s, BackgroundMode.image, 'Custom Wallpaper'),
          ],
        ),
        const SizedBox(height: 14),
        if (s.bgMode == BackgroundMode.solidColor)
          ListTile(
            tileColor: const Color(0xFF12121B),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            leading: CircleAvatar(backgroundColor: s.solidBgColor),
            title: const Text('Pick Solid Background Color', style: TextStyle(color: Colors.white, fontSize: 13)),
            trailing: const Icon(Icons.color_lens_rounded, color: Colors.white70),
            onTap: () => _pickColorWheel('SOLID BACKGROUND', s.solidBgColor, (c) => s.updateTheme(solid: c)),
          ),
        if (s.bgMode == BackgroundMode.gradient)
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: s.gradientStart, foregroundColor: Colors.white),
                  icon: const Icon(Icons.colorize_rounded, size: 16),
                  label: const Text('TOP COLOR', style: TextStyle(fontSize: 11)),
                  onPressed: () => _pickColorWheel('GRADIENT TOP', s.gradientStart, (c) => s.updateTheme(gradStart: c)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: s.gradientEnd, foregroundColor: Colors.white),
                  icon: const Icon(Icons.colorize_rounded, size: 16),
                  label: const Text('BOTTOM COLOR', style: TextStyle(fontSize: 11)),
                  onPressed: () => _pickColorWheel('GRADIENT BOTTOM', s.gradientEnd, (c) => s.updateTheme(gradEnd: c)),
                ),
              ),
            ],
          ),
        if (s.bgMode == BackgroundMode.image) ...[
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
            icon: const Icon(Icons.wallpaper_rounded),
            label: const Text('CHOOSE IMAGE FROM STORAGE', style: TextStyle(fontWeight: FontWeight.bold)),
            onPressed: _pickWallpaperFromStorage,
          ),
          const SizedBox(height: 12),
          Text('Wallpaper Blur: ${s.bgBlur.toStringAsFixed(1)}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
          Slider(value: s.bgBlur, min: 0, max: 20, activeColor: accent, onChanged: (v) => s.updateTheme(blur: v)),
          Text('Dark Overlay Dim: ${(s.bgDim * 100).round()}%', style: const TextStyle(color: Colors.white70, fontSize: 12)),
          Slider(value: s.bgDim, min: 0.15, max: 0.92, activeColor: accent, onChanged: (v) => s.updateTheme(dim: v)),
        ],
      ],
    );
  }

  Widget _bgModeChip(VoidState s, BackgroundMode mode, String label) {
    final active = s.bgMode == mode;
    return ChoiceChip(
      label: Text(label, style: TextStyle(color: active ? Colors.white : Colors.white60, fontSize: 12)),
      selected: active,
      selectedColor: s.accentColor,
      backgroundColor: const Color(0xFF161622),
      onSelected: (_) => s.updateTheme(mode: mode),
    );
  }

  Widget _buildIconsTab(VoidState s, Color accent) {
    final commonKeys = _commonFileTypes.map((e) => e.$1).toSet();
    final uncommonCustom = s.customExtIcons.entries.where((e) => !commonKeys.contains(e.key)).toList();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 12)),
          icon: const Icon(Icons.add_rounded),
          label: const Text('ADD UNCOMMON FILE TYPE', style: TextStyle(fontWeight: FontWeight.bold)),
          onPressed: _addUncommonFileType,
        ),
        const SizedBox(height: 16),
        const Text('COMMON FILE TYPES (TAP TO CHANGE ICON)', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.1)),
        const SizedBox(height: 8),
        ..._commonFileTypes.map((item) {
          final custom = s.customExtIcons[item.$1];
          return ListTile(
            dense: true,
            leading: Icon(
              custom != null ? VoidIconCatalog.iconFor(custom.iconKey) : item.$3,
              color: custom?.color ?? accent,
            ),
            title: Text('.${item.$1}  —  ${item.$2}', style: const TextStyle(color: Colors.white, fontSize: 13)),
            trailing: custom != null
                ? Text('CUSTOM', style: TextStyle(color: custom.color, fontSize: 10, fontWeight: FontWeight.bold))
                : const Icon(Icons.chevron_right_rounded, color: Colors.white30, size: 18),
            onTap: () => _editExtensionIcon(item.$1),
          );
        }),
        if (uncommonCustom.isNotEmpty) ...[
          const Divider(color: Colors.white12, height: 24),
          const Text('UNCOMMON FILE TYPES', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.bold)),
          ...uncommonCustom.map((e) => ListTile(
                dense: true,
                leading: Icon(VoidIconCatalog.iconFor(e.value.iconKey), color: e.value.color),
                title: Text('.${e.key}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.white54, size: 18),
                  onPressed: () => s.setCustomExtIcon(e.key, null),
                ),
                onTap: () => _editExtensionIcon(e.key),
              )),
        ],
        if (s.customFolderIcons.isNotEmpty) ...[
          const Divider(color: Colors.white12, height: 24),
          const Text('CUSTOM FOLDER ICONS', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.bold)),
          ...s.customFolderIcons.entries.map((e) => ListTile(
                dense: true,
                leading: Icon(VoidIconCatalog.iconFor(e.value.iconKey), color: e.value.color),
                title: Text(p.basename(e.key), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.white54, size: 18),
                  onPressed: () => s.setCustomFolderIcon(e.key, null),
                ),
              )),
        ],
      ],
    );
  }
}
