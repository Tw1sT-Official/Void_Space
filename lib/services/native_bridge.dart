import 'dart:io';
import 'package:flutter/services.dart';

class StorageSpaceInfo {
  final int totalBytes;
  final int freeBytes;
  final int usedBytes;

  const StorageSpaceInfo({
    required this.totalBytes,
    required this.freeBytes,
    required this.usedBytes,
  });

  double get usedRatio => totalBytes > 0 ? (usedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;
}

class NativeBridge {
  static const MethodChannel _channel = MethodChannel('com.tw1st.void_space/native');
  static const EventChannel _fftChannel = EventChannel('com.tw1st.void_space/fft');
  static void Function(String target)? _onLaunchTarget;
  static void Function(bool inPip)? _onPipChanged;
  static void Function(String name, String ip, int port)? _onNsdPeer;
  static bool _handlerRegistered = false;

  static Stream<List<double>> get fftStream => _fftChannel.receiveBroadcastStream().map((event) {
        if (event is List) {
          return event.map((e) => (e as num).toDouble().clamp(0.04, 1.0)).toList();
        }
        return List<double>.filled(32, 0.04);
      });

  static void registerCallbacks({
    void Function(String target)? onLaunchTarget,
    void Function(bool inPip)? onPipChanged,
    void Function(String name, String ip, int port)? onNsdPeer,
  }) {
    if (onLaunchTarget != null) _onLaunchTarget = onLaunchTarget;
    if (onPipChanged != null) _onPipChanged = onPipChanged;
    if (onNsdPeer != null) _onNsdPeer = onNsdPeer;
    if (!_handlerRegistered) {
      _handlerRegistered = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onLaunchTarget' && call.arguments is String) {
          _onLaunchTarget?.call(call.arguments as String);
        } else if (call.method == 'onPipChanged' && call.arguments is bool) {
          _onPipChanged?.call(call.arguments as bool);
        } else if (call.method == 'onNsdPeer' && call.arguments is Map) {
          final m = call.arguments as Map;
          _onNsdPeer?.call(
            (m['name'] as String?) ?? 'VoidSpace',
            (m['ip'] as String?) ?? '',
            (m['port'] as num?)?.toInt() ?? 45455,
          );
        }
      });
    }
  }

  static Future<String?> getLaunchTarget() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('getLaunchTarget');
    } catch (_) {
      return null;
    }
  }

  static Future<bool> openWith(String filePath, {bool chooser = true}) async {
    if (!Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>('openWith', {'path': filePath, 'chooser': chooser})) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> shareFile(String filePath) async {
    return shareFiles([filePath]);
  }

  static Future<bool> shareFiles(List<String> paths) async {
    if (!Platform.isAndroid || paths.isEmpty) return false;
    try {
      return (await _channel.invokeMethod<bool>('shareFiles', {'paths': paths})) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> shareAppApk() async {
    if (!Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>('shareAppApk')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> acquireMulticastLock() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('acquireMulticastLock'); } catch (_) {}
  }

  static Future<void> releaseMulticastLock() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('releaseMulticastLock'); } catch (_) {}
  }

  static Future<Map<String, dynamic>> getNetworkAddresses() async {
    if (!Platform.isAndroid) return {'ip': '', 'broadcasts': ['255.255.255.255']};
    try {
      return (await _channel.invokeMapMethod<String, dynamic>('getNetworkAddresses')) ?? {'ip': '', 'broadcasts': ['255.255.255.255']};
    } catch (_) {
      return {'ip': '', 'broadcasts': ['255.255.255.255']};
    }
  }

  static Future<void> openWifiPanel() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('openWifiPanel'); } catch (_) {}
  }

  static Future<Map<String, dynamic>> startLocalHotspot() async {
    if (!Platform.isAndroid) return {'ok': false, 'error': 'Android only'};
    try {
      return (await _channel.invokeMapMethod<String, dynamic>('startLocalHotspot')) ?? {'ok': false};
    } catch (e) {
      return {'ok': false, 'error': '$e'};
    }
  }

  static Future<void> stopLocalHotspot() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('stopLocalHotspot'); } catch (_) {}
  }

  static Future<void> nsdRegister(String name, int port) async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('nsdRegister', {'name': name, 'port': port}); } catch (_) {}
  }

  static Future<void> nsdDiscover() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('nsdDiscover'); } catch (_) {}
  }

  static Future<void> nsdStop() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('nsdStop'); } catch (_) {}
  }

  static Future<bool> isWifiEnabled() async {
    if (!Platform.isAndroid) return true;
    try {
      return (await _channel.invokeMethod<bool>('isWifiEnabled')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isLocationEnabled() async {
    if (!Platform.isAndroid) return true;
    try {
      return (await _channel.invokeMethod<bool>('isLocationEnabled')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openLocationSettings() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('openLocationSettings'); } catch (_) {}
  }

  static Future<void> openAppSettings() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('openAppSettings'); } catch (_) {}
  }

  static Future<Map<String, dynamic>> connectToHotspot(String ssid, String password) async {
    if (!Platform.isAndroid) return {'ok': false, 'error': 'Android only'};
    try {
      return (await _channel.invokeMapMethod<String, dynamic>('connectToHotspot', {
        'ssid': ssid,
        'password': password,
      })) ?? {'ok': false};
    } catch (e) {
      return {'ok': false, 'error': '$e'};
    }
  }

  static Future<void> disconnectHotspotNetwork() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('disconnectHotspotNetwork'); } catch (_) {}
  }

  static Future<String?> scanQrCode() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('scanQrCode');
    } catch (_) {
      return null;
    }
  }

  static Future<StorageSpaceInfo> getStorageInfo([String? path]) async {
    if (!Platform.isAndroid) return const StorageSpaceInfo(totalBytes: 0, freeBytes: 0, usedBytes: 0);
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>('getStorageInfo', {
        if (path != null) 'path': path,
      });
      if (map == null) return const StorageSpaceInfo(totalBytes: 0, freeBytes: 0, usedBytes: 0);
      return StorageSpaceInfo(
        totalBytes: (map['total'] as num?)?.toInt() ?? 0,
        freeBytes: (map['free'] as num?)?.toInt() ?? 0,
        usedBytes: (map['used'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return const StorageSpaceInfo(totalBytes: 0, freeBytes: 0, usedBytes: 0);
    }
  }

  static Future<List<String>> getExternalRoots() async {
    if (!Platform.isAndroid) return [Directory.current.path];
    try {
      final list = await _channel.invokeListMethod<String>('getExternalRoots');
      if (list != null && list.isNotEmpty) return list;
    } catch (_) {}
    return ['/storage/emulated/0'];
  }

  static Future<double> getBrightness() async {
    if (!Platform.isAndroid) return 0.5;
    try {
      return (await _channel.invokeMethod<double>('getBrightness')) ?? 0.5;
    } catch (_) {
      return 0.5;
    }
  }

  static Future<void> setBrightness(double value) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('setBrightness', {'value': value.clamp(0.01, 1.0)});
    } catch (_) {}
  }

  static Future<void> resetBrightness() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('resetBrightness');
    } catch (_) {}
  }

  static Future<double> getVolume() async {
    if (!Platform.isAndroid) return 0.5;
    try {
      return (await _channel.invokeMethod<double>('getVolume')) ?? 0.5;
    } catch (_) {
      return 0.5;
    }
  }

  static Future<void> setVolume(double value) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('setVolume', {'value': value.clamp(0.0, 1.0)});
    } catch (_) {}
  }

  static Future<void> setVideoPlayingState(bool playing) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('setVideoPlayingState', {'playing': playing});
    } catch (_) {}
  }

  static Future<void> setKeepScreenOn(bool on) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('setKeepScreenOn', {'on': on});
    } catch (_) {}
  }

  static Future<void> playIntroAudio() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('playIntroAudio');
    } catch (_) {}
  }

  static Future<void> stopIntroAudio() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('stopIntroAudio');
    } catch (_) {}
  }

  static Future<bool> setVideoAudioBoost(int boostPercent) async {
    if (!Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>('setVideoAudioBoost', {'boostPercent': boostPercent.clamp(100, 200)})) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> pinHomeShortcut(String target, String label) async {
    if (!Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>('pinHomeShortcut', {'target': target, 'label': label})) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, dynamic>> audioGetEq() async {
    if (!Platform.isAndroid) return {};
    try {
      return (await _channel.invokeMapMethod<String, dynamic>('audioGetEq')) ?? {};
    } catch (_) {
      return {};
    }
  }

  static Future<void> audioSetEq({
    required bool enabled,
    required String preset,
    required List<int> bands,
    required int bassBoost,
    required int virtualizer,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('audioSetEq', {
        'enabled': enabled,
        'preset': preset,
        'bands': bands,
        'bassBoost': bassBoost,
        'virtualizer': virtualizer,
      });
    } catch (_) {}
  }

  static Future<bool> enterPip() async {
    if (!Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>('enterPip')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> canAuthenticateDevice() async {
    if (!Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>('canAuthenticateDevice')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, bool>> getAvailableLockTypes() async {
    if (!Platform.isAndroid) return {'biometric': false, 'credential': false};
    try {
      final m = await _channel.invokeMapMethod<String, dynamic>('getAvailableLockTypes');
      return {
        'biometric': (m?['biometric'] as bool?) ?? false,
        'credential': (m?['credential'] as bool?) ?? false,
      };
    } catch (_) {
      return {'biometric': false, 'credential': false};
    }
  }

  static Future<bool> authenticateDevice({
    String title = 'Unlock Void Space',
    String subtitle = 'Use your phone fingerprint, face, PIN, or pattern',
    String lockType = 'any',
  }) async {
    if (!Platform.isAndroid) return true;
    try {
      return (await _channel.invokeMethod<bool>('authenticateDevice', {
        'title': title,
        'subtitle': subtitle,
        'lockType': lockType,
      })) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<List<Map<String, dynamic>>> queryMediaVideos() async {
    if (!Platform.isAndroid) return [];
    try {
      final list = await _channel.invokeListMethod<dynamic>('queryMediaVideos');
      return (list ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<List<Map<String, dynamic>>> queryMediaAudio() async {
    if (!Platform.isAndroid) return [];
    try {
      final list = await _channel.invokeListMethod<dynamic>('queryMediaAudio');
      return (list ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<String?> getApkIcon(String apkPath) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('getApkIcon', {'path': apkPath});
    } catch (_) {
      return null;
    }
  }

  static Future<String?> getVideoThumbnail(String videoPath) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('getVideoThumbnail', {'path': videoPath});
    } catch (_) {
      return null;
    }
  }

  // --- Background Audio Service (Void Sound) ---
  static Future<void> audioPlay(List<String> playlist, int index, {int seekMs = 0}) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('audioPlay', {'playlist': playlist, 'index': index, 'seekMs': seekMs});
    } catch (_) {}
  }

  static Future<void> audioToggle() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('audioToggle'); } catch (_) {}
  }

  static Future<void> audioNext() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('audioNext'); } catch (_) {}
  }

  static Future<void> audioPrev() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('audioPrev'); } catch (_) {}
  }

  static Future<void> audioSeek(int seekMs) async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('audioSeek', {'seekMs': seekMs}); } catch (_) {}
  }

  static Future<void> audioStop() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('audioStop'); } catch (_) {}
  }

  static Future<void> audioSetModes({bool loop = false, int? loopMode, required bool shuffle}) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('audioSetModes', {
        'loop': loop || (loopMode ?? 0) > 0,
        'loopMode': loopMode ?? (loop ? 2 : 0),
        'shuffle': shuffle,
      });
    } catch (_) {}
  }

  static Future<String?> audioGetEmbeddedArt(String path) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('audioGetEmbeddedArt', {'path': path});
    } catch (_) {
      return null;
    }
  }

  static Future<void> audioAddToQueue(String path, {bool playNext = false}) async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('audioAddToQueue', {'path': path, 'playNext': playNext}); } catch (_) {}
  }

  static Future<List<String>> audioGetQueue() async {
    if (!Platform.isAndroid) return [];
    try {
      return (await _channel.invokeListMethod<String>('audioGetQueue')) ?? [];
    } catch (_) {
      return [];
    }
  }

  static Future<void> audioRemoveFromQueue(int index) async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('audioRemoveFromQueue', {'index': index}); } catch (_) {}
  }

  static Future<void> audioClearQueue() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('audioClearQueue'); } catch (_) {}
  }

  static Future<Map<String, dynamic>> audioStatus() async {
    if (!Platform.isAndroid) return {};
    try {
      return (await _channel.invokeMapMethod<String, dynamic>('audioStatus')) ?? {};
    } catch (_) {
      return {};
    }
  }

  // --- PDF & TTS Engine (Void Reader) ---
  static Future<int> pdfOpen(String path) async {
    if (!Platform.isAndroid) return 0;
    return (await _channel.invokeMethod<int>('pdfOpen', {'path': path})) ?? 0;
  }

  static Future<Uint8List?> pdfRenderPage(int page, {String theme = 'dark'}) async {
    if (!Platform.isAndroid) return null;
    return await _channel.invokeMethod<Uint8List>('pdfRenderPage', {'page': page, 'theme': theme});
  }

  static Future<String> pdfExtractText(int page) async {
    if (!Platform.isAndroid) return '';
    return (await _channel.invokeMethod<String>('pdfExtractText', {'page': page})) ?? '';
  }

  static Future<void> pdfClose() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('pdfClose'); } catch (_) {}
  }

  static Future<bool> ttsSpeak(String text, {double rate = 1.0}) async {
    if (!Platform.isAndroid) return false;
    return (await _channel.invokeMethod<bool>('ttsSpeak', {'text': text, 'rate': rate})) ?? false;
  }

  static Future<void> ttsStop() async {
    if (!Platform.isAndroid) return;
    try { await _channel.invokeMethod('ttsStop'); } catch (_) {}
  }
}
