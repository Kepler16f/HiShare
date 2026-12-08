import 'dart:async';

import 'package:flutter/foundation.dart';

import 'hashare_ffi.dart';
import 'models.dart';
import 'native_bridge.dart';

class RecentSavedFile {
  final String localPath;
  final String displayName;
  final String exportedLabel;
  final DateTime receivedAt;

  const RecentSavedFile({
    required this.localPath,
    required this.displayName,
    required this.exportedLabel,
    required this.receivedAt,
  });
}

class AppController extends ChangeNotifier {
  static const String projectRepo = 'Kepler16f/HiShare';
  static const String projectRepoUrl = 'https://github.com/Kepler16f/HiShare';
  static const String upstreamRepoUrl = 'https://github.com/SoulLinkIly/HiShare';
  static const String developerName = 'Kepler16f';

  final HaShareFfi _ffi = HaShareFfi.instance;

  EngineSnapshot snapshot = EngineSnapshot.empty();
  List<HistoryRecord> history = [];
  List<Map<String, String>> lanInterfaces = [];
  List<String> pendingSharedFiles = [];
  List<RecentSavedFile> recentSaved = [];

  String publicDirLabel = 'Download/hAshare';
  bool hasCustomSaveDir = false;
  String appVersion = '0.1.0';
  bool autoCheckUpdate = true;
  bool checkingUpdate = false;
  bool downloadingUpdate = false;

  bool initialized = false;
  String? initError;

  Timer? _pollTimer;
  Timer? _nicTimer;

  void Function(CoreEvent ev)? onEventToast;
  void Function(UpdateCheckResult result)? onUpdateAvailable;
  void Function(String msg, bool isError)? onBannerMessage;

  Future<void> initialize() async {
    try {
      NativeBridge.setHandlers(
        onSharedFiles: (paths) {
          if (paths.isNotEmpty) {
            pendingSharedFiles = [...pendingSharedFiles, ...paths];
            notifyListeners();
          }
        },
        onUpdateDownloadEvent: (status, detail) {
          downloadingUpdate = false;
          notifyListeners();
          if (status == 'completed') {
            onBannerMessage?.call('更新安装包下载完成，正在拉起系统安装', false);
          } else {
            onBannerMessage?.call('更新下载失败：$detail', true);
          }
        },
      );

      final info = await NativeBridge.getDeviceInfo();
      publicDirLabel = info.publicDirLabel;
      hasCustomSaveDir = info.hasCustomSaveDir;
      appVersion = info.versionName;
      autoCheckUpdate = info.autoCheckUpdate;

      _ffi.init(
        dataDir: info.dataDir,
        destDir: info.recvDir,
        deviceName: info.deviceName,
        tzOffsetSecs: info.tzOffsetSecs,
      );

      await refreshLanInterfaces();

      final initialShared = await NativeBridge.takePendingSharedFiles();
      if (initialShared.isNotEmpty) {
        pendingSharedFiles = initialShared;
      }

      await startService();
      refreshHistory();

      _pollTimer = Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => _poll(),
      );
      _nicTimer = Timer.periodic(
        const Duration(seconds: 4),
        (_) => refreshLanInterfaces(),
      );

      initialized = true;
      notifyListeners();

      if (autoCheckUpdate) {
        Future.delayed(const Duration(seconds: 2), () {
          checkForUpdates(silent: true);
        });
      }
    } catch (e) {
      initError = e.toString();
      initialized = true;
      notifyListeners();
    }
  }

  Future<void> refreshLanInterfaces() async {
    try {
      final nics = await NativeBridge.getLanInterfaces();
      lanInterfaces = nics;
      _ffi.setNics(nics);
      notifyListeners();
    } catch (_) {}
  }

  Future<void> startService() async {
    await refreshLanInterfaces();
    final rc = _ffi.startService(port: 5684);
    _poll();
    if (rc == 0) {
      await NativeBridge.startForegroundService(
        snapshot.deviceName,
        snapshot.port,
      );
    }
  }

  Future<void> stopService() async {
    _ffi.stopService();
    await NativeBridge.stopForegroundService();
    _poll();
  }

  Future<void> toggleService(bool enable) async {
    if (enable) {
      await startService();
    } else {
      await stopService();
    }
  }

  void triggerRefresh() {
    refreshLanInterfaces();
    _ffi.triggerScan();
  }

  Future<void> updateDeviceName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    _ffi.setDeviceName(trimmed);
    await NativeBridge.saveDeviceName(trimmed);
    _poll();
    if (snapshot.running) {
      await NativeBridge.startForegroundService(trimmed, snapshot.port);
    }
  }

  Future<void> pickSaveDirectory() async {
    try {
      final label = await NativeBridge.pickSaveDirectory();
      if (label != null && label.isNotEmpty) {
        publicDirLabel = label;
        hasCustomSaveDir = true;
        notifyListeners();
        onBannerMessage?.call('保存位置已更改为：$label', false);
      }
    } catch (e) {
      onBannerMessage?.call('选择目录失败：$e', true);
    }
  }

  Future<void> resetSaveDirectory() async {
    final label = await NativeBridge.resetSaveDirectory();
    publicDirLabel = label;
    hasCustomSaveDir = false;
    notifyListeners();
    onBannerMessage?.call('已恢复默认保存位置：$label', false);
  }

  void setAutoAccept(bool enabled) {
    _ffi.setAutoAccept(enabled);
    _poll();
  }

  void setCampusMode(bool enabled) {
    _ffi.setCampusMode(enabled);
    _poll();
  }

  String? addProbeIp(String ip) {
    final trimmed = ip.trim();
    if (trimmed.isEmpty) return '请输入有效 IP 地址';
    final rc = _ffi.probeIp(trimmed);
    if (rc != 0) return 'IP 格式不正确（请输入如 10.195.x.x 的 IPv4 地址）';
    _poll();
    onBannerMessage?.call('已向 $trimmed 发送单播发现探测', false);
    return null;
  }

  void removeProbeIp(String ip) {
    _ffi.removeProbeIp(ip);
    _poll();
  }

  Future<void> setAutoCheckUpdate(bool enabled) async {
    autoCheckUpdate = enabled;
    await NativeBridge.setAutoCheckUpdate(enabled);
    notifyListeners();
  }

  Future<UpdateCheckResult> checkForUpdates({bool silent = false}) async {
    if (checkingUpdate) {
      return UpdateCheckResult(
        ok: false,
        hasUpdate: false,
        latestVersion: appVersion,
        tagName: '',
        notes: '',
        htmlUrl: projectRepoUrl,
        apkUrl: '',
        apkName: '',
        apkSize: 0,
        message: '正在检查更新，请稍候',
      );
    }
    checkingUpdate = true;
    notifyListeners();
    try {
      final res = await NativeBridge.checkGithubUpdate(
        repo: projectRepo,
        currentVersion: appVersion,
      );
      if (res.ok && res.hasUpdate) {
        onUpdateAvailable?.call(res);
      } else if (!silent) {
        if (!res.ok) {
          onBannerMessage?.call(res.message, true);
        } else {
          onBannerMessage?.call('当前已是最新版本（v$appVersion）', false);
        }
      }
      return res;
    } finally {
      checkingUpdate = false;
      notifyListeners();
    }
  }

  Future<void> startBackgroundUpdate(UpdateCheckResult update) async {
    if (update.apkUrl.isEmpty) {
      await NativeBridge.openUrl(
        update.htmlUrl.isNotEmpty ? update.htmlUrl : '$projectRepoUrl/releases',
      );
      return;
    }
    downloadingUpdate = true;
    notifyListeners();
    final res = await NativeBridge.startBackgroundUpdateDownload(
      url: update.apkUrl,
      fileName: update.apkName.isNotEmpty
          ? update.apkName
          : 'hAshare-${update.latestVersion}-arm64.apk',
    );
    if (res['ok'] == true) {
      onBannerMessage?.call('已转入后台下载（可在系统通知栏查看进度）', false);
    } else {
      downloadingUpdate = false;
      notifyListeners();
      onBannerMessage?.call((res['message'] ?? '后台下载启动失败').toString(), true);
    }
  }

  Future<void> openUrl(String url) async {
    await NativeBridge.openUrl(url);
  }

  void respondConfirm(int id, bool accept) {
    _ffi.respondConfirm(id, accept);
    _poll();
  }

  void cancelActiveTransfer(bool outgoing) {
    if (outgoing) {
      _ffi.cancelSend();
    } else {
      _ffi.cancelRecv();
    }
  }

  void clearPendingShared() {
    pendingSharedFiles = [];
    notifyListeners();
  }

  Future<String?> sendToPeer({
    required String host,
    required int port,
    List<String>? explicitPaths,
  }) async {
    List<String> paths = explicitPaths ?? [];
    if (paths.isEmpty && pendingSharedFiles.isNotEmpty) {
      paths = List<String>.from(pendingSharedFiles);
      pendingSharedFiles = [];
      notifyListeners();
    }
    if (paths.isEmpty) {
      paths = await NativeBridge.pickFiles();
    }
    if (paths.isEmpty) return null;

    final rc = _ffi.sendFiles(host: host, port: port, paths: paths);
    if (rc != 0) {
      return '启动发送失败（错误码 $rc）';
    }
    return null;
  }

  void refreshHistory() {
    try {
      history = _ffi.getHistory();
      notifyListeners();
    } catch (_) {}
  }

  void clearHistory() {
    _ffi.clearHistory();
    recentSaved = [];
    refreshHistory();
  }

  Future<bool> openSavedFile(String path) => NativeBridge.openFile(path);

  void _poll() {
    try {
      final next = _ffi.pollState();
      snapshot = next;
      if (next.events.isNotEmpty) {
        for (final ev in next.events) {
          _handleEvent(ev);
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _handleEvent(CoreEvent ev) async {
    if (ev.kind == 'clip' && ev.clipText != null) {
      await NativeBridge.copyToClipboard(ev.clipText!);
    }
    if (ev.kind == 'recv_ok' && ev.savedPaths.isNotEmpty) {
      final exported = await NativeBridge.exportToPublicDownloads(ev.savedPaths);
      for (var i = 0; i < ev.savedPaths.length; i++) {
        final p = ev.savedPaths[i];
        final name = p.split(RegExp(r'[/\\]')).last;
        final exp = i < exported.length ? exported[i] : publicDirLabel;
        recentSaved.insert(
          0,
          RecentSavedFile(
            localPath: p,
            displayName: name,
            exportedLabel: exp,
            receivedAt: DateTime.now(),
          ),
        );
      }
      if (recentSaved.length > 50) {
        recentSaved = recentSaved.sublist(0, 50);
      }
      refreshHistory();
      notifyListeners();
    } else if (ev.kind == 'send_ok' || ev.kind == 'send_err' || ev.kind == 'recv_err') {
      refreshHistory();
    }
    onEventToast?.call(ev);
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _nicTimer?.cancel();
    super.dispose();
  }
}
