import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../engine/void_state.dart';
import '../../models/void_models.dart';
import '../../services/native_bridge.dart';
import '../../services/transfer_service.dart';
import '../widgets/void_subsystem_shell.dart';

enum _TransferView { home, sendPicker, sendRadar, webShare, receiveWaiting }

enum _PickerSort { name, size, date }

class TransferHubScreen extends StatefulWidget {
  final VoidState state;
  final TransferService transfer;
  final int initialTab; // kept for backward compatibility (1 => direct webShare)
  final List<String>? filesToSend;

  const TransferHubScreen({
    super.key,
    required this.state,
    required this.transfer,
    this.initialTab = 0,
    this.filesToSend,
  });

  @override
  State<TransferHubScreen> createState() => _TransferHubScreenState();
}

class _TransferHubScreenState extends State<TransferHubScreen> with SingleTickerProviderStateMixin {
  late AnimationController _radarCtrl;
  _TransferView _view = _TransferView.home;

  final List<String> _selectedFiles = [];
  bool _pickerGrid = true; // Grid by default!
  _PickerSort _pickerSort = _PickerSort.name;
  bool _pickerSortAsc = true;
  late String _pickerDir;
  List<FileEntry> _pickerEntries = [];
  bool _showHotspotWifiQr = false;
  bool _isSettingUp = false;

  @override
  void initState() {
    super.initState();
    _radarCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 3))..repeat();
    _pickerDir = widget.state.primaryRoot;
    widget.transfer.addListener(_onUpdate);

    // Check if files were passed via Explorer Share or pending state
    final incoming = widget.filesToSend ?? widget.state.pendingTransferFiles;
    final wantWeb = widget.initialTab == 1 || widget.state.pendingTransferWebShare;
    widget.state.pendingTransferFiles = null;
    widget.state.pendingTransferWebShare = false;

    if (incoming != null && incoming.isNotEmpty) {
      _selectedFiles.addAll(incoming.where((f) => File(f).existsSync()));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (wantWeb) {
          _enterWebShare();
        } else {
          _enterSendRadar();
        }
      });
    } else {
      _loadPickerDir(_pickerDir);
    }
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.transfer.removeListener(_onUpdate);
    _radarCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  void _loadPickerDir(String dirPath) {
    final dir = Directory(dirPath);
    final entries = <FileEntry>[];
    if (dir.existsSync()) {
      try {
        for (final e in dir.listSync(followLinks: false)) {
          final name = p.basename(e.path);
          if (name.startsWith('.')) continue;
          try {
            entries.add(FileEntry.fromEntity(e));
          } catch (_) {}
        }
      } catch (_) {}
    }
    _sortPickerList(entries);
    setState(() {
      _pickerDir = dirPath;
      _pickerEntries = entries;
    });
  }

  void _sortPickerList(List<FileEntry> list) {
    list.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      int cmp;
      switch (_pickerSort) {
        case _PickerSort.name:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          break;
        case _PickerSort.size:
          cmp = a.size.compareTo(b.size);
          break;
        case _PickerSort.date:
          cmp = a.modified.compareTo(b.modified);
          break;
      }
      return _pickerSortAsc ? cmp : -cmp;
    });
  }

  // ==================== AUTOMATIC PERMISSIONS + SYSTEM CHECK ====================
  Future<void> _ensureTransferReady({required bool startHotspotIfNeeded, required bool requireWifi}) async {
    if (_isSettingUp) return;
    setState(() => _isSettingUp = true);
    try {
      await widget.transfer.requestNearbyPermissions();
      final prereqs = await widget.transfer.checkTransferPrereqs();
      final locOn = prereqs['location'] ?? true;
      final wifiOn = prereqs['wifi'] ?? true;

      if (!locOn && mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: const Color(0xFF101018),
            title: const Row(
              children: [
                Icon(Icons.location_on_rounded, color: Colors.amber),
                SizedBox(width: 8),
                Text('Turn On Location', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
              ],
            ),
            content: const Text(
              'Android requires Location to be ON to start a local Hotspot or discover nearby devices.',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('LATER', style: TextStyle(color: Colors.white54))),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: widget.state.accentColor, foregroundColor: Colors.white),
                onPressed: () {
                  Navigator.pop(ctx);
                  NativeBridge.openLocationSettings();
                },
                child: const Text('ENABLE LOCATION'),
              ),
            ],
          ),
        );
      }

      if (requireWifi && !wifiOn) {
        await NativeBridge.openWifiPanel();
      }

      await widget.transfer.refreshNetwork();

      if (startHotspotIfNeeded && !widget.transfer.isHotspotActive) {
        await widget.transfer.startAutoHotspot();
      }
    } finally {
      if (mounted) setState(() => _isSettingUp = false);
    }
  }

  Future<void> _enterSendPicker() async {
    _loadPickerDir(_pickerDir);
    setState(() => _view = _TransferView.sendPicker);
  }

  Future<void> _enterSendRadar() async {
    if (_selectedFiles.isEmpty) {
      _toast('Select at least 1 file first.');
      return;
    }
    setState(() => _view = _TransferView.sendRadar);
    await widget.transfer.stopWebShare();
    await _ensureTransferReady(startHotspotIfNeeded: false, requireWifi: true);
    await widget.transfer.startRadarScan();
  }

  Future<void> _enterWebShare() async {
    if (_selectedFiles.isEmpty) {
      _toast('Select at least 1 file first.');
      return;
    }
    setState(() {
      _view = _TransferView.webShare;
      _showHotspotWifiQr = false;
    });
    await widget.transfer.stopRadar();
    await _ensureTransferReady(
      startHotspotIfNeeded: widget.transfer.localIp == null || widget.transfer.localIp!.isEmpty,
      requireWifi: false,
    );
    await widget.transfer.startWebShare(_selectedFiles);
  }

  Future<void> _enterReceive() async {
    setState(() => _view = _TransferView.receiveWaiting);
    await widget.transfer.stopWebShare();
    final saveDir = p.join(widget.state.downloadsPath, 'VoidSpace_Received');
    await _ensureTransferReady(startHotspotIfNeeded: true, requireWifi: false);
    await widget.transfer.startRadarReceive(saveDir);
  }

  Future<void> _exitToHome() async {
    await widget.transfer.stopRadar();
    await widget.transfer.stopWebShare();
    await widget.transfer.stopAutoHotspot();
    await NativeBridge.disconnectHotspotNetwork();
    if (mounted) setState(() => _view = _TransferView.home);
  }

  Future<void> _scanReceiverQr() async {
    if (_selectedFiles.isEmpty) {
      _toast('Select files to send first.');
      return;
    }
    final cam = await Permission.camera.request();
    if (!cam.isGranted) {
      _toast('Camera permission is required to scan QR codes.');
      return;
    }
    final qr = await NativeBridge.scanQrCode();
    if (qr == null || qr.isEmpty || !mounted) return;

    _toast('Connecting & sending ${_selectedFiles.length} file(s)...');
    final ok = await widget.transfer.sendViaQrPayload(qr, _selectedFiles);
    if (mounted) {
      _toast(ok ? 'Sent ${_selectedFiles.length} file(s)!' : (widget.transfer.lastStatusMessage ?? 'Transfer failed'));
    }
  }

  void _showDirectIpDialog() {
    final ipCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101018),
        title: const Text('Send to Receiver IP', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: ipCtrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'e.g. 192.168.43.1',
            hintStyle: TextStyle(color: Colors.white38),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL', style: TextStyle(color: Colors.white54))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: widget.state.accentColor, foregroundColor: Colors.white),
            onPressed: () async {
              final ip = ipCtrl.text.trim();
              Navigator.pop(ctx);
              if (ip.isEmpty) return;
              final ok = await widget.transfer.sendFilesToIp(ip, TransferService.radarTransferPort, ip, _selectedFiles);
              _toast(ok ? 'Sent ${_selectedFiles.length} file(s)!' : (widget.transfer.lastStatusMessage ?? 'Failed'));
            },
            child: const Text('SEND'),
          ),
        ],
      ),
    );
  }

  void _showHistorySheet() {
    final t = widget.transfer;
    final accent = widget.state.accentColor;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF101018),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: 420,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
                child: Row(
                  children: [
                    Icon(Icons.history_rounded, color: accent),
                    const SizedBox(width: 8),
                    const Expanded(child: Text('TRANSFER HISTORY', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.1))),
                    if (t.history.isNotEmpty)
                      TextButton(
                        onPressed: () {
                          t.clearHistory();
                          Navigator.pop(ctx);
                        },
                        child: const Text('CLEAR', style: TextStyle(color: Colors.redAccent, fontSize: 11)),
                      ),
                  ],
                ),
              ),
              const Divider(color: Colors.white12),
              Expanded(
                child: t.history.isEmpty
                    ? const Center(child: Text('No transfer history yet.', style: TextStyle(color: Colors.white38)))
                    : ListView.builder(
                        itemCount: t.history.length,
                        itemBuilder: (_, i) {
                          final h = t.history[i];
                          return ListTile(
                            dense: true,
                            leading: Icon(
                              h.isSent ? Icons.upload_rounded : Icons.download_rounded,
                              color: h.isSent ? accent : Colors.greenAccent,
                            ),
                            title: Text(h.fileName, style: const TextStyle(color: Colors.white, fontSize: 13), overflow: TextOverflow.ellipsis),
                            subtitle: Text('${h.isSent ? "Sent to" : "From"} ${h.peerName} • ${formatBytes(h.sizeBytes)}', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.state.accentColor;

    return VoidSubsystemShell(
      state: widget.state,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        backgroundColor: const Color(0xFF0E0E16),
        leading: _view != _TransferView.home
            ? IconButton(
                icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 18),
                onPressed: () {
                  if (_view == _TransferView.webShare) {
                    _enterSendRadar();
                  } else {
                    _exitToHome();
                  }
                },
              )
            : null,
        title: Text(
          _viewTitle(),
          style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 15, letterSpacing: 1.5),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.history_rounded, color: Colors.white70, size: 20),
            tooltip: 'Transfer History',
            onPressed: _showHistorySheet,
          ),
        ],
      ),
      body: _buildBody(accent),
    );
  }

  String _viewTitle() {
    switch (_view) {
      case _TransferView.home:
        return 'VOID TRANSFER';
      case _TransferView.sendPicker:
        return 'SELECT FILES';
      case _TransferView.sendRadar:
        return 'SEND — RADAR';
      case _TransferView.webShare:
        return 'WEB SHARE';
      case _TransferView.receiveWaiting:
        return 'RECEIVE';
    }
  }

  Widget _buildBody(Color accent) {
    switch (_view) {
      case _TransferView.home:
        return _buildHome(accent);
      case _TransferView.sendPicker:
        return _buildSendPicker(accent);
      case _TransferView.sendRadar:
        return _buildSendRadar(accent);
      case _TransferView.webShare:
        return _buildWebShare(accent);
      case _TransferView.receiveWaiting:
        return _buildReceiveWaiting(accent);
    }
  }

  // ==================== 1. CLEAN START SCREEN (ONLY SEND & RECEIVE) ====================
  Widget _buildHome(Color accent) {
    final t = widget.transfer;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF12121B),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white12),
          ),
          child: Row(
            children: [
              Icon(Icons.devices_rounded, color: accent, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t.deviceName, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                    Text(
                      t.localIp != null ? 'Wi-Fi IP: ${t.localIp}' : 'Ready for direct Hotspot / Wi-Fi transfer',
                      style: const TextStyle(color: Colors.white54, fontSize: 11),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.edit_rounded, color: Colors.white54, size: 18),
                onPressed: () {
                  final ctrl = TextEditingController(text: t.deviceName);
                  showDialog(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      backgroundColor: const Color(0xFF101018),
                      title: const Text('Device Name', style: TextStyle(color: Colors.white, fontSize: 15)),
                      content: TextField(controller: ctrl, autofocus: true, style: const TextStyle(color: Colors.white)),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL')),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
                          onPressed: () {
                            t.setDeviceName(ctrl.text);
                            Navigator.pop(ctx);
                          },
                          child: const Text('SAVE'),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 28),
        Row(
          children: [
            Expanded(
              child: _bigActionCard(
                icon: Icons.upload_rounded,
                title: 'SEND',
                subtitle: 'Pick files, scan QR,\nRadar, or Web Share',
                color: accent,
                onTap: _enterSendPicker,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: _bigActionCard(
                icon: Icons.download_rounded,
                title: 'RECEIVE',
                subtitle: 'Auto Hotspot + QR\nfor instant receive',
                color: Colors.greenAccent,
                onTap: _enterReceive,
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF12121B),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white10),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('HOW IT WORKS', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w900, fontSize: 11, letterSpacing: 1.2)),
              SizedBox(height: 6),
              Text('• Phone to Phone: Tap RECEIVE on one phone (auto-starts Hotspot + QR), then tap SEND → Scan QR on the other.', style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.4)),
              SizedBox(height: 4),
              Text('• Send to Any Device / PC: Tap SEND → select files → tap the Web Share icon to share via browser QR.', style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.4)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _bigActionCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        height: 196,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xFF12121B),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withOpacity(0.65), width: 1.5),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 66,
              height: 66,
              decoration: BoxDecoration(color: color.withOpacity(0.16), shape: BoxShape.circle),
              child: Icon(icon, color: color, size: 34),
            ),
            const SizedBox(height: 14),
            Text(title, style: TextStyle(color: color, fontWeight: FontWeight.w900, fontSize: 17, letterSpacing: 1.6)),
            const SizedBox(height: 6),
            Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60, fontSize: 11, height: 1.3)),
          ],
        ),
      ),
    );
  }

  // ==================== 2. SEND FILE PICKER (GRID DEFAULT + LIST/SORT + BOTTOM CONFIRM) ====================
  Widget _buildSendPicker(Color accent) {
    final root = widget.state.primaryRoot;
    final quickDirs = <(String, String)>[
      ('Internal', root),
      ('Download', p.join(root, 'Download')),
      ('DCIM', p.join(root, 'DCIM')),
      ('Pictures', p.join(root, 'Pictures')),
      ('Music', p.join(root, 'Music')),
      ('Movies', p.join(root, 'Movies')),
    ];

    return Column(
      children: [
        // Quick folder chips
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            children: quickDirs.map((d) {
              final active = _pickerDir == d.$2;
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(d.$1, style: TextStyle(color: active ? Colors.white : Colors.white70, fontSize: 11)),
                  selected: active,
                  selectedColor: accent,
                  backgroundColor: const Color(0xFF151520),
                  onSelected: (_) => _loadPickerDir(d.$2),
                ),
              );
            }).toList(),
          ),
        ),
        // Path + View toggle (Grid/List) + Sort bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          color: const Color(0xFF12121B),
          child: Row(
            children: [
              if (_pickerDir != root)
                IconButton(
                  icon: const Icon(Icons.arrow_upward_rounded, color: Colors.white70, size: 18),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  onPressed: () => _loadPickerDir(p.dirname(_pickerDir)),
                ),
              Expanded(
                child: Text(
                  _pickerDir == root ? 'Internal' : _pickerDir.replaceFirst(root, 'Internal'),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                icon: Icon(_pickerGrid ? Icons.view_list_rounded : Icons.grid_view_rounded, color: accent, size: 20),
                tooltip: _pickerGrid ? 'Switch to List' : 'Switch to Grid',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                onPressed: () => setState(() => _pickerGrid = !_pickerGrid),
              ),
              PopupMenuButton<_PickerSort>(
                icon: const Icon(Icons.sort_rounded, color: Colors.white70, size: 20),
                color: const Color(0xFF14141F),
                onSelected: (s) {
                  setState(() {
                    if (_pickerSort == s) {
                      _pickerSortAsc = !_pickerSortAsc;
                    } else {
                      _pickerSort = s;
                      _pickerSortAsc = true;
                    }
                    _sortPickerList(_pickerEntries);
                  });
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: _PickerSort.name, child: Text('Sort by Name', style: TextStyle(color: _pickerSort == _PickerSort.name ? accent : Colors.white))),
                  PopupMenuItem(value: _PickerSort.size, child: Text('Sort by Size', style: TextStyle(color: _pickerSort == _PickerSort.size ? accent : Colors.white))),
                  PopupMenuItem(value: _PickerSort.date, child: Text('Sort by Date', style: TextStyle(color: _pickerSort == _PickerSort.date ? accent : Colors.white))),
                ],
              ),
            ],
          ),
        ),
        // File Grid or List
        Expanded(
          child: _pickerEntries.isEmpty
              ? const Center(child: Text('Folder is empty', style: TextStyle(color: Colors.white38)))
              : _pickerGrid
                  ? GridView.builder(
                      padding: const EdgeInsets.all(10),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        childAspectRatio: 0.88,
                      ),
                      itemCount: _pickerEntries.length,
                      itemBuilder: (_, i) {
                        final e = _pickerEntries[i];
                        final checked = _selectedFiles.contains(e.path);
                        return GestureDetector(
                          onTap: () {
                            if (e.isDirectory) {
                              _loadPickerDir(e.path);
                            } else {
                              setState(() => checked ? _selectedFiles.remove(e.path) : _selectedFiles.add(e.path));
                            }
                          },
                          child: Container(
                            decoration: BoxDecoration(
                              color: checked ? accent.withOpacity(0.18) : const Color(0xFF12121B),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: checked ? accent : Colors.white10, width: checked ? 1.8 : 1),
                            ),
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Expanded(
                                        child: Padding(
                                          padding: const EdgeInsets.all(6),
                                          child: e.category == FileCategory.image
                                              ? ClipRRect(
                                                  borderRadius: BorderRadius.circular(8),
                                                  child: Image.file(File(e.path), fit: BoxFit.cover, width: double.infinity, cacheWidth: 200, errorBuilder: (_, __, ___) => const Icon(Icons.image_rounded, color: Colors.white54, size: 32)),
                                                )
                                              : Icon(
                                                  e.isDirectory ? Icons.folder_rounded : _iconForCat(e.category),
                                                  color: e.isDirectory ? accent : Colors.white70,
                                                  size: 36,
                                                ),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                                        child: Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 11)),
                                      ),
                                    ],
                                  ),
                                ),
                                if (!e.isDirectory)
                                  Positioned(
                                    top: 6,
                                    right: 6,
                                    child: Icon(
                                      checked ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                      color: checked ? accent : Colors.white38,
                                      size: 20,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    )
                  : ListView.builder(
                      itemCount: _pickerEntries.length,
                      itemBuilder: (_, i) {
                        final e = _pickerEntries[i];
                        final checked = _selectedFiles.contains(e.path);
                        return ListTile(
                          dense: true,
                          leading: Icon(e.isDirectory ? Icons.folder_rounded : _iconForCat(e.category), color: e.isDirectory ? accent : Colors.white70),
                          title: Text(e.name, style: const TextStyle(color: Colors.white, fontSize: 13), overflow: TextOverflow.ellipsis),
                          subtitle: Text(e.isDirectory ? 'Folder' : formatBytes(e.size), style: const TextStyle(color: Colors.white38, fontSize: 11)),
                          trailing: e.isDirectory
                              ? const Icon(Icons.chevron_right_rounded, color: Colors.white38)
                              : Checkbox(
                                  value: checked,
                                  activeColor: accent,
                                  onChanged: (_) => setState(() => checked ? _selectedFiles.remove(e.path) : _selectedFiles.add(e.path)),
                                ),
                          onTap: () {
                            if (e.isDirectory) {
                              _loadPickerDir(e.path);
                            } else {
                              setState(() => checked ? _selectedFiles.remove(e.path) : _selectedFiles.add(e.path));
                            }
                          },
                        );
                      },
                    ),
        ),
        // BOTTOM CONFIRM / NEXT BAR
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: BoxDecoration(
            color: const Color(0xFF101018),
            border: Border(top: BorderSide(color: accent.withOpacity(0.4))),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _selectedFiles.isEmpty ? 'Tap files to select' : '${_selectedFiles.length} file(s) selected',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _selectedFiles.isEmpty ? Colors.white12 : accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _selectedFiles.isEmpty ? null : _enterSendRadar,
                  icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                  label: Text('NEXT (${_selectedFiles.length})', style: const TextStyle(fontWeight: FontWeight.w900)),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ==================== 3. SENDER RADAR SCREEN (WITH QR + WEB SHARE + BOTTOM FILES BAR) ====================
  Widget _buildSendRadar(Color accent) {
    final t = widget.transfer;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // Quick Connect Actions: Scan QR | Web Share | Direct IP
              Row(
                children: [
                  Expanded(
                    child: _toolActionBtn(Icons.qr_code_scanner_rounded, 'Scan QR', accent, _scanReceiverQr),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _toolActionBtn(Icons.language_rounded, 'Web Share', Colors.cyanAccent, _enterWebShare),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _toolActionBtn(Icons.dialpad_rounded, 'Direct IP', Colors.white70, _showDirectIpDialog),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Radar Scanner Ring
              Center(
                child: SizedBox(
                  width: 175,
                  height: 175,
                  child: AnimatedBuilder(
                    animation: _radarCtrl,
                    builder: (_, __) => CustomPaint(
                      painter: _RadarPainter(progress: _radarCtrl.value, color: accent),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.radar_rounded, color: accent, size: 32),
                            const SizedBox(height: 4),
                            Text(_isSettingUp ? 'STARTING...' : 'SCANNING', style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 11, letterSpacing: 1.4)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (t.isTransferring) _buildProgressCard(t, accent),
              if (t.lastStatusMessage != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(t.lastStatusMessage!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60, fontSize: 12)),
                ),
              Text('NEARBY RECEIVERS (${t.peers.length})', style: const TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.2)),
              const SizedBox(height: 8),
              if (t.peers.isEmpty)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: const Color(0xFF12121B), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.white10)),
                  child: const Text(
                    'Waiting for nearby Void Space receivers...\n\nTip: Tap "Scan QR" above and scan the QR code shown on the Receiver phone for instant 1-tap connection!',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.4),
                  ),
                )
              else
                ...t.peers.map((peer) => Card(
                      color: const Color(0xFF12121B),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: accent.withOpacity(0.5))),
                      child: ListTile(
                        leading: CircleAvatar(backgroundColor: accent.withOpacity(0.2), child: Icon(Icons.phone_android_rounded, color: accent)),
                        title: Text(peer.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        subtitle: Text(peer.ip, style: const TextStyle(color: Colors.white54, fontSize: 11)),
                        trailing: ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
                          onPressed: () async {
                            final ok = await t.sendFilesToPeer(peer, _selectedFiles);
                            _toast(ok ? 'Sent ${_selectedFiles.length} file(s)!' : (t.lastStatusMessage ?? 'Failed'));
                          },
                          child: const Text('SEND'),
                        ),
                      ),
                    )),
            ],
          ),
        ),
        _buildSelectedFilesBottomBar(accent, isWebShare: false),
      ],
    );
  }

  // ==================== 4. WEB SHARE SCREEN (COMBINED WEB SHARE + VIEW ON PC + BOTTOM FILES BAR) ====================
  Widget _buildWebShare(Color accent) {
    final t = widget.transfer;
    final hasHotspot = t.isHotspotActive && t.hotspotSsid != null;
    final qrData = (_showHotspotWifiQr && hasHotspot) ? t.hotspotWifiQrPayload : t.webShareUrl;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF12121B),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: accent.withOpacity(0.5)),
                ),
                child: Column(
                  children: [
                    if (hasHotspot) ...[
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              label: const Text('1. Hotspot Wi-Fi QR', style: TextStyle(fontSize: 11)),
                              selected: _showHotspotWifiQr,
                              selectedColor: accent,
                              onSelected: (_) => setState(() => _showHotspotWifiQr = true),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ChoiceChip(
                              label: const Text('2. Download Link QR', style: TextStyle(fontSize: 11)),
                              selected: !_showHotspotWifiQr,
                              selectedColor: accent,
                              onSelected: (_) => setState(() => _showHotspotWifiQr = false),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                      child: QrImageView(data: qrData, version: QrVersions.auto, size: 190),
                    ),
                    const SizedBox(height: 12),
                    if (_showHotspotWifiQr && hasHotspot) ...[
                      Text('Wi-Fi: ${t.hotspotSsid}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                      Text('Password: ${t.hotspotPassword}', style: TextStyle(color: accent, fontWeight: FontWeight.bold, fontSize: 13)),
                    ] else ...[
                      SelectableText(t.webShareUrl, style: TextStyle(color: accent, fontWeight: FontWeight.w900, fontSize: 15)),
                      const SizedBox(height: 6),
                      TextButton.icon(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: t.webShareUrl));
                          _toast('Copied ${t.webShareUrl}');
                        },
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('COPY LINK'),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      hasHotspot
                          ? 'Step 1: Connect other phone/PC to Hotspot (${t.hotspotSsid}).\nStep 2: Scan Download Link QR or open ${t.webShareUrl} in any browser.'
                          : 'Open ${t.webShareUrl} in any phone or PC browser on the same Wi-Fi to download.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white54, fontSize: 11, height: 1.4),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        _buildSelectedFilesBottomBar(accent, isWebShare: true),
      ],
    );
  }

  // ==================== 5. RECEIVER WAITING SCREEN (AUTO HOTSPOT + QR CODE) ====================
  Widget _buildReceiveWaiting(Color accent) {
    final t = widget.transfer;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF12121B),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.greenAccent.withOpacity(0.55)),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.wifi_tethering_rounded, color: Colors.greenAccent, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    _isSettingUp ? 'STARTING RECEIVER...' : 'READY TO RECEIVE',
                    style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.4),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                child: QrImageView(data: t.receiverQrPayload, version: QrVersions.auto, size: 190),
              ),
              const SizedBox(height: 10),
              const Text(
                'Have the Sender tap "Scan QR" to connect & transfer instantly',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              if (t.isHotspotActive && t.hotspotSsid != null)
                Text('Hotspot: ${t.hotspotSsid}  •  Pass: ${t.hotspotPassword}', style: const TextStyle(color: Colors.greenAccent, fontSize: 11)),
              if (t.localIp != null)
                Text('IP: ${t.localIp}  •  Device: ${t.deviceName}', style: const TextStyle(color: Colors.white54, fontSize: 11)),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (t.isTransferring) _buildProgressCard(t, Colors.greenAccent),
        Row(
          children: [
            Expanded(
              child: Text('RECEIVED THIS SESSION (${t.sessionReceived.length})', style: const TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.2)),
            ),
            TextButton.icon(
              onPressed: () {
                final recDir = p.join(widget.state.downloadsPath, 'VoidSpace_Received');
                Directory(recDir).createSync(recursive: true);
                widget.state.addTab(recDir);
              },
              icon: const Icon(Icons.folder_open_rounded, color: Colors.greenAccent, size: 16),
              label: const Text('OPEN FOLDER', style: TextStyle(color: Colors.greenAccent, fontSize: 11, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (t.sessionReceived.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Files received will appear here and save to Download/VoidSpace_Received.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white38, fontSize: 12)),
          )
        else
          ...t.sessionReceived.map((rec) => Card(
                color: const Color(0xFF12121B),
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.check_circle_rounded, color: Colors.greenAccent),
                  title: Text(rec.fileName, style: const TextStyle(color: Colors.white, fontSize: 13), overflow: TextOverflow.ellipsis),
                  subtitle: Text('${formatBytes(rec.sizeBytes)} • From ${rec.peerName}', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                ),
              )),
      ],
    );
  }

  // ==================== PERSISTENT SELECTED FILES BAR AT BOTTOM (SHAREIT STYLE) ====================
  Widget _buildSelectedFilesBottomBar(Color accent, {required bool isWebShare}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: const Color(0xFF101018),
        border: Border(top: BorderSide(color: accent.withOpacity(0.45))),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.folder_copy_rounded, color: accent, size: 17),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('Selected Files (${_selectedFiles.length})', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                ),
                TextButton.icon(
                  onPressed: () {
                    _loadPickerDir(_pickerDir);
                    setState(() => _view = _TransferView.sendPicker);
                  },
                  icon: Icon(Icons.add_circle_outline_rounded, color: accent, size: 17),
                  label: Text('Add More', style: TextStyle(color: accent, fontWeight: FontWeight.bold, fontSize: 12)),
                ),
              ],
            ),
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _selectedFiles.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, i) {
                  final fPath = _selectedFiles[i];
                  return Chip(
                    backgroundColor: const Color(0xFF1A1A26),
                    side: const BorderSide(color: Colors.white12),
                    visualDensity: VisualDensity.compact,
                    label: Text(p.basename(fPath), style: const TextStyle(color: Colors.white, fontSize: 11)),
                    deleteIcon: const Icon(Icons.close, color: Colors.white54, size: 14),
                    onDeleted: () {
                      setState(() => _selectedFiles.removeAt(i));
                      if (isWebShare) widget.transfer.updateWebShareFiles(_selectedFiles);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolActionBtn(IconData icon, String label, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF14141F),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withOpacity(0.45)),
        ),
        child: Column(
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 4),
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }

  Widget _buildProgressCard(TransferService t, Color color) {
    final speedLabel = t.activeTransferSpeedBps > 0 ? '${formatBytes(t.activeTransferSpeedBps.round())}/s' : '';
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: const Color(0xFF14141F), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withOpacity(0.5))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(t.activeTransferName ?? 'Transferring...', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12), overflow: TextOverflow.ellipsis),
              ),
              if (speedLabel.isNotEmpty)
                Text(speedLabel, style: TextStyle(color: color, fontWeight: FontWeight.w900, fontSize: 11)),
            ],
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(value: t.activeTransferProgress, color: color, backgroundColor: Colors.white12),
        ],
      ),
    );
  }

  IconData _iconForCat(FileCategory cat) {
    switch (cat) {
      case FileCategory.image:
        return Icons.image_rounded;
      case FileCategory.video:
        return Icons.movie_rounded;
      case FileCategory.audio:
        return Icons.music_note_rounded;
      case FileCategory.archive:
        return Icons.folder_zip_rounded;
      case FileCategory.apk:
        return Icons.android_rounded;
      case FileCategory.textCode:
        return Icons.code_rounded;
      case FileCategory.document:
        return Icons.description_rounded;
      default:
        return Icons.insert_drive_file_rounded;
    }
  }
}

class _RadarPainter extends CustomPainter {
  final double progress;
  final Color color;
  _RadarPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxR = size.width / 2;
    final ringPaint = Paint()
      ..color = color.withOpacity(0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    for (final f in [0.35, 0.68, 1.0]) {
      canvas.drawCircle(center, maxR * f, ringPaint);
    }

    final sweepPaint = Paint()
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: math.pi / 2,
        colors: [color.withOpacity(0.0), color.withOpacity(0.42)],
        transform: GradientRotation(progress * 2 * math.pi),
      ).createShader(Rect.fromCircle(center: center, radius: maxR));

    canvas.drawCircle(center, maxR, sweepPaint);
  }

  @override
  bool shouldRepaint(covariant _RadarPainter oldDelegate) => oldDelegate.progress != progress;
}
