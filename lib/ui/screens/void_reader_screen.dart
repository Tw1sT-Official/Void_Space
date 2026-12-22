import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../engine/void_state.dart';
import '../../models/void_models.dart';
import '../../services/native_bridge.dart';
import '../widgets/void_subsystem_shell.dart';

class VoidReaderHub extends StatefulWidget {
  final VoidState state;
  const VoidReaderHub({super.key, required this.state});

  @override
  State<VoidReaderHub> createState() => _VoidReaderHubState();
}

class _VoidReaderHubState extends State<VoidReaderHub> {
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onUpdate);
    if (widget.state.readerLibrary.isEmpty) {
      _scanPdfs();
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(_onUpdate);
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  Future<void> _scanPdfs() async {
    setState(() => _scanning = true);
    final docs = await widget.state.scanCategory(FileCategory.document, maxResults: 300);
    for (final d in docs) {
      if (d.extension == 'pdf' && !widget.state.readerLibrary.containsKey(d.path)) {
        widget.state.saveReaderProgress(d.path, 0, 0);
      }
    }
    if (mounted) setState(() => _scanning = false);
  }

  void _openPdf(String path) {
    final saved = widget.state.readerLibrary[path];
    final startPage = (saved?['page'] as num?)?.toInt() ?? 0;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VoidPdfViewerScreen(
          state: widget.state,
          pdfPath: path,
          initialPage: startPage,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.state.accentColor;
    final books = widget.state.readerLibrary.entries.where((e) => File(e.key).existsSync()).toList()
      ..sort((a, b) => ((b.value['ts'] as num?) ?? 0).compareTo((a.value['ts'] as num?) ?? 0));
    final last = widget.state.lastReaderPath;
    final hasLast = last != null && File(last).existsSync();

    return VoidSubsystemShell(
      state: widget.state,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0E15),
        foregroundColor: Colors.white,
        title: Text('VOID READER', style: TextStyle(color: accent, fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Scan Storage for PDFs',
            onPressed: _scanPdfs,
          ),
        ],
      ),
      body: _scanning
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: accent),
                  const SizedBox(height: 10),
                  const Text('Scanning PDFs...', style: TextStyle(color: Colors.white70)),
                ],
              ),
            )
          : books.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.menu_book_rounded, color: accent.withOpacity(0.6), size: 54),
                      const SizedBox(height: 12),
                      const Text('No PDF books found yet.', style: TextStyle(color: Colors.white54)),
                      const SizedBox(height: 14),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
                        icon: const Icon(Icons.search_rounded),
                        label: const Text('SCAN STORAGE FOR PDFs'),
                        onPressed: _scanPdfs,
                      ),
                    ],
                  ),
                )
              : RefreshIndicator(
                  color: accent,
                  onRefresh: _scanPdfs,
                  child: ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 84),
                  itemCount: books.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final path = books[idx].key;
                    final info = books[idx].value;
                    final page = (info['page'] as num?)?.toInt() ?? 0;
                    final total = (info['total'] as num?)?.toInt() ?? 0;
                    final progress = total > 0 ? ((page + 1) / total).clamp(0.0, 1.0) : 0.0;

                    return Card(
                      color: const Color(0xFF11111A),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: path == last ? accent.withOpacity(0.6) : Colors.white10),
                      ),
                      child: ListTile(
                        leading: Container(
                          width: 40,
                          height: 48,
                          decoration: BoxDecoration(
                            color: accent.withOpacity(0.18),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: accent.withOpacity(0.5)),
                          ),
                          child: Icon(Icons.menu_book_rounded, color: accent),
                        ),
                        title: Text(
                          p.basenameWithoutExtension(path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 4),
                            Text(
                              total > 0 ? 'Page ${page + 1} of $total' : 'Tap to start reading',
                              style: const TextStyle(color: Colors.white54, fontSize: 11),
                            ),
                            if (total > 0) ...[
                              const SizedBox(height: 5),
                              LinearProgressIndicator(value: progress, minHeight: 4, color: accent, backgroundColor: Colors.white12),
                            ],
                          ],
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, color: Colors.white38, size: 18),
                          onPressed: () => widget.state.removeReaderBook(path),
                        ),
                        onTap: () => _openPdf(path),
                      ),
                    );
                  },
                  ),
                ),
      floatingActionButton: hasLast
          ? FloatingActionButton.extended(
              backgroundColor: accent,
              foregroundColor: Colors.white,
              onPressed: () => _openPdf(last),
              icon: const Icon(Icons.auto_stories_rounded),
              label: const Text('RESUME', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1)),
            )
          : null,
    );
  }
}

class VoidPdfViewerScreen extends StatefulWidget {
  final VoidState state;
  final String pdfPath;
  final int initialPage;

  const VoidPdfViewerScreen({
    super.key,
    required this.state,
    required this.pdfPath,
    this.initialPage = 0,
  });

  @override
  State<VoidPdfViewerScreen> createState() => _VoidPdfViewerScreenState();
}

class _VoidPdfViewerScreenState extends State<VoidPdfViewerScreen> {
  int _totalPages = 0;
  int _currentPage = 0;
  Uint8List? _pageBytes;
  bool _loading = true;
  String _readingTheme = 'dark'; // dark, sepia, light
  bool _ttsActive = false;
  double _ttsSpeed = 1.0;

  @override
  void initState() {
    super.initState();
    _currentPage = widget.initialPage;
    _initPdf();
  }

  @override
  void dispose() {
    NativeBridge.ttsStop();
    NativeBridge.pdfClose();
    super.dispose();
  }

  Future<void> _initPdf() async {
    try {
      final count = await NativeBridge.pdfOpen(widget.pdfPath);
      _totalPages = count;
      if (_currentPage >= _totalPages) _currentPage = 0;
      await _renderCurrent();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _renderCurrent() async {
    if (_totalPages <= 0) return;
    setState(() => _loading = true);
    final bytes = await NativeBridge.pdfRenderPage(_currentPage, theme: _readingTheme);
    widget.state.saveReaderProgress(widget.pdfPath, _currentPage, _totalPages);
    if (!mounted) return;
    setState(() {
      _pageBytes = bytes;
      _loading = false;
    });
  }

  Future<void> _toggleTts() async {
    if (_ttsActive) {
      await NativeBridge.ttsStop();
      setState(() => _ttsActive = false);
      return;
    }
    final text = await NativeBridge.pdfExtractText(_currentPage);
    if (text.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No readable text found on this page (may be a scanned image).')),
        );
      }
      return;
    }
    final ok = await NativeBridge.ttsSpeak(text, rate: _ttsSpeed);
    if (mounted) setState(() => _ttsActive = ok);
  }

  void _setTheme(String mode) {
    setState(() => _readingTheme = mode);
    _renderCurrent();
  }

  void _showReaderMenu(Color accent) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Row(
                children: [
                  Icon(Icons.auto_stories_rounded, color: accent, size: 19),
                  const SizedBox(width: 8),
                  Text('READER OPTIONS', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2)),
                ],
              ),
            ),
            const Divider(color: Colors.white12),
            ListTile(
              dense: true,
              leading: Icon(_ttsActive ? Icons.stop_circle_rounded : Icons.record_voice_over_rounded, color: _ttsActive ? accent : Colors.white70),
              title: Text(_ttsActive ? 'Stop Voice Reader (TTS)' : 'Start Voice Reader (TTS)', style: const TextStyle(color: Colors.white, fontSize: 13)),
              subtitle: Text('Speed: ${_ttsSpeed.toStringAsFixed(1)}x', style: const TextStyle(color: Colors.white38, fontSize: 11)),
              onTap: () {
                Navigator.pop(ctx);
                _toggleTts();
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('SCREEN READING MODE', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.1)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      ('dark', 'Dark'),
                      ('sepia', 'Sepia'),
                      ('light', 'Light'),
                    ].map((pair) {
                      final sel = _readingTheme == pair.$1;
                      return ChoiceChip(
                        selected: sel,
                        selectedColor: accent,
                        backgroundColor: const Color(0xFF171724),
                        label: Text(pair.$2, style: TextStyle(color: sel ? Colors.white : Colors.white70, fontSize: 12, fontWeight: FontWeight.bold)),
                        onSelected: (_) {
                          Navigator.pop(ctx);
                          _setTheme(pair.$1);
                        },
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.state.accentColor;

    return Scaffold(
      backgroundColor: _readingTheme == 'light'
          ? const Color(0xFFF3F4F6)
          : (_readingTheme == 'sepia' ? const Color(0xFFF4ECD8) : Colors.black),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0E15),
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(p.basenameWithoutExtension(widget.pdfPath), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
            Text('Page ${_currentPage + 1} / $_totalPages', style: const TextStyle(color: Colors.white54, fontSize: 10)),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.more_vert_rounded, color: _ttsActive ? accent : Colors.white),
            tooltip: 'Reader Menu (TTS & Screen Modes)',
            onPressed: () => _showReaderMenu(accent),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_ttsActive)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              color: const Color(0xFF14141F),
              child: Row(
                children: [
                  Icon(Icons.volume_up_rounded, color: accent, size: 18),
                  const SizedBox(width: 8),
                  const Text('TTS Speed', style: TextStyle(color: Colors.white70, fontSize: 12)),
                  Expanded(
                    child: Slider(
                      value: _ttsSpeed,
                      min: 0.6,
                      max: 2.0,
                      activeColor: accent,
                      onChanged: (v) => setState(() => _ttsSpeed = v),
                    ),
                  ),
                  Text('${_ttsSpeed.toStringAsFixed(1)}x', style: TextStyle(color: accent, fontWeight: FontWeight.bold, fontSize: 12)),
                ],
              ),
            ),
          Expanded(
            child: _loading
                ? Center(child: CircularProgressIndicator(color: accent))
                : _pageBytes == null
                    ? const Center(child: Text('Unable to render PDF page.', style: TextStyle(color: Colors.white54)))
                    : InteractiveViewer(
                        minScale: 0.8,
                        maxScale: 4.0,
                        child: Center(child: Image.memory(_pageBytes!, fit: BoxFit.contain)),
                      ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            color: const Color(0xFF0E0E15),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 28),
                  onPressed: _currentPage > 0
                      ? () {
                          NativeBridge.ttsStop();
                          setState(() {
                            _ttsActive = false;
                            _currentPage--;
                          });
                          _renderCurrent();
                        }
                      : null,
                ),
                Expanded(
                  child: Slider(
                    value: _currentPage.toDouble().clamp(0, (_totalPages - 1).clamp(0, 99999).toDouble()),
                    max: (_totalPages - 1).clamp(1, 99999).toDouble(),
                    activeColor: accent,
                    inactiveColor: Colors.white12,
                    onChanged: _totalPages > 1 ? (v) => setState(() => _currentPage = v.round()) : null,
                    onChangeEnd: (_) => _renderCurrent(),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 28),
                  onPressed: _currentPage < _totalPages - 1
                      ? () {
                          NativeBridge.ttsStop();
                          setState(() {
                            _ttsActive = false;
                            _currentPage++;
                          });
                          _renderCurrent();
                        }
                      : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
