import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/void_models.dart';
import 'native_bridge.dart';

class RadarPeer {
  final String name;
  final String ip;
  final int port;
  DateTime lastSeen;

  RadarPeer({
    required this.name,
    required this.ip,
    required this.port,
    required this.lastSeen,
  });
}

class TransferService extends ChangeNotifier {
  static const int webServerPort = 8080;
  static const int webSharePort = 8090;
  static const int radarDiscoveryPort = 45454;
  static const int radarTransferPort = 45455;

  // View on PC Web Server
  HttpServer? _pcServer;
  bool isPcServerRunning = false;
  String? localIp;
  List<String> _broadcastTargets = ['255.255.255.255'];
  String _pcRootDir = '/storage/emulated/0';

  // Web Share Server (Zero-App Selected Files Sharing)
  HttpServer? _webShareServer;
  bool isWebShareRunning = false;
  List<String> webShareFiles = [];

  // Auto Local-Only Hotspot State
  bool isHotspotActive = false;
  String? hotspotSsid;
  String? hotspotPassword;

  // Radar Phone-to-Phone Transfer
  RawDatagramSocket? _udpSocket;
  Timer? _beaconTimer;
  Timer? _pruneTimer;
  HttpServer? _radarServer;
  bool isRadarReceiving = false;
  bool isRadarScanning = false;
  String deviceName = 'VoidSpace';
  final Map<String, RadarPeer> _peers = {};
  List<RadarPeer> get peers => _peers.values.toList();

  // Live Transfer Progress
  String? activeTransferName;
  double activeTransferProgress = 0.0;
  double activeTransferSpeedBps = 0.0;
  bool isTransferring = false;
  String? lastStatusMessage;
  final List<TransferRecord> sessionReceived = [];

  // History
  List<TransferRecord> history = [];
  SharedPreferences? _prefs;
  bool _disposed = false;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  String get pcServerUrl => localIp != null && localIp!.isNotEmpty ? 'http://$localIp:$webServerPort' : 'http://127.0.0.1:$webServerPort';
  String get webShareUrl => localIp != null && localIp!.isNotEmpty ? 'http://$localIp:$webSharePort' : 'http://127.0.0.1:$webSharePort';

  String get receiverQrPayload => 'VOIDSPACE:${jsonEncode({
        'ssid': hotspotSsid ?? '',
        'pass': hotspotPassword ?? '',
        'ip': (localIp != null && localIp!.isNotEmpty) ? localIp : '192.168.43.1',
        'port': radarTransferPort,
        'name': deviceName,
      })}';

  String get hotspotWifiQrPayload =>
      hotspotSsid != null ? 'WIFI:T:WPA;S:$hotspotSsid;P:${hotspotPassword ?? ""};;' : '';

  Future<Map<String, bool>> checkTransferPrereqs() async {
    final wifi = await NativeBridge.isWifiEnabled();
    final loc = await NativeBridge.isLocationEnabled();
    return {'wifi': wifi, 'location': loc};
  }

  void updateWebShareFiles(List<String> files) {
    webShareFiles = files.where((f) => File(f).existsSync()).toList();
    _safeNotify();
  }

  Future<void> init(String rootDir) async {
    _pcRootDir = rootDir;
    _prefs = await SharedPreferences.getInstance();
    deviceName = _prefs?.getString('void_device_name') ?? 'VoidSpace_${DateTime.now().millisecond}';
    final raw = _prefs?.getString('void_transfer_history');
    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        history = list.map((e) => TransferRecord.fromJson(e as Map<String, dynamic>)).toList();
      } catch (_) {}
    }
    NativeBridge.registerCallbacks(onNsdPeer: _onNsdPeerDiscovered);
    await refreshNetwork();
  }

  void _onNsdPeerDiscovered(String name, String ip, int port) {
    if (ip.isEmpty || ip == localIp) return;
    _peers[ip] = RadarPeer(name: name, ip: ip, port: port, lastSeen: DateTime.now());
    _safeNotify();
  }

  Future<void> refreshNetwork() async {
    if (Platform.isAndroid) {
      final info = await NativeBridge.getNetworkAddresses();
      final ip = info['ip'] as String? ?? '';
      localIp = ip.isNotEmpty ? ip : null;
      final b = (info['broadcasts'] as List?)?.map((e) => e.toString()).toList();
      if (b != null && b.isNotEmpty) _broadcastTargets = b;
    } else {
      localIp = await _detectLocalIpDart();
    }
    _safeNotify();
  }

  Future<void> requestNearbyPermissions() async {
    if (!Platform.isAndroid) return;
    try {
      await Permission.nearbyWifiDevices.request();
      await Permission.locationWhenInUse.request();
    } catch (_) {}
  }

  Future<void> setDeviceName(String name) async {
    if (name.trim().isEmpty) return;
    deviceName = name.trim();
    await _prefs?.setString('void_device_name', deviceName);
    _safeNotify();
  }

  Future<void> _addHistory(TransferRecord rec) async {
    history.insert(0, rec);
    if (history.length > 50) history.removeLast();
    await _prefs?.setString('void_transfer_history', jsonEncode(history.map((e) => e.toJson()).toList()));
    _safeNotify();
  }

  Future<void> clearHistory() async {
    history.clear();
    await _prefs?.remove('void_transfer_history');
    _safeNotify();
  }

  Future<String?> _detectLocalIpDart() async {
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && !addr.address.startsWith('169.254')) return addr.address;
        }
      }
    } catch (_) {}
    return null;
  }

  // ==================== AUTO LOCAL-ONLY HOTSPOT ====================
  Future<bool> startAutoHotspot() async {
    await requestNearbyPermissions();
    final res = await NativeBridge.startLocalHotspot();
    if (res['ok'] == true) {
      isHotspotActive = true;
      hotspotSsid = res['ssid'] as String?;
      hotspotPassword = res['password'] as String?;
      final ip = res['ip'] as String?;
      if (ip != null && ip.isNotEmpty) localIp = ip;
      await refreshNetwork();
      lastStatusMessage = 'Local Hotspot active: $hotspotSsid';
      _safeNotify();
      return true;
    } else {
      lastStatusMessage = (res['error'] as String?) ?? 'Could not start hotspot.';
      _safeNotify();
      return false;
    }
  }

  Future<void> stopAutoHotspot() async {
    await NativeBridge.stopLocalHotspot();
    isHotspotActive = false;
    hotspotSsid = null;
    hotspotPassword = null;
    await refreshNetwork();
    _safeNotify();
  }

  // ==================== WEB SHARE (SELECTED FILES, ZERO APP NEEDED) ====================
  Future<void> startWebShare(List<String> files) async {
    await stopWebShare();
    await refreshNetwork();
    webShareFiles = files.where((f) => File(f).existsSync()).toList();
    if (webShareFiles.isEmpty) return;

    try {
      _webShareServer = await HttpServer.bind(InternetAddress.anyIPv4, webSharePort, shared: true);
      isWebShareRunning = true;
      lastStatusMessage = 'Web Share live at $webShareUrl';
      _safeNotify();

      _webShareServer!.listen((req) async {
        try {
          if (req.uri.path == '/dl') {
            final idx = int.tryParse(req.uri.queryParameters['i'] ?? '') ?? -1;
            if (idx >= 0 && idx < webShareFiles.length) {
              final f = File(webShareFiles[idx]);
              final name = p.basename(f.path);
              req.response.headers.set('Content-Disposition', 'attachment; filename="${Uri.encodeComponent(name)}"');
              req.response.headers.contentType = ContentType.binary;
              req.response.headers.contentLength = await f.length();
              await f.openRead().pipe(req.response);
              await _addHistory(TransferRecord(
                fileName: name,
                sizeBytes: await f.length(),
                isSent: true,
                peerName: 'Web Share Browser',
                savedPath: f.path,
                timestampMs: DateTime.now().millisecondsSinceEpoch,
              ));
              return;
            }
            req.response.statusCode = 404;
            await req.response.close();
            return;
          }

          final rows = StringBuffer();
          for (int i = 0; i < webShareFiles.length; i++) {
            final f = File(webShareFiles[i]);
            final name = const HtmlEscape().convert(p.basename(f.path));
            final sz = formatBytes(f.lengthSync());
            rows.writeln(
              '<div class="item"><div class="meta"><div class="name">$name</div><div class="sz">$sz</div></div><a class="btn" href="/dl?i=$i">Download</a></div>',
            );
          }

          final html = '''
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>Void Space — Web Share</title>
<style>
  body { background:#08080c; color:#f1f5f9; font-family:system-ui,sans-serif; margin:0; padding:22px; }
  .wrap { max-width:640px; margin:0 auto; }
  h1 { color:#e51930; margin:0 0 6px; letter-spacing:2px; font-size:21px; }
  .sub { color:#94a3b8; font-size:13px; margin-bottom:20px; }
  .item { background:#12121a; border:1px solid #242434; border-radius:12px; padding:14px; margin-bottom:10px; display:flex; align-items:center; justify-content:space-between; gap:12px; }
  .name { font-weight:700; font-size:14px; word-break:break-all; }
  .sz { color:#94a3b8; font-size:12px; margin-top:3px; }
  .btn { background:#e51930; color:#fff; padding:9px 16px; border-radius:8px; text-decoration:none; font-weight:700; font-size:13px; white-space:nowrap; }
</style>
</head>
<body>
<div class="wrap">
  <h1>▲ VOID SPACE — WEB SHARE</h1>
  <div class="sub">Shared from ${const HtmlEscape().convert(deviceName)} • ${webShareFiles.length} file(s)</div>
  $rows
</div>
</body>
</html>
''';
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.html
            ..write(html);
          await req.response.close();
        } catch (_) {
          try { await req.response.close(); } catch (_) {}
        }
      });
    } catch (e) {
      isWebShareRunning = false;
      lastStatusMessage = 'Web Share failed: $e';
      _safeNotify();
    }
  }

  Future<void> stopWebShare() async {
    await _webShareServer?.close(force: true);
    _webShareServer = null;
    isWebShareRunning = false;
    _safeNotify();
  }

  // ==================== VIEW ON PC (WI-FI WEB SERVER) ====================
  Future<void> startPcServer(String rootDir) async {
    _pcRootDir = rootDir;
    await refreshNetwork();
    if (_pcServer != null) return;
    try {
      _pcServer = await HttpServer.bind(InternetAddress.anyIPv4, webServerPort, shared: true);
      isPcServerRunning = true;
      lastStatusMessage = 'PC Web Server active at $pcServerUrl';
      _safeNotify();

      _pcServer!.listen((HttpRequest req) async {
        try {
          await _handlePcWebRequest(req);
        } catch (e) {
          try {
            req.response.statusCode = 500;
            req.response.write('Error: $e');
            await req.response.close();
          } catch (_) {}
        }
      });
    } catch (e) {
      lastStatusMessage = 'Failed to start server: $e';
      isPcServerRunning = false;
      _safeNotify();
    }
  }

  Future<void> stopPcServer() async {
    await _pcServer?.close(force: true);
    _pcServer = null;
    isPcServerRunning = false;
    lastStatusMessage = 'PC Web Server stopped.';
    _safeNotify();
  }

  Future<void> _handlePcWebRequest(HttpRequest req) async {
    final uri = req.uri;
    if (req.method == 'POST' && uri.path == '/upload') {
      final rawName = uri.queryParameters['name'] ?? 'upload_${DateTime.now().millisecondsSinceEpoch}.bin';
      final safeName = p.basename(Uri.decodeComponent(rawName));
      final targetDir = uri.queryParameters['dir'] ?? p.join(_pcRootDir, 'Download');
      final destDir = Directory(targetDir);
      if (!destDir.existsSync()) destDir.createSync(recursive: true);
      final outPath = p.join(destDir.path, safeName);
      final sink = File(outPath).openWrite();
      int total = 0;
      await for (final chunk in req) {
        sink.add(chunk);
        total += chunk.length;
      }
      await sink.close();
      await _addHistory(TransferRecord(
        fileName: safeName,
        sizeBytes: total,
        isSent: false,
        peerName: 'PC Browser',
        savedPath: outPath,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
      ));
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'ok': true, 'path': outPath}));
      await req.response.close();
      return;
    }

    if (uri.path == '/download') {
      final filePath = uri.queryParameters['path'];
      if (filePath != null && File(filePath).existsSync()) {
        final file = File(filePath);
        final name = p.basename(filePath);
        req.response.headers.set('Content-Disposition', 'attachment; filename="${Uri.encodeComponent(name)}"');
        req.response.headers.contentType = ContentType.binary;
        req.response.headers.contentLength = await file.length();
        await file.openRead().pipe(req.response);
        await _addHistory(TransferRecord(
          fileName: name,
          sizeBytes: await file.length(),
          isSent: true,
          peerName: 'PC Browser',
          savedPath: filePath,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
        ));
        return;
      }
      req.response.statusCode = 404;
      req.response.write('File not found');
      await req.response.close();
      return;
    }

    final curDirPath = uri.queryParameters['dir'] ?? _pcRootDir;
    final dir = Directory(curDirPath);
    final entries = <FileSystemEntity>[];
    if (dir.existsSync()) {
      try {
        entries.addAll(dir.listSync(followLinks: false));
      } catch (_) {}
    }
    entries.sort((a, b) {
      final ad = a is Directory;
      final bd = b is Directory;
      if (ad != bd) return ad ? -1 : 1;
      return p.basename(a.path).toLowerCase().compareTo(p.basename(b.path).toLowerCase());
    });

    final rows = StringBuffer();
    if (curDirPath != _pcRootDir) {
      final parent = p.dirname(curDirPath);
      rows.writeln('<tr><td><a class="dir" href="/?dir=${Uri.encodeComponent(parent)}">⬆ .. (Parent Folder)</a></td><td>Folder</td><td></td></tr>');
    }
    for (final e in entries) {
      final name = p.basename(e.path);
      if (name.startsWith('.')) continue;
      final escName = const HtmlEscape().convert(name);
      if (e is Directory) {
        rows.writeln('<tr><td><a class="dir" href="/?dir=${Uri.encodeComponent(e.path)}">📁 $escName</a></td><td>Folder</td><td></td></tr>');
      } else {
        int sz = 0;
        try { sz = (e as File).lengthSync(); } catch (_) {}
        rows.writeln('<tr><td>📄 $escName</td><td>${formatBytes(sz)}</td><td><a class="btn" href="/download?path=${Uri.encodeComponent(e.path)}">Download</a></td></tr>');
      }
    }

    final html = '''
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>Void Space — View on PC</title>
<style>
  body { background:#08080c; color:#f1f5f9; font-family:system-ui,sans-serif; margin:0; padding:24px; }
  .wrap { max-width:920px; margin:0 auto; }
  h1 { color:#e51930; margin:0 0 6px; letter-spacing:2px; font-size:22px; }
  .path { color:#94a3b8; font-size:13px; margin-bottom:18px; word-break:break-all; }
  .upload-box { background:#12121a; border:1.5px dashed #e51930; border-radius:12px; padding:18px; margin-bottom:20px; display:flex; gap:12px; align-items:center; flex-wrap:wrap; }
  input[type=file] { color:#e2e8f0; }
  button, .btn { background:#e51930; color:#fff; border:none; padding:8px 14px; border-radius:8px; cursor:pointer; text-decoration:none; font-weight:700; font-size:13px; }
  table { width:100%; border-collapse:collapse; background:#101017; border-radius:12px; overflow:hidden; }
  th, td { text-align:left; padding:11px 14px; border-bottom:1px solid #1e1e2a; font-size:14px; }
  th { color:#94a3b8; font-size:12px; text-transform:uppercase; }
  a.dir { color:#ff4d63; text-decoration:none; font-weight:600; }
  #status { color:#22c55e; font-size:13px; font-weight:600; }
</style>
</head>
<body>
<div class="wrap">
  <h1>▲ VOID SPACE — VIEW ON PC</h1>
  <div class="path">${const HtmlEscape().convert(curDirPath)}</div>
  <div class="upload-box">
    <input id="fileInput" type="file" multiple />
    <button onclick="uploadFiles()">Upload to This Folder</button>
    <span id="status"></span>
  </div>
  <table>
    <thead><tr><th>Name</th><th>Size</th><th>Action</th></tr></thead>
    <tbody>$rows</tbody>
  </table>
</div>
<script>
async function uploadFiles() {
  const input = document.getElementById('fileInput');
  const st = document.getElementById('status');
  if (!input.files.length) { st.textContent = 'Select a file first.'; return; }
  const dir = ${jsonEncode(curDirPath)};
  for (let i = 0; i < input.files.length; i++) {
    const f = input.files[i];
    st.textContent = 'Uploading ' + f.name + '...';
    await fetch('/upload?dir=' + encodeURIComponent(dir) + '&name=' + encodeURIComponent(f.name), { method: 'POST', body: f });
  }
  st.textContent = 'Done! Refreshing...';
  setTimeout(() => location.reload(), 500);
}
</script>
</body>
</html>
''';
    req.response
      ..statusCode = 200
      ..headers.contentType = ContentType.html
      ..write(html);
    await req.response.close();
  }

  // ==================== PHONE-TO-PHONE RADAR (MULTICASTLOCK + NSD + SUBNET) ====================
  Future<void> startRadarReceive(String saveDir) async {
    await stopRadar();
    await requestNearbyPermissions();
    await NativeBridge.acquireMulticastLock();
    await refreshNetwork();
    sessionReceived.clear();
    isRadarReceiving = true;
    lastStatusMessage = 'Waiting for files as "$deviceName"...';
    _safeNotify();

    try {
      _radarServer = await HttpServer.bind(InternetAddress.anyIPv4, radarTransferPort, shared: true);
      _radarServer!.listen((req) async {
        if (req.method == 'POST' && req.uri.path == '/radar_push') {
          final rawName = req.uri.queryParameters['name'] ?? 'received_${DateTime.now().millisecondsSinceEpoch}.bin';
          final peer = req.uri.queryParameters['from'] ?? 'Nearby Device';
          final safeName = p.basename(Uri.decodeComponent(rawName));
          final dir = Directory(saveDir);
          if (!dir.existsSync()) dir.createSync(recursive: true);
          final outPath = p.join(dir.path, safeName);

          isTransferring = true;
          activeTransferName = safeName;
          activeTransferProgress = 0.0;
          _safeNotify();

          final expected = req.contentLength;
          int received = 0;
          final sw = Stopwatch()..start();
          final sink = File(outPath).openWrite();
          await for (final chunk in req) {
            sink.add(chunk);
            received += chunk.length;
            final sec = sw.elapsedMilliseconds / 1000.0;
            if (sec > 0.15) activeTransferSpeedBps = received / sec;
            if (expected > 0) {
              activeTransferProgress = (received / expected).clamp(0.0, 1.0);
              _safeNotify();
            }
          }
          sw.stop();
          await sink.close();

          isTransferring = false;
          activeTransferProgress = 1.0;
          lastStatusMessage = 'Received "$safeName" from $peer';
          final rec = TransferRecord(
            fileName: safeName,
            sizeBytes: received,
            isSent: false,
            peerName: peer,
            savedPath: outPath,
            timestampMs: DateTime.now().millisecondsSinceEpoch,
          );
          sessionReceived.insert(0, rec);
          await _addHistory(rec);
          req.response
            ..statusCode = 200
            ..write('OK');
          await req.response.close();
        } else {
          req.response.statusCode = 404;
          await req.response.close();
        }
      });

      // 1. Register via native Android NsdManager (mDNS)
      await NativeBridge.nsdRegister(deviceName, radarTransferPort);

      // 2. Broadcast UDP beacons to ALL active subnet broadcast targets
      _udpSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _udpSocket!.broadcastEnabled = true;
      _beaconTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
        final payload = utf8.encode(jsonEncode({
          'app': 'void_space',
          'name': deviceName,
          'ip': localIp ?? '',
          'port': radarTransferPort,
        }));
        for (final target in _broadcastTargets) {
          try {
            _udpSocket?.send(payload, InternetAddress(target), radarDiscoveryPort);
          } catch (_) {}
        }
      });
    } catch (e) {
      lastStatusMessage = 'Radar Receive error: $e';
      isRadarReceiving = false;
      _safeNotify();
    }
  }

  Future<void> startRadarScan() async {
    await stopRadar();
    await requestNearbyPermissions();
    await NativeBridge.acquireMulticastLock();
    await refreshNetwork();
    isRadarScanning = true;
    _peers.clear();
    lastStatusMessage = 'Scanning for Void Space receivers...';
    _safeNotify();

    try {
      // 1. Native Android NsdManager discovery
      await NativeBridge.nsdDiscover();

      // 2. UDP listener with MulticastLock held
      _udpSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, radarDiscoveryPort, reuseAddress: true);
      _udpSocket!.broadcastEnabled = true;
      _udpSocket!.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = _udpSocket?.receive();
          if (dg == null) return;
          try {
            final map = jsonDecode(utf8.decode(dg.data)) as Map<String, dynamic>;
            if (map['app'] != 'void_space') return;
            final peerIp = dg.address.address;
            if (peerIp == localIp) return;
            final name = map['name'] as String? ?? 'Void Space Device';
            final port = (map['port'] as num?)?.toInt() ?? radarTransferPort;
            _peers[peerIp] = RadarPeer(name: name, ip: peerIp, port: port, lastSeen: DateTime.now());
            _safeNotify();
          } catch (_) {}
        }
      });

      _pruneTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        final now = DateTime.now();
        _peers.removeWhere((_, peer) => now.difference(peer.lastSeen).inSeconds > 10);
        _safeNotify();
      });
    } catch (e) {
      lastStatusMessage = 'Radar Scan error: $e';
      isRadarScanning = false;
      _safeNotify();
    }
  }

  Future<bool> sendFilesToPeer(RadarPeer peer, List<String> filePaths) async {
    return sendFilesToIp(peer.ip, peer.port, peer.name, filePaths);
  }

  Future<bool> sendFilesToIp(String ip, int port, String peerName, List<String> filePaths) async {
    if (filePaths.isEmpty || ip.trim().isEmpty) return false;
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      for (final filePath in filePaths) {
        final file = File(filePath);
        if (!file.existsSync()) continue;
        final name = p.basename(filePath);
        final totalLen = await file.length();

        isTransferring = true;
        activeTransferName = name;
        activeTransferProgress = 0.0;
        _safeNotify();

        final uri = Uri.parse(
          'http://${ip.trim()}:$port/radar_push?name=${Uri.encodeComponent(name)}&from=${Uri.encodeComponent(deviceName)}',
        );
        final req = await client.postUrl(uri);
        req.contentLength = totalLen;
        int sent = 0;
        final sw = Stopwatch()..start();
        await for (final chunk in file.openRead()) {
          req.add(chunk);
          sent += chunk.length;
          final sec = sw.elapsedMilliseconds / 1000.0;
          if (sec > 0.15) activeTransferSpeedBps = sent / sec;
          if (totalLen > 0) {
            activeTransferProgress = (sent / totalLen).clamp(0.0, 1.0);
            _safeNotify();
          }
        }
        sw.stop();
        final resp = await req.close();
        await resp.drain();

        await _addHistory(TransferRecord(
          fileName: name,
          sizeBytes: totalLen,
          isSent: true,
          peerName: peerName,
          savedPath: filePath,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
        ));
      }
      isTransferring = false;
      lastStatusMessage = 'Sent ${filePaths.length} file(s) to $peerName!';
      _safeNotify();
      return true;
    } catch (e) {
      isTransferring = false;
      lastStatusMessage = 'Transfer failed: $e';
      _safeNotify();
      return false;
    } finally {
      client.close();
    }
  }

  Future<void> stopRadar() async {
    _beaconTimer?.cancel();
    _beaconTimer = null;
    _pruneTimer?.cancel();
    _pruneTimer = null;
    _udpSocket?.close();
    _udpSocket = null;
    await _radarServer?.close(force: true);
    _radarServer = null;
    await NativeBridge.nsdStop();
    await NativeBridge.releaseMulticastLock();
    isRadarReceiving = false;
    isRadarScanning = false;
    _safeNotify();
  }

  Future<bool> sendViaQrPayload(String qrText, List<String> filePaths) async {
    if (filePaths.isEmpty) return false;
    if (!qrText.startsWith('VOIDSPACE:')) {
      lastStatusMessage = 'Not a valid Void Space QR code.';
      _safeNotify();
      return false;
    }
    try {
      final map = jsonDecode(qrText.substring('VOIDSPACE:'.length)) as Map<String, dynamic>;
      final ssid = (map['ssid'] as String?) ?? '';
      final pass = (map['pass'] as String?) ?? '';
      final ip = (map['ip'] as String?) ?? '192.168.43.1';
      final port = (map['port'] as num?)?.toInt() ?? radarTransferPort;
      final name = (map['name'] as String?) ?? 'Void Space Receiver';

      if (ssid.isNotEmpty) {
        lastStatusMessage = 'Connecting to $ssid...';
        _safeNotify();
        final conn = await NativeBridge.connectToHotspot(ssid, pass);
        if (conn['ok'] != true) {
          lastStatusMessage = (conn['error'] as String?) ?? 'Could not join $ssid';
          _safeNotify();
          return false;
        }
        await Future.delayed(const Duration(milliseconds: 900));
      }
      final ok = await sendFilesToIp(ip, port, name, filePaths);
      return ok;
    } catch (e) {
      lastStatusMessage = 'QR connect failed: $e';
      _safeNotify();
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    stopPcServer();
    stopWebShare();
    stopRadar();
    stopAutoHotspot();
    NativeBridge.disconnectHotspotNetwork();
    super.dispose();
  }
}
