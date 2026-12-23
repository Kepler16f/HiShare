import 'dart:convert';
import 'dart:io';
import 'dart:ffi' show Abi;

import 'package:flutter/services.dart';

class DeviceInfo {
  final String deviceName;
  final String dataDir;
  final String recvDir;
  final String publicDirLabel;
  final bool hasCustomSaveDir;
  final int tcpPort;
  final int udpPort;
  final bool campusMode;
  final String themeMode;
  final String liquidGlassMode;
  final String savedDevicesJson;
  final int tzOffsetSecs;
  final String versionName;
  final bool autoCheckUpdate;
  final bool showReceiveLocation;
  final bool autostart;
  final bool minimizeToTray;

  const DeviceInfo({
    required this.deviceName,
    required this.dataDir,
    required this.recvDir,
    required this.publicDirLabel,
    required this.hasCustomSaveDir,
    required this.tcpPort,
    required this.udpPort,
    required this.campusMode,
    required this.themeMode,
    required this.liquidGlassMode,
    required this.savedDevicesJson,
    required this.tzOffsetSecs,
    required this.versionName,
    required this.autoCheckUpdate,
    this.showReceiveLocation = true,
    this.autostart = false,
    this.minimizeToTray = true,
  });
}

class SharedFileImport {
  final List<String> paths;
  final int failedCount;
  final bool importing;
  final String errorDetail;

  const SharedFileImport(
    this.paths, {
    this.failedCount = 0,
    this.importing = false,
    this.errorDetail = '',
  });

  factory SharedFileImport.fromPlatformValue(Object? value) {
    final rawPaths = value is Map ? value['paths'] : value;
    final paths = rawPaths is List
        ? rawPaths.whereType<String>().where((path) => path.isNotEmpty).toList()
        : const <String>[];
    final failed = value is Map ? value['failedCount'] : null;
    final rawDetail = value is Map ? value['errorDetail'] : null;
    return SharedFileImport(
      paths,
      failedCount: failed is int && failed > 0 ? failed : 0,
      importing: value is Map && value['importing'] == true,
      errorDetail: rawDetail is String ? rawDetail.trim() : '',
    );
  }
}

class ReceiveExport {
  final String label;
  final String? folderUri;

  const ReceiveExport(this.label, [this.folderUri]);

  static ReceiveExport? fromPlatformValue(Object? value) {
    if (value is! Map || value['label'] is! String) return null;
    final folder = value['folderUri'];
    return ReceiveExport(
      value['label'] as String,
      folder is String ? folder : null,
    );
  }
}

class UpdateCheckResult {
  final bool ok;
  final bool hasUpdate;
  final String latestVersion;
  final String tagName;
  final String notes;
  final String htmlUrl;
  final String publishedAt;
  final String apkUrl;
  final String apkName;
  final int apkSize;
  final String message;

  const UpdateCheckResult({
    required this.ok,
    required this.hasUpdate,
    required this.latestVersion,
    required this.tagName,
    required this.notes,
    required this.htmlUrl,
    this.publishedAt = '',
    required this.apkUrl,
    required this.apkName,
    required this.apkSize,
    required this.message,
  });

  factory UpdateCheckResult.fromMap(Map<String, dynamic> m) {
    return UpdateCheckResult(
      ok: m['ok'] == true,
      hasUpdate: m['hasUpdate'] == true,
      latestVersion: (m['latestVersion'] ?? '').toString(),
      tagName: (m['tagName'] ?? '').toString(),
      notes: (m['notes'] ?? '').toString(),
      htmlUrl: (m['htmlUrl'] ?? '').toString(),
      publishedAt: (m['publishedAt'] ?? '').toString(),
      apkUrl: (m['apkUrl'] ?? '').toString(),
      apkName: (m['apkName'] ?? '').toString(),
      apkSize: (m['apkSize'] as num?)?.toInt() ?? 0,
      message: (m['message'] ?? '').toString(),
    );
  }
}

class NativeBridge {
  static const _channel = MethodChannel('com.hashare.app/native');
  static const String _desktopFallbackVersion = '0.2.1';

  static Map<String, dynamic>? _winPrefsCache;

  static void setHandlers({
    required void Function(SharedFileImport imported) onSharedFiles,
    required void Function(String status, String detail) onUpdateDownloadEvent,
    void Function(int id, bool enabled)? onServiceRequested,
    void Function()? onLanChanged,
    void Function(int id, bool accept)? onConfirmationResponse,
    void Function()? onRequestExit,
  }) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedFiles') {
        onSharedFiles(SharedFileImport.fromPlatformValue(call.arguments));
      } else if (call.method == 'onUpdateDownloadEvent') {
        final raw = call.arguments;
        if (raw is Map) {
          final status = (raw['status'] ?? '').toString();
          final detail = (raw['path'] ?? raw['message'] ?? '').toString();
          onUpdateDownloadEvent(status, detail);
        }
      } else if (call.method == 'onServiceRequested') {
        final raw = call.arguments;
        if (raw is Map && raw['id'] is int) {
          onServiceRequested?.call(raw['id'] as int, raw['enabled'] == true);
        }
      } else if (call.method == 'onLanChanged') {
        onLanChanged?.call();
      } else if (call.method == 'onConfirmationResponse') {
        final raw = call.arguments;
        if (raw is Map && raw['id'] is int && raw['accept'] is bool) {
          onConfirmationResponse?.call(raw['id'] as int, raw['accept'] as bool);
        }
      } else if (call.method == 'onRequestExit') {
        onRequestExit?.call();
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Windows 桌面端本地持久化辅助（%LOCALAPPDATA%\hAshare\prefs.json）
  // ---------------------------------------------------------------------------

  static bool get _desktop => Platform.isWindows || Platform.isLinux;

  static String _winDataDir() {
    if (Platform.isLinux) {
      final base =
          Platform.environment['XDG_DATA_HOME'] ??
          '${Platform.environment["HOME"]}/.local/share';
      return (Directory('$base/hashare')..createSync(recursive: true)).path;
    }
    final base =
        Platform.environment['LOCALAPPDATA'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
    final dir = Directory('$base\\hAshare');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir.path;
  }

  static String _winDefaultRecvDir() {
    if (Platform.isLinux) {
      final path = '${Platform.environment["HOME"]}/Downloads/hAshare';
      return (Directory(path)..createSync(recursive: true)).path;
    }
    final profile =
        Platform.environment['USERPROFILE'] ?? Directory.current.path;
    final dir = Directory('$profile\\Downloads\\hAshare');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir.path;
  }

  static File _winPrefsFile() => File('${_winDataDir()}/prefs.json');

  static Map<String, dynamic> _loadWinPrefs() {
    if (_winPrefsCache != null) return _winPrefsCache!;
    final file = _winPrefsFile();
    if (file.existsSync()) {
      try {
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is Map<String, dynamic>) {
          _winPrefsCache = decoded;
          return _winPrefsCache!;
        }
      } catch (_) {}
    }

    if (Platform.isLinux) return _winPrefsCache = <String, dynamic>{};
    // 首次运行 hAshare 桌面端时，尝试温和迁移旧版 HiShare 的跨网段开关与已保存目标设备
    final migrated = <String, dynamic>{};
    try {
      final oldDir = '${Platform.environment['LOCALAPPDATA'] ?? ''}\\HiShare';
      final oldCfg = File('$oldDir\\config.json');
      if (oldCfg.existsSync()) {
        final map = jsonDecode(oldCfg.readAsStringSync());
        if (map is Map && map['campus_mode'] == true) {
          migrated['campusMode'] = true;
        }
      }
      final oldTargets = File('$oldDir\\targets.json');
      if (oldTargets.existsSync()) {
        final map = jsonDecode(oldTargets.readAsStringSync());
        final targets = map is Map ? map['targets'] : null;
        if (targets is List && targets.isNotEmpty) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          final list = <Map<String, dynamic>>[];
          for (final t in targets) {
            if (t is Map) {
              final host = (t['host'] ?? '').toString().trim();
              if (host.isEmpty) continue;
              list.add({
                'id': (t['id'] ?? '').toString(),
                'name': (t['name'] ?? host).toString(),
                'host': host,
                'port': 5684,
                'kind': 'unknown',
                'customName': false,
                'savedAtMs': nowMs,
              });
            }
          }
          if (list.isNotEmpty) {
            migrated['savedDevicesJson'] = jsonEncode(list);
          }
        }
      }
      final oldIdentity = File('$oldDir\\Huawei\\identity.pem');
      final newIdentity = File('${_winDataDir()}\\Huawei\\identity.pem');
      if (oldIdentity.existsSync() && !newIdentity.existsSync()) {
        newIdentity.parent.createSync(recursive: true);
        oldIdentity.copySync(newIdentity.path);
      }
    } catch (_) {}

    _winPrefsCache = migrated;
    _saveWinPrefs();
    return _winPrefsCache!;
  }

  static void _saveWinPrefs() {
    if (!_desktop) return;
    try {
      final file = _winPrefsFile();
      final jsonText = const JsonEncoder.withIndent('  ')
          .convert(_winPrefsCache ?? <String, dynamic>{});
      file.writeAsStringSync(jsonText);
    } catch (_) {}
  }

  static void _putWinPref(String key, dynamic value) {
    final prefs = _loadWinPrefs();
    if (value == null) {
      prefs.remove(key);
    } else {
      prefs[key] = value;
    }
    _saveWinPrefs();
  }

  // ---------------------------------------------------------------------------
  // 跨平台统一桥接方法
  // ---------------------------------------------------------------------------

  static Future<DeviceInfo> getDeviceInfo() async {
    if (_desktop) {
      final prefs = _loadWinPrefs();
      final dataDir = _winDataDir();
      final customSave = (prefs['customSaveDir'] ?? '').toString().trim();
      final hasCustom = customSave.isNotEmpty;
      final recvDir = hasCustom ? customSave : _winDefaultRecvDir();
      try {
        final d = Directory(recvDir);
        if (!d.existsSync()) d.createSync(recursive: true);
      } catch (_) {}
      final savedName = (prefs['customDeviceName'] ?? '').toString().trim();
      final hostName = Platform.isLinux
          ? Platform.localHostname
          : (Platform.environment['COMPUTERNAME'] ?? '').trim();
      final deviceName = savedName.isNotEmpty
          ? savedName
          : (hostName.isNotEmpty ? hostName : 'hAshare Windows');
      final autostart = await getAutostart();
      final minimizeToTray = prefs['minimizeToTray'] != false;
      try {
        await _channel.invokeMethod('setRecvDirPath', {'path': recvDir});
        await _channel.invokeMethod('setMinimizeToTray', {
          'enabled': minimizeToTray,
        });
      } catch (_) {}
      return DeviceInfo(
        deviceName: deviceName,
        dataDir: dataDir,
        recvDir: recvDir,
        publicDirLabel: recvDir,
        hasCustomSaveDir: hasCustom,
        tcpPort: (prefs['tcpPort'] as num?)?.toInt() ?? 5684,
        udpPort: (prefs['udpPort'] as num?)?.toInt() ?? 5684,
        campusMode: prefs['campusMode'] == true,
        themeMode: (prefs['themeMode'] ?? 'system').toString(),
        liquidGlassMode: (prefs['liquidGlassMode'] ?? 'standard').toString(),
        savedDevicesJson: (prefs['savedDevicesJson'] ?? '[]').toString(),
        tzOffsetSecs: DateTime.now().timeZoneOffset.inSeconds,
        versionName: _desktopFallbackVersion,
        autoCheckUpdate: prefs['autoCheckUpdate'] != false,
        autostart: autostart,
        minimizeToTray: minimizeToTray,
      );
    }

    final map = await _channel.invokeMapMethod<String, dynamic>(
      'getDeviceInfo',
    );
    return DeviceInfo(
      deviceName: (map?['deviceName'] ?? 'hAshare Android').toString(),
      dataDir: (map?['dataDir'] ?? '').toString(),
      recvDir: (map?['recvDir'] ?? '').toString(),
      publicDirLabel: (map?['publicDirLabel'] ?? 'Download/hAshare').toString(),
      hasCustomSaveDir: map?['hasCustomSaveDir'] == true,
      tcpPort: (map?['tcpPort'] as num?)?.toInt() ?? 5684,
      udpPort: (map?['udpPort'] as num?)?.toInt() ?? 5684,
      campusMode: map?['campusMode'] == true,
      themeMode: (map?['themeMode'] ?? 'system').toString(),
      liquidGlassMode: (map?['liquidGlassMode'] ?? 'standard').toString(),
      savedDevicesJson: (map?['savedDevicesJson'] ?? '[]').toString(),
      tzOffsetSecs: (map?['tzOffsetSecs'] as num?)?.toInt() ?? 28800,
      versionName: (map?['versionName'] ?? _desktopFallbackVersion).toString(),
      autoCheckUpdate: map?['autoCheckUpdate'] != false,
      showReceiveLocation: map?['showReceiveLocation'] != false,
    );
  }

  static Future<void> setThemeMode(String mode) async {
    if (_desktop) {
      _putWinPref('themeMode', mode);
      return;
    }
    await _channel.invokeMethod('setThemeMode', {'mode': mode});
  }

  static Future<void> setWindowDarkMode(bool dark) async {
    if (!_desktop) return;
    try {
      await _channel.invokeMethod('setWindowDarkMode', {'dark': dark});
    } catch (_) {}
  }

  static Future<void> setLiquidGlassMode(String mode) async {
    if (_desktop) {
      _putWinPref('liquidGlassMode', mode);
      return;
    }
    await _channel.invokeMethod('setLiquidGlassMode', {'mode': mode});
  }

  static Future<void> saveSavedDevices(String json) async {
    if (_desktop) {
      _putWinPref('savedDevicesJson', json);
      return;
    }
    await _channel.invokeMethod('saveSavedDevices', {'json': json});
  }

  static Future<String?> pickSaveDirectory() async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'pickSaveDirectory',
    );
    if (map == null) return null;
    final path = (map['path'] ?? map['label'])?.toString();
    if (_desktop && path != null && path.isNotEmpty) {
      _putWinPref('customSaveDir', path);
      return path;
    }
    return map['label']?.toString();
  }

  static Future<String> resetSaveDirectory() async {
    if (_desktop) {
      _putWinPref('customSaveDir', null);
      final def = _winDefaultRecvDir();
      try {
        await _channel.invokeMethod('setRecvDirPath', {'path': def});
      } catch (_) {}
      return def;
    }
    final res = await _channel.invokeMethod<String>('resetSaveDirectory');
    return res ?? 'Download/hAshare';
  }

  static Future<void> setCampusMode(bool enabled) async {
    if (_desktop) {
      _putWinPref('campusMode', enabled);
      return;
    }
    await _channel.invokeMethod('setCampusMode', {'enabled': enabled});
  }

  static Future<Map<String, dynamic>> connectWifiP2p({
    required String ssid,
    required String passphrase,
    required String goIp,
  }) async {
    if (_desktop) {
      return {'ok': false, 'error': 'unsupported_on_desktop'};
    }
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'connectWifiP2p',
      {'ssid': ssid, 'passphrase': passphrase, 'goIp': goIp},
    );
    return map ?? {'ok': false, 'error': 'null_response'};
  }

  static Future<void> disconnectWifiP2p() async {
    if (_desktop) return;
    await _channel.invokeMethod('disconnectWifiP2p');
  }

  static Future<void> savePorts(int tcpPort, int udpPort) async {
    if (_desktop) {
      _putWinPref('tcpPort', tcpPort);
      _putWinPref('udpPort', udpPort);
      return;
    }
    await _channel.invokeMethod('savePorts', {
      'tcpPort': tcpPort,
      'udpPort': udpPort,
    });
  }

  static Future<void> saveDeviceName(String name) async {
    if (_desktop) {
      _putWinPref('customDeviceName', name);
      return;
    }
    await _channel.invokeMethod('saveDeviceName', {'name': name});
  }

  static Future<void> setAutoCheckUpdate(bool enabled) async {
    if (_desktop) {
      _putWinPref('autoCheckUpdate', enabled);
      return;
    }
    await _channel.invokeMethod('setAutoCheckUpdate', {'enabled': enabled});
  }

  static Future<bool> getAutostart() async {
    if (!Platform.isWindows) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('getAutostart');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> setAutostart(bool enabled) async {
    if (!Platform.isWindows) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('setAutostart', {
        'enabled': enabled,
      });
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setMinimizeToTray(bool enabled) async {
    if (!_desktop) return;
    _putWinPref('minimizeToTray', enabled);
    try {
      await _channel.invokeMethod('setMinimizeToTray', {'enabled': enabled});
    } catch (_) {}
  }

  static Future<void> showSystemNotification({
    required String title,
    required String body,
    bool isError = false,
    String? path,
    String? receiveFolderUri,
    bool receiveCompleted = false,
  }) async {
    if (_desktop) {
      try {
        await _channel.invokeMethod('showTrayNotification', {
          'title': title,
          'body': body,
          'isError': isError,
          if (path != null && path.isNotEmpty) 'path': path,
        });
      } catch (_) {}
      return;
    }
    try {
      await _channel.invokeMethod('showSystemNotification', {
        'title': title,
        'body': body,
        'isError': isError,
        if (path != null && path.isNotEmpty) 'path': path,
        'receiveFolderUri': ?receiveFolderUri,
        'receiveCompleted': receiveCompleted,
      });
    } catch (_) {}
  }

  static Future<void> bringToFront() async {
    if (!_desktop) return;
    try {
      await _channel.invokeMethod('bringToFront');
    } catch (_) {}
  }

  static Future<void> exitApp() async {
    if (!_desktop) return;
    try {
      await _channel.invokeMethod('exitApp');
    } catch (_) {}
  }

  static bool _isWindowsVpnOrVirtualAdapter(String name) {
    final low = name.toLowerCase();
    const blocked = <String>[
      'wintun',
      'wireguard',
      'utun',
      'tunnel',
      'tap-',
      'clash',
      'flclash',
      'mihomo',
      'sing-box',
      'singbox',
      'v2ray',
      'nekobox',
      'nekoray',
      'hiddify',
      'tailscale',
      'zerotier',
      'openvpn',
      'nordlynx',
      'warp',
      'cloudflare',
      'vpn',
      'vethernet',
      'hyper-v',
      'wsl',
      'vmware',
      'virtualbox',
      'vbox',
      'mumu',
      'bluetooth',
      '蓝牙',
      'default switch',
      'docker',
      'podman',
      'loopback',
    ];
    if (low == 'tun' ||
        low.startsWith('tun ') ||
        low.startsWith('tun-') ||
        low.startsWith('tun_')) {
      return true;
    }
    for (final kw in blocked) {
      if (low.contains(kw)) return true;
    }
    return false;
  }

  static Future<List<Map<String, String>>> getLanInterfaces() async {
    if (_desktop) {
      final out = <Map<String, String>>[];
      try {
        final ifaces = await NetworkInterface.list(
          includeLoopback: false,
          includeLinkLocal: false,
          type: InternetAddressType.IPv4,
        );
        for (final nic in ifaces) {
          if (_isWindowsVpnOrVirtualAdapter(nic.name)) continue;
          for (final addr in nic.addresses) {
            final ip = addr.address;
            final parts = ip.split('.');
            if (parts.length != 4) continue;
            final a = int.tryParse(parts[0]) ?? 0;
            final b = int.tryParse(parts[1]) ?? 0;
            // 过滤 Clash / Mihomo 虚拟 TUN 地址 198.18.0.0/15 及 169.254.x.x
            if (a == 198 && (b & 0xFE) == 18) continue;
            if (a == 169 && b == 254) continue;
            out.add({'ip': ip, 'mask': '255.255.255.0', 'name': nic.name});
          }
        }
      } catch (_) {}
      return out;
    }

    final raw = await _channel.invokeListMethod<dynamic>('getLanInterfaces');
    if (raw == null) return [];
    return raw.whereType<Map>().map((m) {
      return {
        'ip': (m['ip'] ?? '').toString(),
        'mask': (m['mask'] ?? '').toString(),
        'name': (m['name'] ?? '').toString(),
      };
    }).toList();
  }

  static Future<void> startForegroundService(
    String deviceName,
    int port,
  ) async {
    if (_desktop) {
      try {
        await _channel.invokeMethod('setTrayTooltip', {
          'text': 'hAshare · 运行中 ($deviceName · 端口 $port)',
        });
      } catch (_) {}
      return;
    }
  }

  static Future<void> stopForegroundService() async {
    if (_desktop) {
      try {
        await _channel.invokeMethod('setTrayTooltip', {
          'text': 'hAshare · 已暂停监听',
        });
      } catch (_) {}
      return;
    }
  }

  static Future<void> markAndroidCoreReady() =>
      _channel.invokeMethod<void>('coreReady');

  static Future<bool> requestAndroidService(bool enabled) async =>
      await _channel.invokeMethod<bool>('requestShareService', {
        'enabled': enabled,
      }) ??
      false;

  static Future<void> transferSettled(int id, bool running) =>
      _channel.invokeMethod('transferSettled', {'id': id, 'running': running});

  static Future<void> reportAndroidService({
    required int id,
    required bool running,
    required String deviceName,
    required int port,
    int error = 0,
  }) => _channel.invokeMethod<void>('reportShareService', {
    'id': id,
    'running': running,
    'deviceName': deviceName,
    'port': port,
    'error': error,
  });

  static Future<void> updatePendingConfirmation({
    int? id,
    String? title,
    String? body,
    String? peerIp,
    String? info,
    String? size,
    int? remainingSecs,
  }) => _channel.invokeMethod<void>('updatePendingConfirmation', {
    'id': id,
    'title': title,
    'body': body,
    'peerIp': peerIp,
    'info': info,
    'size': size,
    'remainingSecs': remainingSecs,
  });

  static Future<bool> canShowReceiveOverlay() async =>
      await _channel.invokeMethod<bool>('canShowReceiveOverlay') ?? false;

  static Future<bool> openReceiveOverlaySettings() async =>
      await _channel.invokeMethod<bool>('openReceiveOverlaySettings') ?? false;

  static Future<Map<String, dynamic>> requestAddQuickTile() async {
    if (_desktop) {
      return {'supported': false, 'code': -1};
    }
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'requestAddQuickTile',
    );
    return map ?? {'supported': false, 'code': -1};
  }

  static Future<List<String>> pickFiles() async {
    final raw = await _channel.invokeListMethod<dynamic>('pickFiles');
    return raw?.map((e) => e.toString()).toList() ?? [];
  }

  static Future<List<String>> pickFolders() async {
    if (!_desktop) return [];
    final raw = await _channel.invokeListMethod<dynamic>('pickFolders');
    return raw?.map((e) => e.toString()).toList() ?? [];
  }

  static Future<SharedFileImport> takePendingSharedFiles() async =>
      SharedFileImport.fromPlatformValue(
        await _channel.invokeMethod<Object?>('takePendingSharedFiles'),
      );

  static Future<List<ReceiveExport?>> exportToPublicDownloads(
    List<String> paths, {
    bool classify = false,
  }) async {
    if (_desktop) {
      return paths.map(ReceiveExport.new).toList();
    }
    final exported = await _channel.invokeListMethod<Object?>(
      'exportToPublicDownloads',
      {'paths': paths, 'classify': classify},
    );
    return exported?.map(ReceiveExport.fromPlatformValue).toList() ?? [];
  }

  static Future<void> setShowReceiveLocation(bool enabled) => _channel
      .invokeMethod<void>('setShowReceiveLocation', {'enabled': enabled});

  static Future<bool> openAndroidReceiveLocation([String? folderUri]) async =>
      await _channel.invokeMethod<bool>('openReceiveLocation', {
        'folderUri': ?folderUri,
      }) ??
      false;

  static Future<void> copyToClipboard(String text) async {
    if (_desktop) {
      await Clipboard.setData(ClipboardData(text: text));
      return;
    }
    await _channel.invokeMethod('copyToClipboard', {'text': text});
  }

  static Future<bool> openFile(String path) async {
    final ok = await _channel.invokeMethod<bool>('openFile', {'path': path});
    return ok == true;
  }

  static Future<bool> openFolder(String path) async {
    if (!_desktop) return openFile(path);
    final ok = await _channel.invokeMethod<bool>('openFolder', {'path': path});
    return ok == true;
  }

  static Future<bool> openUrl(String url) async {
    final ok = await _channel.invokeMethod<bool>('openUrl', {'url': url});
    return ok == true;
  }

  static int _compareSemVer(String a, String b) {
    final pa = a.split(RegExp(r'[^0-9]+')).where((s) => s.isNotEmpty).toList();
    final pb = b.split(RegExp(r'[^0-9]+')).where((s) => s.isNotEmpty).toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? (int.tryParse(pa[i]) ?? 0) : 0;
      final vb = i < pb.length ? (int.tryParse(pb[i]) ?? 0) : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  static Future<UpdateCheckResult> checkGithubUpdate({
    required String repo,
    required String currentVersion,
  }) async {
    if (_desktop) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      try {
        final req = await client.getUrl(
          Uri.parse('https://api.github.com/repos/$repo/releases/latest'),
        );
        req.headers.set('Accept', 'application/vnd.github+json');
        req.headers.set('User-Agent', 'hAshare-Windows/$currentVersion');
        final resp = await req.close().timeout(const Duration(seconds: 12));
        if (resp.statusCode == 404) {
          return UpdateCheckResult(
            ok: true,
            hasUpdate: false,
            latestVersion: currentVersion,
            tagName: '',
            notes: '',
            htmlUrl: 'https://github.com/$repo/releases',
            apkUrl: '',
            apkName: '',
            apkSize: 0,
            message: '当前已是最新版本',
          );
        }
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          return UpdateCheckResult(
            ok: false,
            hasUpdate: false,
            latestVersion: currentVersion,
            tagName: '',
            notes: '',
            htmlUrl: 'https://github.com/$repo/releases',
            apkUrl: '',
            apkName: '',
            apkSize: 0,
            message: '检查更新失败（HTTP ${resp.statusCode}）',
          );
        }
        final text = await resp.transform(utf8.decoder).join();
        final json = jsonDecode(text) as Map<String, dynamic>;
        final tagName = (json['tag_name'] ?? '').toString().trim();
        final latestVer = tagName.replaceFirst(RegExp(r'^[vV]'), '');
        final notes = (json['body'] ?? '').toString().trim();
        final htmlUrl =
            (json['html_url'] ?? 'https://github.com/$repo/releases')
                .toString();
        final publishedAt = (json['published_at'] ?? '').toString().trim();

        var pkgUrl = '';
        var pkgName = '';
        var pkgSize = 0;
        final assets = json['assets'];
        if (assets is List) {
          for (final raw in assets) {
            if (raw is! Map) continue;
            final name = (raw['name'] ?? '').toString();
            final low = name.toLowerCase();
            final arch =
                Abi.current() == Abi.windowsArm64 ||
                    Abi.current() == Abi.linuxArm64
                ? 'arm64'
                : 'x64';
            final os = Platform.isLinux ? 'linux' : 'windows';
            if (low.contains('$os-$arch') &&
                (low.endsWith('.exe') ||
                    low.endsWith('.zip') ||
                    low.endsWith('.tar.gz'))) {
              pkgName = name;
              pkgUrl = (raw['browser_download_url'] ?? '').toString();
              pkgSize = (raw['size'] as num?)?.toInt() ?? 0;
              break;
            }
          }
        }
        final hasUpdate = _compareSemVer(latestVer, currentVersion) > 0;
        return UpdateCheckResult(
          ok: true,
          hasUpdate: hasUpdate,
          latestVersion: latestVer,
          tagName: tagName,
          notes: notes,
          htmlUrl: htmlUrl,
          publishedAt: publishedAt,
          apkUrl: pkgUrl,
          apkName: pkgName,
          apkSize: pkgSize,
          message: hasUpdate ? '发现新版本' : '当前已是最新版本',
        );
      } catch (e) {
        return UpdateCheckResult(
          ok: false,
          hasUpdate: false,
          latestVersion: currentVersion,
          tagName: '',
          notes: '',
          htmlUrl: 'https://github.com/$repo/releases',
          apkUrl: '',
          apkName: '',
          apkSize: 0,
          message: '网络请求失败：$e',
        );
      } finally {
        client.close();
      }
    }

    final map = await _channel.invokeMapMethod<String, dynamic>(
      'checkGithubUpdate',
      {'repo': repo, 'currentVersion': currentVersion},
    );
    return UpdateCheckResult.fromMap(map ?? {'ok': false, 'message': '未知错误'});
  }

  static Future<Map<String, dynamic>> startBackgroundUpdateDownload({
    required String url,
    required String fileName,
  }) async {
    if (_desktop) {
      final ok = await openUrl(url);
      return {'ok': ok, 'message': ok ? '已在浏览器开始下载安装包' : '打开下载链接失败'};
    }
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'startBackgroundUpdateDownload',
      {'url': url, 'fileName': fileName},
    );
    return map ?? {'ok': false, 'message': '启动下载失败'};
  }

  static Future<String?> scanPair(bool gallery) =>
      _channel.invokeMethod<String>('scanPair', {'gallery': gallery});

  static Future<String?> stagingRoot() =>
      _channel.invokeMethod<String>('stagingRoot');
  static Future<String?> clipboardImage() =>
      _channel.invokeMethod<String>('clipboardImage');

  static Future<void> clearSendCache() async {
    if (_desktop) return;
    await _channel.invokeMethod('clearSendCache');
  }
}
