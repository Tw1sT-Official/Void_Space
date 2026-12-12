import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../../engine/void_state.dart';
import '../../models/void_models.dart';
import '../../services/native_bridge.dart';
import '../widgets/void_subsystem_shell.dart';

class VoidDownloaderScreen extends StatefulWidget {
  final VoidState state;
  const VoidDownloaderScreen({super.key, required this.state});

  @override
  State<VoidDownloaderScreen> createState() => _VoidDownloaderScreenState();
}

class _VoidDownloaderScreenState extends State<VoidDownloaderScreen> {
  final _urlCtrl = TextEditingController();
  bool _audioOnly = false;
  String _selectedQuality = 'best';

  String _engineVersion = 'Initializing...';
  bool _updatingEngine = false;
  bool _fetchingInfo = false;
  bool _downloading = false;
  double _progress = 0.0;
  String _logLine = 'Paste a link and tap CHECK LINK to preview qualities & file size.';

  // Fetched link metadata
  String? _videoTitle;
  String? _thumbnailUrl;
  int _durationSec = 0;
  List<Map<String, dynamic>> _videoOptions = [];
  List<Map<String, dynamic>> _audioOptions = [];

  @override
  void initState() {
    super.initState();
    NativeBridge.registerCallbacks(
      onYtDlpProgress: (prog, eta, line) {
        if (!mounted) return;
        setState(() {
          if (prog >= 0) _progress = (prog / 100.0).clamp(0.0, 1.0);
          _logLine = line.isNotEmpty ? line : 'Downloading... ${prog.toStringAsFixed(1)}% (ETA ${eta}s)';
        });
      },
    );
    _initEngine();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _initEngine() async {
    final res = await NativeBridge.ytdlpInit();
    if (!mounted) return;
    setState(() {
      _engineVersion = res['ok'] == true ? 'yt-dlp ${res['version']}' : 'Engine error: ${res['error'] ?? "Unavailable"}';
    });
  }

  Future<void> _updateEngineFromGitHub() async {
    setState(() {
      _updatingEngine = true;
      _logLine = 'Fetching latest yt-dlp release from GitHub...';
    });
    final res = await NativeBridge.ytdlpUpdate();
    if (!mounted) return;
    setState(() {
      _updatingEngine = false;
      if (res['ok'] == true) {
        _engineVersion = 'yt-dlp ${res['version']} (${res['status']})';
        _logLine = 'Engine updated from GitHub!';
      } else {
        _logLine = 'Update failed: ${res['error']}';
      }
    });
  }

  Future<void> _fetchInfo() async {
    final url = _urlCtrl.text.trim();
    if (url.isEmpty) return;
    setState(() {
      _fetchingInfo = true;
      _videoTitle = null;
      _thumbnailUrl = null;
      _videoOptions = [];
      _audioOptions = [];
      _logLine = 'Fetching available qualities & file sizes...';
    });
    final res = await NativeBridge.ytdlpFetchInfo(url);
    if (!mounted) return;
    setState(() {
      _fetchingInfo = false;
      if (res['ok'] == true) {
        _videoTitle = res['title'] as String?;
        _thumbnailUrl = res['thumbnail'] as String?;
        _durationSec = (res['duration'] as num?)?.toInt() ?? 0;
        _videoOptions = ((res['videoOptions'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _audioOptions = ((res['audioOptions'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        if (_audioOnly && _audioOptions.isNotEmpty) {
          _selectedQuality = _audioOptions.first['quality'] as String;
        } else if (!_audioOnly && _videoOptions.isNotEmpty) {
          _selectedQuality = _videoOptions.first['quality'] as String;
        }
        _logLine = 'Select your preferred format & quality below.';
      } else {
        _logLine = 'Could not fetch info: ${res['error']}';
      }
    });
  }

  Future<void> _startDownload() async {
    final url = _urlCtrl.text.trim();
    if (url.isEmpty) return;
    final outDir = p.join(widget.state.downloadsPath, 'VoidSpace_Downloads');
    setState(() {
      _downloading = true;
      _progress = 0.0;
      _logLine = 'Starting download...';
    });
    final res = await NativeBridge.ytdlpDownload(
      url: url,
      outputDir: outDir,
      audioOnly: _audioOnly,
      quality: _selectedQuality,
    );
    if (!mounted) return;
    setState(() {
      _downloading = false;
      if (res['ok'] == true) {
        _progress = 1.0;
        _logLine = 'Saved to $outDir';
      } else {
        _logLine = 'Error: ${res['error']}';
      }
    });
  }

  String _fmtDuration(int sec) {
    if (sec <= 0) return '';
    final m = (sec ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.state.accentColor;
    final activeOpts = _audioOnly ? _audioOptions : _videoOptions;

    return VoidSubsystemShell(
      state: widget.state,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0E15),
        foregroundColor: Colors.white,
        title: Text('VOID DOWNLOADER', style: TextStyle(color: accent, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.4)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF11111A),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: accent.withOpacity(0.45)),
            ),
            child: Row(
              children: [
                Icon(Icons.cloud_sync_rounded, color: accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('SELF-UPDATING ENGINE', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.1)),
                      Text(_engineVersion, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1A1A28),
                    foregroundColor: accent,
                    side: BorderSide(color: accent.withOpacity(0.6)),
                  ),
                  onPressed: (_updatingEngine || _downloading) ? null : _updateEngineFromGitHub,
                  child: _updatingEngine
                      ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: accent, strokeWidth: 2))
                      : const Text('UPDATE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          TextField(
            controller: _urlCtrl,
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: InputDecoration(
              hintText: 'https://youtube.com/watch?v=...',
              hintStyle: const TextStyle(color: Colors.white38),
              filled: true,
              fillColor: const Color(0xFF12121B),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: accent)),
              suffixIcon: IconButton(
                icon: Icon(Icons.content_paste_rounded, color: accent),
                tooltip: 'Paste Link',
                onPressed: () async {
                  final data = await Clipboard.getData('text/plain');
                  if (data?.text != null) setState(() => _urlCtrl.text = data!.text!);
                },
              ),
            ),
          ),
          const SizedBox(height: 10),

          SizedBox(
            height: 42,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: accent,
                side: BorderSide(color: accent.withOpacity(0.7)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: _fetchingInfo
                  ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: accent, strokeWidth: 2))
                  : const Icon(Icons.search_rounded, size: 18),
              label: Text(_fetchingInfo ? 'CHECKING LINK...' : 'CHECK LINK (PREVIEW QUALITIES & SIZE)', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
              onPressed: (_fetchingInfo || _downloading) ? null : _fetchInfo,
            ),
          ),

          if (_videoTitle != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF11111A),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white12),
              ),
              child: Row(
                children: [
                  if (_thumbnailUrl != null && _thumbnailUrl!.isNotEmpty)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(_thumbnailUrl!, width: 88, height: 56, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                    ),
                  if (_thumbnailUrl != null && _thumbnailUrl!.isNotEmpty) const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_videoTitle!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                        if (_durationSec > 0)
                          Text('Duration: ${_fmtDuration(_durationSec)}', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  label: const Center(child: Text('MP4 VIDEO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12))),
                  selected: !_audioOnly,
                  selectedColor: accent,
                  backgroundColor: const Color(0xFF14141F),
                  onSelected: (_) => setState(() {
                    _audioOnly = false;
                    _selectedQuality = _videoOptions.isNotEmpty ? _videoOptions.first['quality'] as String : 'best';
                  }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ChoiceChip(
                  label: const Center(child: Text('MP3 AUDIO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12))),
                  selected: _audioOnly,
                  selectedColor: accent,
                  backgroundColor: const Color(0xFF14141F),
                  onSelected: (_) => setState(() {
                    _audioOnly = true;
                    _selectedQuality = _audioOptions.isNotEmpty ? _audioOptions.first['quality'] as String : '320kbps';
                  }),
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),
          if (activeOpts.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('SELECT QUALITY & ESTIMATED SIZE', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.1)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: activeOpts.map((opt) {
                    final q = opt['quality'] as String;
                    final sz = (opt['sizeBytes'] as num?)?.toInt() ?? 0;
                    final sel = _selectedQuality == q;
                    return ChoiceChip(
                      label: Text(
                        sz > 0 ? '$q  •  ~${formatBytes(sz)}' : q,
                        style: TextStyle(color: sel ? Colors.white : Colors.white70, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                      selected: sel,
                      selectedColor: accent,
                      backgroundColor: const Color(0xFF14141F),
                      onSelected: (_) => setState(() => _selectedQuality = q),
                    );
                  }).toList(),
                ),
              ],
            )
          else
            Wrap(
              spacing: 8,
              children: (_audioOnly ? ['320kbps', '192kbps', '128kbps'] : ['best', '1080p', '720p', '480p']).map((q) {
                final sel = _selectedQuality == q;
                return ChoiceChip(
                  label: Text(q.toUpperCase(), style: TextStyle(color: sel ? Colors.white : Colors.white60, fontSize: 11, fontWeight: FontWeight.bold)),
                  selected: sel,
                  selectedColor: accent,
                  backgroundColor: const Color(0xFF14141F),
                  onSelected: (_) => setState(() => _selectedQuality = q),
                );
              }).toList(),
            ),

          const SizedBox(height: 16),
          SizedBox(
            height: 48,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: _downloading
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.download_rounded),
              label: Text(_downloading ? 'DOWNLOADING...' : 'DOWNLOAD (${_audioOnly ? "MP3" : "MP4"} $_selectedQuality)', style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 0.8)),
              onPressed: _downloading ? null : _startDownload,
            ),
          ),

          const SizedBox(height: 16),
          if (_downloading || _progress > 0)
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: _progress, minHeight: 8, color: accent, backgroundColor: Colors.white12),
            ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF101018),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white10),
            ),
            child: Text(_logLine, style: const TextStyle(color: Colors.white70, fontSize: 11, fontFamily: 'monospace')),
          ),
        ],
      ),
    );
  }
}
