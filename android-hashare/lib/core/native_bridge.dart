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
  final int tzOffsetSecs;
  final String versionName;
  final bool autoCheckUpdate;

  const DeviceInfo({
    required this.deviceName,
    required this.dataDir,
    required this.recvDir,
    required this.publicDirLabel,
    required this.hasCustomSaveDir,
    required this.tcpPort,
    required this.udpPort,
    required this.campusMode,
    required this.tzOffsetSecs,
    required this.versionName,
    required this.autoCheckUpdate,
  });
}

class UpdateCheckResult {
  final bool ok;
  final bool hasUpdate;
  final String latestVersion;
  final String tagName;
  final String notes;
  final String htmlUrl;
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
      apkUrl: (m['apkUrl'] ?? '').toString(),
      apkName: (m['apkName'] ?? '').toString(),
      apkSize: (m['apkSize'] as num?)?.toInt() ?? 0,
      message: (m['message'] ?? '').toString(),
    );
  }
}

class NativeBridge {
  static const _channel = MethodChannel('com.hashare.app/native');

  static void setHandlers({
    required void Function(List<String> paths) onSharedFiles,
    required void Function(String status, String detail) onUpdateDownloadEvent,
  }) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedFiles') {
        final raw = call.arguments;
        if (raw is List) {
          onSharedFiles(raw.map((e) => e.toString()).toList());
        }
      } else if (call.method == 'onUpdateDownloadEvent') {
        final raw = call.arguments;
        if (raw is Map) {
          final status = (raw['status'] ?? '').toString();
          final detail = (raw['path'] ?? raw['message'] ?? '').toString();
          onUpdateDownloadEvent(status, detail);
        }
      }
    });
  }

  static Future<DeviceInfo> getDeviceInfo() async {
    final map = await _channel.invokeMapMethod<String, dynamic>('getDeviceInfo');
    return DeviceInfo(
      deviceName: (map?['deviceName'] ?? 'hAshare Android').toString(),
      dataDir: (map?['dataDir'] ?? '').toString(),
      recvDir: (map?['recvDir'] ?? '').toString(),
      publicDirLabel: (map?['publicDirLabel'] ?? 'Download/hAshare').toString(),
      hasCustomSaveDir: map?['hasCustomSaveDir'] == true,
      tcpPort: (map?['tcpPort'] as num?)?.toInt() ?? 5684,
      udpPort: (map?['udpPort'] as num?)?.toInt() ?? 5684,
      campusMode: map?['campusMode'] == true,
      tzOffsetSecs: (map?['tzOffsetSecs'] as num?)?.toInt() ?? 28800,
      versionName: (map?['versionName'] ?? '0.1.0').toString(),
      autoCheckUpdate: map?['autoCheckUpdate'] != false,
    );
  }

  static Future<String?> pickSaveDirectory() async {
    final map = await _channel.invokeMapMethod<String, dynamic>('pickSaveDirectory');
    if (map == null) return null;
    return map['label']?.toString();
  }

  static Future<String> resetSaveDirectory() async {
    final res = await _channel.invokeMethod<String>('resetSaveDirectory');
    return res ?? 'Download/hAshare';
  }

  static Future<void> setCampusMode(bool enabled) async {
    await _channel.invokeMethod('setCampusMode', {'enabled': enabled});
  }

  static Future<Map<String, dynamic>> connectWifiP2p({
    required String ssid,
    required String passphrase,
    required String goIp,
  }) async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'connectWifiP2p',
      {
        'ssid': ssid,
        'passphrase': passphrase,
        'goIp': goIp,
      },
    );
    return map ?? {'ok': false, 'error': 'null_response'};
  }

  static Future<void> disconnectWifiP2p() async {
    await _channel.invokeMethod('disconnectWifiP2p');
  }

  static Future<void> savePorts(int tcpPort, int udpPort) async {
    await _channel.invokeMethod('savePorts', {
      'tcpPort': tcpPort,
      'udpPort': udpPort,
    });
  }

  static Future<void> saveDeviceName(String name) async {
    await _channel.invokeMethod('saveDeviceName', {'name': name});
  }

  static Future<void> setAutoCheckUpdate(bool enabled) async {
    await _channel.invokeMethod('setAutoCheckUpdate', {'enabled': enabled});
  }

  static Future<List<Map<String, String>>> getLanInterfaces() async {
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

  static Future<void> startForegroundService(String deviceName, int port) async {
    await _channel.invokeMethod('startForegroundService', {
      'deviceName': deviceName,
      'port': port,
    });
  }

  static Future<void> stopForegroundService() async {
    await _channel.invokeMethod('stopForegroundService');
  }

  static Future<List<String>> pickFiles() async {
    final raw = await _channel.invokeListMethod<dynamic>('pickFiles');
    return raw?.map((e) => e.toString()).toList() ?? [];
  }

  static Future<List<String>> takePendingSharedFiles() async {
    final raw = await _channel.invokeListMethod<dynamic>('takePendingSharedFiles');
    return raw?.map((e) => e.toString()).toList() ?? [];
  }

  static Future<List<String>> exportToPublicDownloads(List<String> paths) async {
    final raw = await _channel.invokeListMethod<dynamic>(
      'exportToPublicDownloads',
      {'paths': paths},
    );
    return raw?.map((e) => e.toString()).toList() ?? [];
  }

  static Future<void> copyToClipboard(String text) async {
    await _channel.invokeMethod('copyToClipboard', {'text': text});
  }

  static Future<bool> openFile(String path) async {
    final ok = await _channel.invokeMethod<bool>('openFile', {'path': path});
    return ok == true;
  }

  static Future<bool> openUrl(String url) async {
    final ok = await _channel.invokeMethod<bool>('openUrl', {'url': url});
    return ok == true;
  }

  static Future<UpdateCheckResult> checkGithubUpdate({
    required String repo,
    required String currentVersion,
  }) async {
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
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'startBackgroundUpdateDownload',
      {'url': url, 'fileName': fileName},
    );
    return map ?? {'ok': false, 'message': '启动下载失败'};
  }

  static Future<void> clearSendCache() async {
    await _channel.invokeMethod('clearSendCache');
  }
}
