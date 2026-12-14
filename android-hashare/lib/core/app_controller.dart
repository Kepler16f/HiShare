import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'hashare_ffi.dart';
import 'models.dart';
import 'native_bridge.dart';

class RecentSavedFile {
  final String localPath;
  final String displayName;
  final String? exportedLabel;
  final DateTime receivedAt;

  const RecentSavedFile({
    required this.localPath,
    required this.displayName,
    required this.exportedLabel,
    required this.receivedAt,
  });
}

typedef SendAttempt = ({String host, int port, List<String> paths});

class AppController extends ChangeNotifier {
  static const String projectRepo = 'Kepler16f/HiShare';
  static const String projectRepoUrl = 'https://github.com/Kepler16f/HiShare';
  static const String upstreamRepoUrl =
      'https://github.com/SoulLinkIly/HiShare';
  static const String developerName = 'Kepler16f';

  late final HaShareFfi _ffi = HaShareFfi.instance;

  EngineSnapshot snapshot = EngineSnapshot.empty();
  List<HistoryRecord> history = [];
  List<Map<String, String>> lanInterfaces = [];
  List<String> pendingSharedFiles = [];
  bool importingSharedFiles = false;
  String? sharedImportError;
  List<RecentSavedFile> recentSaved = [];
  List<SavedDevice> savedDevices = [];

  ThemeMode themeMode = ThemeMode.system;
  LiquidGlassMode liquidGlassMode = LiquidGlassMode.standard;
  LiquidGlassMode _lastActiveGlassMode = LiquidGlassMode.standard;

  String publicDirLabel = 'Download/hAshare';
  String recvDirPath = '';
  bool hasCustomSaveDir = false;
  bool autostart = false;
  bool minimizeToTray = true;
  int configuredTcpPort = 5684;
  int configuredUdpPort = 5684;
  String appVersion = '0.2.0';
  bool autoCheckUpdate = true;
  bool showReceiveLocation = true;
  bool checkingUpdate = false;
  bool downloadingUpdate = false;

  bool initialized = false;
  String? initError;

  Timer? _pollTimer;
  Timer? _nicTimer;
  Timer? _automaticUpdateTimer;
  int _androidServiceRequestId = 0;
  int? _notifiedConfirmId;
  int _handlingP2pReqId = 0;
  int _handledP2pDisconnectSeq = 0;
  String _lastPolledRaw = '';
  String _lastNicsSig = '';

  void Function(CoreEvent ev, String? receiveFolderUri)? onEventToast;
  void Function(UpdateCheckResult result)? onUpdateAvailable;
  void Function(String msg, bool isError)? onBannerMessage;
  VoidCallback? onSharedFileImport;

  Future<void> initialize() async {
    try {
      NativeBridge.setHandlers(
        onSharedFiles: _acceptSharedImport,
        onUpdateDownloadEvent: (status, detail) {
          downloadingUpdate = false;
          notifyListeners();
          if (status == 'completed') {
            onBannerMessage?.call('更新安装包下载完成，正在拉起系统安装', false);
          } else {
            onBannerMessage?.call('更新下载失败：$detail', true);
          }
        },
        onServiceRequested: _applyAndroidServiceRequest,
        onLanChanged: _onAndroidLanChanged,
        onRequestExit: () {
          exitDesktopApp();
        },
      );

      final info = await NativeBridge.getDeviceInfo();
      publicDirLabel = info.publicDirLabel;
      recvDirPath = info.recvDir;
      hasCustomSaveDir = info.hasCustomSaveDir;
      autostart = info.autostart;
      minimizeToTray = info.minimizeToTray;
      configuredTcpPort = info.tcpPort;
      configuredUdpPort = info.udpPort;
      appVersion = info.versionName;
      if (Platform.isAndroid || (Platform.isWindows || Platform.isLinux)) {
        try {
          _root = Platform.isAndroid
              ? await NativeBridge.stagingRoot()
              : (await Directory('${info.dataDir}/send_staging')
                        .create(recursive: true))
                    .path;
          unawaited(_sweep());
        } catch (_) {
          _root = null;
        }
      }
      autoCheckUpdate = info.autoCheckUpdate;
      showReceiveLocation = info.showReceiveLocation;
      themeMode = _parseThemeMode(info.themeMode);
      liquidGlassMode = LiquidGlassMode.fromName(info.liquidGlassMode);
      if (liquidGlassMode.enabled) {
        _lastActiveGlassMode = liquidGlassMode;
      }
      savedDevices = _parseSavedDevices(info.savedDevicesJson);
      notifyListeners();

      _ffi.init(
        dataDir: info.dataDir,
        destDir: info.recvDir,
        deviceName: info.deviceName,
        tzOffsetSecs: info.tzOffsetSecs,
      );
      _ffi.setUdpPort(configuredUdpPort);
      _ffi.setCampusMode(info.campusMode);

      await refreshLanInterfaces();

      _acceptSharedImport(await NativeBridge.takePendingSharedFiles());

      if (!Platform.isAndroid) await startService();
      pingAllSavedDevices();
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
      if (Platform.isAndroid) await NativeBridge.markAndroidCoreReady();
    } catch (e) {
      initError = e.toString();
      initialized = true;
      notifyListeners();
    }
  }

  Future<void> refreshLanInterfaces() async {
    try {
      final nics = await NativeBridge.getLanInterfaces();
      final sig = nics.map((n) => '${n['ip']}/${n['mask']}').join(',');
      lanInterfaces = nics;
      _ffi.setNics(nics);
      if (sig != _lastNicsSig) {
        _lastNicsSig = sig;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _onAndroidLanChanged() async {
    if (!initialized) return;
    await refreshLanInterfaces();
    if (snapshot.running) _ffi.triggerScan();
  }

  Future<void> startService() async {
    if (Platform.isAndroid) {
      if (!await NativeBridge.requestAndroidService(true)) {
        onBannerMessage?.call('无法启动 hAshare 互传服务', true);
      }
      return;
    }
    await refreshLanInterfaces();
    _ffi.setUdpPort(configuredUdpPort);
    final rc = _ffi.startService(port: configuredTcpPort);
    _poll();
    if (rc == 0) {
      await NativeBridge.startForegroundService(
        snapshot.deviceName,
        snapshot.port,
      );
    }
  }

  Future<void> updatePorts({required int tcpPort, required int udpPort}) async {
    final safeTcp = tcpPort.clamp(1024, 65535);
    final safeUdp = udpPort.clamp(1024, 65535);
    configuredTcpPort = safeTcp;
    configuredUdpPort = safeUdp;
    await NativeBridge.savePorts(safeTcp, safeUdp);
    _ffi.setUdpPort(safeUdp);
    final wasRunning = snapshot.running;
    if (wasRunning) {
      if (Platform.isAndroid) {
        _ffi.stopService();
        await _applyAndroidServiceRequest(_androidServiceRequestId, true);
      } else {
        await stopService();
        await startService();
      }
    } else {
      notifyListeners();
    }
    onBannerMessage?.call('端口已更新：TCP ${snapshot.port} / UDP $safeUdp', false);
  }

  Future<void> stopService() async {
    if (Platform.isAndroid) {
      await NativeBridge.requestAndroidService(false);
      return;
    }
    _ffi.stopService();
    await NativeBridge.stopForegroundService();
    _poll();
  }

  Future<void> _applyAndroidServiceRequest(int id, bool enabled) async {
    if (id < _androidServiceRequestId) return;
    _androidServiceRequestId = id;
    if (enabled) {
      _ffi.setUdpPort(configuredUdpPort);
    }
    final rc = enabled
        ? _ffi.startService(port: configuredTcpPort)
        : _ffi.stopService();
    _poll();
    await NativeBridge.reportAndroidService(
      id: id,
      running: snapshot.running,
      deviceName: snapshot.deviceName,
      port: snapshot.port,
      error: rc,
    );
  }

  Future<void> toggleService(bool enable) async {
    if (enable) {
      await startService();
    } else {
      await stopService();
    }
  }

  Future<void> requestAddQuickTile() async {
    try {
      final res = await NativeBridge.requestAddQuickTile();
      final supported = res['supported'] == true;
      final code = (res['code'] as num?)?.toInt() ?? -1;
      if (!supported) {
        onBannerMessage?.call('请在系统下拉控制中心点击编辑，找到「hAshare」快捷开关拖入面板', false);
        return;
      }
      if (code == 2) {
        onBannerMessage?.call('已将「hAshare」添加到系统下拉快捷开关', false);
      } else if (code == 1) {
        onBannerMessage?.call('「hAshare」已在系统下拉快捷开关中', false);
      } else if (code == 0) {
        onBannerMessage?.call('已取消添加快捷开关', false);
      } else {
        onBannerMessage?.call('请在系统下拉控制中心手动编辑并添加「hAshare」开关', false);
      }
    } catch (_) {
      onBannerMessage?.call('请在系统下拉控制中心手动编辑并添加「hAshare」开关', false);
    }
  }

  void triggerRefresh() {
    refreshLanInterfaces();
    _ffi.triggerScan();
    pingAllSavedDevices();
  }

  static ThemeMode _parseThemeMode(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  static String _themeModeName(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 'light';
      case ThemeMode.dark:
        return 'dark';
      case ThemeMode.system:
        return 'system';
    }
  }

  static List<SavedDevice> _parseSavedDevices(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is List) {
        return decoded
            .whereType<Map<String, dynamic>>()
            .map(SavedDevice.fromJson)
            .where((d) => d.host.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<void> _persistSavedDevices() async {
    try {
      final raw = jsonEncode(savedDevices.map((d) => d.toJson()).toList());
      await NativeBridge.saveSavedDevices(raw);
    } catch (_) {}
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (themeMode == mode) return;
    themeMode = mode;
    notifyListeners();
    await NativeBridge.setThemeMode(_themeModeName(mode));
  }

  Future<void> setLiquidGlassEnabled(bool enabled) async {
    final next = enabled ? _lastActiveGlassMode : LiquidGlassMode.off;
    await setLiquidGlassMode(next);
  }

  Future<void> setLiquidGlassMode(LiquidGlassMode mode) async {
    if (liquidGlassMode == mode) return;
    liquidGlassMode = mode;
    if (mode.enabled) {
      _lastActiveGlassMode = mode;
    }
    notifyListeners();
    await NativeBridge.setLiquidGlassMode(mode.name);
  }

  PeerDevice? _resolvePeerForSaved(SavedDevice dev, List<PeerDevice> peers) {
    if (dev.id.isNotEmpty) {
      for (final p in peers) {
        if (dev.matchesExactId(p)) return p;
      }
    }
    for (final p in peers) {
      if (!dev.matchesName(p)) continue;
      final claimedByOther = savedDevices.any(
        (other) => !identical(other, dev) && other.matchesExactId(p),
      );
      if (!claimedByOther) return p;
    }
    if (dev.host.isNotEmpty) {
      for (final p in peers) {
        if (!dev.matchesHost(p)) continue;
        final claimedByOther = savedDevices.any(
          (other) => !identical(other, dev) && other.matchesExactId(p),
        );
        if (!claimedByOther) return p;
      }
    }
    return null;
  }

  bool isDeviceSaved(PeerDevice peer) {
    for (final dev in savedDevices) {
      if (identical(_resolvePeerForSaved(dev, snapshot.peers), peer) ||
          _resolvePeerForSaved(dev, [peer]) != null &&
              _resolvePeerForSaved(dev, snapshot.peers) == null) {
        return true;
      }
    }
    return false;
  }

  PeerDevice? findLivePeerForSaved(SavedDevice dev) {
    return _resolvePeerForSaved(dev, snapshot.peers);
  }

  Future<void> toggleSavePeer(PeerDevice peer) async {
    final idx = savedDevices.indexWhere(
      (d) =>
          identical(_resolvePeerForSaved(d, snapshot.peers), peer) ||
          d.matchesExactId(peer) ||
          d.matchesName(peer) ||
          d.matchesHost(peer),
    );
    if (idx >= 0) {
      final removed = savedDevices[idx];
      savedDevices = List<SavedDevice>.from(savedDevices)..removeAt(idx);
      notifyListeners();
      await _persistSavedDevices();
      onBannerMessage?.call('已将「${removed.displayName}」移出我的设备', false);
      return;
    }
    final dev = SavedDevice(
      id: peer.id,
      name: peer.name,
      originalName: peer.name,
      host: peer.host,
      port: peer.port > 0 ? peer.port : 5684,
      kind: peer.kind,
      customName: false,
      savedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    savedDevices = [dev, ...savedDevices];
    notifyListeners();
    await _persistSavedDevices();
    if (peer.host.isNotEmpty) {
      _ffi.pingIp(peer.host);
    }
    onBannerMessage?.call('已保存「${dev.displayName}」到我的设备', false);
  }

  Future<void> saveOrUpdateDevice({
    SavedDevice? existing,
    String id = '',
    required String name,
    required String host,
    int port = 5684,
    String kind = 'unknown',
    bool customName = true,
  }) async {
    final cleanHost = host.trim();
    if (cleanHost.isEmpty) return;
    final cleanName = name.trim().isEmpty ? cleanHost : name.trim();
    final safePort = port.clamp(1024, 65535);
    final list = List<SavedDevice>.from(savedDevices);
    int idx = -1;
    if (existing != null) {
      idx = list.indexWhere(
        (d) =>
            (existing.id.isNotEmpty && d.id == existing.id) ||
            (d.host == existing.host && d.savedAtMs == existing.savedAtMs),
      );
    }
    if (idx < 0) {
      idx = list.indexWhere(
        (d) => (id.isNotEmpty && d.id == id) || d.host == cleanHost,
      );
    }
    if (idx >= 0) {
      list[idx] = list[idx].copyWith(
        id: id.isNotEmpty ? id : list[idx].id,
        name: cleanName,
        originalName: (!customName && cleanName.isNotEmpty)
            ? cleanName
            : list[idx].originalName,
        host: cleanHost,
        port: safePort,
        kind: kind,
        customName: customName,
      );
    } else {
      list.insert(
        0,
        SavedDevice(
          id: id,
          name: cleanName,
          originalName: customName ? '' : cleanName,
          host: cleanHost,
          port: safePort,
          kind: kind,
          customName: customName,
          savedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
    savedDevices = list;
    notifyListeners();
    await _persistSavedDevices();
    _ffi.pingIp(cleanHost);
  }

  Future<void> removeSavedDevice(SavedDevice dev) async {
    savedDevices = savedDevices
        .where(
          (d) =>
              !((dev.id.isNotEmpty && d.id == dev.id) ||
                  (d.host == dev.host && d.savedAtMs == dev.savedAtMs)),
        )
        .toList();
    notifyListeners();
    await _persistSavedDevices();
    onBannerMessage?.call('已移除「${dev.displayName}」', false);
  }

  void pingSavedDevice(SavedDevice dev) {
    if (dev.host.isEmpty) return;
    final rc = _ffi.pingIp(dev.host);
    if (rc == 0) {
      onBannerMessage?.call('正在单播探测 ${dev.displayName} (${dev.host})', false);
    } else {
      onBannerMessage?.call('请先开启监听服务后再探测设备', true);
    }
  }

  void pingAllSavedDevices() {
    if (!snapshot.running) return;
    for (final dev in savedDevices) {
      if (dev.host.isNotEmpty) {
        _ffi.pingIp(dev.host);
      }
    }
  }

  void _syncSavedDevicesWithPeers(List<PeerDevice> peers) {
    if (savedDevices.isEmpty || peers.isEmpty) return;
    var changed = false;
    final nextList = List<SavedDevice>.from(savedDevices);
    for (var i = 0; i < nextList.length; i++) {
      final dev = nextList[i];
      PeerDevice? match;
      if (dev.id.isNotEmpty) {
        for (final p in peers) {
          if (dev.matchesExactId(p)) {
            match = p;
            break;
          }
        }
      }
      if (match == null) {
        for (final p in peers) {
          if (!dev.matchesName(p)) continue;
          final claimedByOther = nextList.asMap().entries.any(
            (e) => e.key != i && e.value.matchesExactId(p),
          );
          if (!claimedByOther) {
            match = p;
            break;
          }
        }
      }
      if (match == null && dev.host.isNotEmpty) {
        for (final p in peers) {
          if (!dev.matchesHost(p)) continue;
          final claimedByOther = nextList.asMap().entries.any(
            (e) => e.key != i && e.value.matchesExactId(p),
          );
          if (!claimedByOther) {
            match = p;
            break;
          }
        }
      }
      if (match == null) continue;
      final nextId = match.id.isNotEmpty ? match.id : dev.id;
      final nextHost = match.host.isNotEmpty ? match.host : dev.host;
      final nextPort = match.port > 0 ? match.port : dev.port;
      final nextKind = match.kind.isNotEmpty && match.kind != 'unknown'
          ? match.kind
          : dev.kind;
      final nextOrigName = match.name.isNotEmpty
          ? match.name
          : dev.originalName;
      final nextName = (!dev.customName && match.name.isNotEmpty)
          ? match.name
          : dev.name;
      if (nextId != dev.id ||
          nextHost != dev.host ||
          nextPort != dev.port ||
          nextKind != dev.kind ||
          nextOrigName != dev.originalName ||
          nextName != dev.name) {
        nextList[i] = dev.copyWith(
          id: nextId,
          host: nextHost,
          port: nextPort,
          kind: nextKind,
          originalName: nextOrigName,
          name: nextName,
        );
        changed = true;
      }
    }
    if (changed) {
      savedDevices = nextList;
      _persistSavedDevices();
    }
  }

  Future<void> updateDeviceName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    _ffi.setDeviceName(trimmed);
    await NativeBridge.saveDeviceName(trimmed);
    _poll();
    if (snapshot.running) {
      if (Platform.isAndroid) {
        await NativeBridge.reportAndroidService(
          id: _androidServiceRequestId,
          running: true,
          deviceName: trimmed,
          port: snapshot.port,
        );
      } else {
        await NativeBridge.startForegroundService(trimmed, snapshot.port);
      }
    }
  }

  Future<void> pickSaveDirectory() async {
    try {
      final label = await NativeBridge.pickSaveDirectory();
      if (label != null && label.isNotEmpty) {
        publicDirLabel = label;
        if ((Platform.isWindows || Platform.isLinux)) {
          recvDirPath = label;
          _ffi.setDestDir(label);
        }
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
    if ((Platform.isWindows || Platform.isLinux)) {
      recvDirPath = label;
      _ffi.setDestDir(label);
    }
    hasCustomSaveDir = false;
    notifyListeners();
    onBannerMessage?.call('已恢复默认保存位置：$label', false);
  }

  Future<void> openReceiveFolder() async {
    if (Platform.isAndroid) {
      await openAndroidReceiveLocation();
      return;
    }
    if (recvDirPath.isEmpty) return;
    await NativeBridge.openFolder(recvDirPath);
  }

  Future<void> openAndroidReceiveLocation([String? folderUri]) async {
    if (!await NativeBridge.openAndroidReceiveLocation(folderUri)) {
      onBannerMessage?.call('无法在文件管理器中打开保存位置', true);
    }
  }

  Future<void> setShowReceiveLocation(bool enabled) async {
    await NativeBridge.setShowReceiveLocation(enabled);
    showReceiveLocation = enabled;
    notifyListeners();
  }

  Future<void> setAutostart(bool enabled) async {
    final ok = await NativeBridge.setAutostart(enabled);
    if (ok) {
      autostart = enabled;
      notifyListeners();
      onBannerMessage?.call(enabled ? '已开启开机自动启动（静默进托盘）' : '已关闭开机自动启动', false);
    } else {
      onBannerMessage?.call('更新开机自启动设置失败', true);
    }
  }

  Future<void> setMinimizeToTray(bool enabled) async {
    minimizeToTray = enabled;
    notifyListeners();
    await NativeBridge.setMinimizeToTray(enabled);
  }

  Future<void> pickFoldersForPending() async {
    final folders = await NativeBridge.pickFolders();
    if (folders.isNotEmpty) {
      pendingSharedFiles = [...pendingSharedFiles, ...folders];
      notifyListeners();
    }
  }

  Future<void> exitDesktopApp() async {
    await stopService();
    await NativeBridge.exitApp();
  }

  void setAutoAccept(bool enabled) {
    _ffi.setAutoAccept(enabled);
    _poll();
  }

  Future<void> setCampusMode(bool enabled) async {
    if (!enabled && snapshot.deepScanActive) {
      _ffi.stopDeepScan();
    }
    _ffi.setCampusMode(enabled);
    await NativeBridge.setCampusMode(enabled);
    _poll();
  }

  String? addProbeTarget(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return '请输入 IP 或网段（如 10.195、10.195.12 或 10.195.12.88）';
    final clean = trimmed
        .replaceAll(RegExp(r'/(16|24)$'), '')
        .replaceAll(RegExp(r'(\.\*)+$'), '')
        .replaceAll(RegExp(r'\.+$'), '');
    final parts = clean.split('.');
    if (parts.length == 2) {
      return startDeepScan(clean);
    }
    final rc = _ffi.probeIp(trimmed);
    if (rc != 0) return '格式不正确（支持 10.195 / 10.195.12 / 10.195.12.88）';
    _poll();
    onBannerMessage?.call('已向 $trimmed 发送单播发现探测', false);
    return null;
  }

  String? startFullSearch() {
    if (snapshot.deepScanActive) {
      stopDeepScan();
      return null;
    }
    final rc = _ffi.startDeepScan('auto');
    if (rc == -2) return '请先开启监听服务';
    if (rc == -6) return '未检测到局域网 Wi-Fi，请先连接网络';
    if (rc != 0) return '启动全量搜索失败（错误码 $rc）';
    _poll();
    return null;
  }

  String? startDeepScan(String prefix) {
    final rc = _ffi.startDeepScan(prefix.trim());
    if (rc == -4) return '已有跨网段扫描正在进行中';
    if (rc == -2) return '请先开启监听服务';
    if (rc != 0) return '网段格式不正确（请输入如 10.195 或 10.195.12）';
    _poll();
    onBannerMessage?.call('已启动跨网段单播扫描：$prefix', false);
    return null;
  }

  void stopDeepScan() {
    _ffi.stopDeepScan();
    _poll();
  }

  void removeProbeIp(String ip) {
    _ffi.removeProbeIp(ip);
    _poll();
  }

  void removeProbeSubnet(String prefix) {
    _ffi.removeProbeSubnet(prefix);
    _poll();
  }

  List<String> suggestedCrossSubnets() {
    if (snapshot.localIps.isEmpty) return [];
    final parts = snapshot.localIps.first.split('.');
    if (parts.length != 4) return [];
    final a = int.tryParse(parts[0]);
    final b = int.tryParse(parts[1]);
    if (a == null || b == null) return [];
    final out = <String>[];
    if (a == 10 || a == 172 || a == 100) {
      final alt = (b % 2 == 0) ? b + 1 : b - 1;
      if (alt >= 0 && alt <= 255) {
        out.add('$a.$alt');
      }
      out.add('$a.$b');
    }
    return out;
  }

  Future<void> setAutoCheckUpdate(bool enabled) async {
    autoCheckUpdate = enabled;
    await NativeBridge.setAutoCheckUpdate(enabled);
    notifyListeners();
  }

  void scheduleAutomaticUpdateCheck() {
    if (!initialized || !autoCheckUpdate || _automaticUpdateTimer != null) {
      return;
    }
    _automaticUpdateTimer = Timer(const Duration(seconds: 2), () {
      if (autoCheckUpdate) checkForUpdates(silent: true);
    });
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
          : 'hAshare-${update.latestVersion}.apk',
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

  void _acceptSharedImport(SharedFileImport imported) {
    if (imported.paths.isEmpty &&
        imported.failedCount == 0 &&
        imported.importing == importingSharedFiles) {
      return;
    }
    importingSharedFiles = imported.importing;
    pendingSharedFiles = [...pendingSharedFiles, ...imported.paths];
    if (imported.failedCount > 0) {
      sharedImportError = '${imported.failedCount} 个分享项目无法读取，请从原应用重新分享';
    } else if (imported.paths.isNotEmpty && !imported.importing) {
      sharedImportError = null;
    }
    onSharedFileImport?.call();
    notifyListeners();
  }

  String? _root;
  SendAttempt? _sending;
  final failedSends = <SendAttempt>[];
  final _recipients = <SendAttempt, String>{};

  Future<void> _sweep() async {
    if (_root == null) return;
    try {
      await for (final dir in Directory(_root!).list(followLinks: false)) {
        if (dir is Directory &&
            _owned(dir) &&
            DateTime.now().difference((await dir.stat()).modified).inHours >=
                24) {
          await _release(['${dir.path}/expired']);
        }
      }
    } on FileSystemException catch (_) {}
  }

  bool _owned(Directory dir) =>
      _root != null &&
      dir.parent.path == _root &&
      RegExp(r'^(share_|pick_|clip_)')
          .hasMatch(dir.uri.pathSegments.where((e) => e.isNotEmpty).last);

  Future<void> _release(List<String> paths) async {
    if (_root == null) return;
    for (final path in paths.map((p) => File(p).parent.path).toSet()) {
      final dir = Directory(path);
      if (!_owned(dir)) continue;
      final held = [
        ...pendingSharedFiles,
        ...?_sending?.paths,
        for (final job in failedSends) ...job.paths,
      ];
      if (held.any((p) => File(p).parent.path == path)) continue;
      try {
        await dir.delete(recursive: true);
      } on FileSystemException catch (_) {}
    }
  }

  Future<void> stageClipboard(String? text) async {
    try {
      String? path;
      if (text == null && (Platform.isWindows || Platform.isLinux)) {
        onBannerMessage?.call('请复制文本或链接后重试', true);
        return;
      }
      if (text == null) {
        path = await NativeBridge.clipboardImage();
      } else if (_root != null &&
          text.trim().isNotEmpty &&
          utf8.encode(text).length <= 4194304) {
        final dir = await Directory(_root!).createTemp('clip_');
        path = (await File('${dir.path}/Huawei Share.txt').writeAsString(text))
            .path;
      }
      if (path == null) {
        onBannerMessage?.call('请选择可读取的图片或 4 MB 以内的文本', true);
        return;
      }
      pendingSharedFiles = [...pendingSharedFiles, path];
      notifyListeners();
    } catch (_) {
      onBannerMessage?.call('无法暂存剪贴板内容', true);
    }
  }

  void discardFailure(SendAttempt job) {
    failedSends.remove(job);
    _recipients.remove(job);
    unawaited(_release(job.paths));
    notifyListeners();
  }

  Future<void> retry(SendAttempt job) async {
    if (!failedSends.contains(job)) return;
    final expected = _recipients[job];
    if (expected != null &&
        snapshot.peers.any(
          (p) =>
              p.online &&
              p.host == job.host &&
              p.id.isNotEmpty &&
              p.id != expected,
        )) {
      onBannerMessage?.call('该地址已由其他设备使用，请重新选择接收设备', true);
      return;
    }
    if (job.paths.any(
      (p) =>
          !FileSystemEntity.isFileSync(p) &&
          !FileSystemEntity.isDirectorySync(p),
    )) {
      onBannerMessage?.call('原文件已失效，请重新选择', true);
      return;
    }
    final error = await sendToPeer(
      host: job.host,
      port: job.port,
      explicitPaths: job.paths,
    );
    if (error == null) {
      failedSends.remove(job);
      notifyListeners();
    } else {
      onBannerMessage?.call(error, true);
    }
  }

  void clearPendingShared() {
    final old = pendingSharedFiles;
    pendingSharedFiles = [];
    unawaited(_release(old));
    sharedImportError = null;
    notifyListeners();
  }

  Future<String?> sendToPeer({
    required String host,
    required int port,
    List<String>? explicitPaths,
  }) async {
    if (_sending != null) return '请等待当前发送结束';
    List<String> paths = explicitPaths ?? [];
    if (paths.isEmpty && importingSharedFiles) {
      return '正在暂存分享文件，请稍候再发送';
    }
    final usesPendingFiles = paths.isEmpty && pendingSharedFiles.isNotEmpty;
    if (usesPendingFiles) {
      paths = List<String>.from(pendingSharedFiles);
    }
    if (paths.isEmpty) {
      paths = await NativeBridge.pickFiles();
    }
    if (paths.isEmpty) return null;

    var resolvedPort = port;
    for (final p in snapshot.peers) {
      if (p.host == host && p.online && p.port > 0) {
        resolvedPort = p.port;
        break;
      }
    }

    if (_sending != null) {
      if (!usesPendingFiles && explicitPaths == null) {
        pendingSharedFiles = [...pendingSharedFiles, ...paths];
        notifyListeners();
      }
      return '请等待当前发送结束';
    }
    final rc = _ffi.sendFiles(host: host, port: resolvedPort, paths: paths);
    if (rc != 0) {
      if (!usesPendingFiles && explicitPaths == null) {
        pendingSharedFiles = [...pendingSharedFiles, ...paths];
        notifyListeners();
      }
      return '启动发送失败（错误码 $rc）';
    }
    _sending = (host: host, port: resolvedPort, paths: paths);
    for (final p in snapshot.peers) {
      if (p.online && p.host == host && p.id.isNotEmpty) {
        _recipients[_sending!] = p.id;
        break;
      }
    }
    if (usesPendingFiles) clearPendingShared();
    return null;
  }

  final _exporting = <String>{};
  Future<void> reExport(RecentSavedFile f) async {
    if (!_exporting.add(f.localPath)) return;
    try {
      final result = (await NativeBridge.exportToPublicDownloads([f.localPath]))
          .firstOrNull;
      final index = recentSaved.indexOf(f);
      if (result == null) throw StateError('export');
      if (index >= 0) {
        recentSaved[index] = RecentSavedFile(
          localPath: f.localPath,
          displayName: f.displayName,
          exportedLabel: result.label,
          receivedAt: f.receivedAt,
        );
      }
      onBannerMessage?.call('已保存到 ${result.label}', false);
      notifyListeners();
    } catch (_) {
      onBannerMessage?.call('导出失败，请检查保存目录权限和剩余空间', true);
    } finally {
      _exporting.remove(f.localPath);
    }
  }

  void refreshHistory() {
    try {
      history = _ffi.getHistory();
      notifyListeners();
    } catch (_) {}
  }

  void deleteHistory(Set<String> ids) {
    if (!_ffi.deleteHistory(ids)) {
      onBannerMessage?.call('记录已变动或无法删除，请刷新重试', true);
    }
    refreshHistory();
  }

  void clearHistory() {
    _ffi.clearHistory();
    recentSaved = [];
    refreshHistory();
  }

  Future<bool> openSavedFile(String path) => NativeBridge.openFile(path);

  void _poll() {
    try {
      final raw = _ffi.pollStateRaw();
      if (raw == _lastPolledRaw) {
        return;
      }
      _lastPolledRaw = raw;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final next = EngineSnapshot.fromJson(map);
      snapshot = next;
      final pending = next.pendingConfirm;
      if (Platform.isAndroid && pending?.id != _notifiedConfirmId) {
        _notifiedConfirmId = pending?.id;
        if (pending == null) {
          unawaited(NativeBridge.updatePendingConfirmation());
        } else {
          unawaited(
            NativeBridge.updatePendingConfirmation(
              title: '收到来自 ${pending.peerName} 的分享',
              body: '${pending.fileCount} 个文件 · 点按确认是否接收',
              remainingSecs: pending.remainingSecs,
            ),
          );
        }
      }
      _syncSavedDevicesWithPeers(next.peers);
      final p2pReq = next.pendingP2p;
      if (p2pReq != null && p2pReq.id > 0) {
        _handledP2pDisconnectSeq = next.p2pDisconnectSeq;
        if (p2pReq.id != _handlingP2pReqId) {
          _handlingP2pReqId = p2pReq.id;
          _handleP2pConnect(p2pReq);
        }
      } else if (next.p2pDisconnectSeq > _handledP2pDisconnectSeq) {
        _handledP2pDisconnectSeq = next.p2pDisconnectSeq;
        _teardownP2p();
      }
      if (next.events.isNotEmpty) {
        for (final ev in next.events) {
          _handleEvent(ev);
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _handleP2pConnect(PendingP2pRequest req) async {
    try {
      final res = await NativeBridge.connectWifiP2p(
        ssid: req.ssid,
        passphrase: req.passphrase,
        goIp: req.goIp,
      );
      final ok = res['ok'] == true;
      final ip = (res['ip'] ?? '').toString();
      final err = (res['error'] ?? '').toString();
      if (ok && ip.isNotEmpty) {
        await refreshLanInterfaces();
      }
      _ffi.completeP2p(
        reqId: req.id,
        ok: ok && ip.isNotEmpty,
        localIp: ip,
        error: err,
      );
    } catch (e) {
      _ffi.completeP2p(
        reqId: req.id,
        ok: false,
        localIp: '',
        error: e.toString(),
      );
    }
  }

  Future<void> _teardownP2p() async {
    try {
      await NativeBridge.disconnectWifiP2p();
      await refreshLanInterfaces();
    } catch (_) {}
  }

  Future<void> _handleEvent(CoreEvent ev) async {
    final job = _sending;
    if (job != null && (ev.kind == 'send_ok' || ev.kind == 'send_err')) {
      _sending = null;
      if (ev.kind == 'send_err') {
        failedSends.insert(0, job);
      } else {
        _recipients.remove(job);
        unawaited(_release(job.paths));
      }
      notifyListeners();
    }
    String? receiveFolderUri;
    if (ev.kind == 'clip' && ev.clipText != null) {
      await NativeBridge.copyToClipboard(ev.clipText!);
    }
    if (ev.kind == 'recv_ok' && ev.savedPaths.isNotEmpty) {
      final exported = await NativeBridge.exportToPublicDownloads(
        ev.savedPaths,
      );
      for (var i = 0; i < ev.savedPaths.length; i++) {
        final p = ev.savedPaths[i];
        final name = p.split(RegExp(r'[/\\]')).last;
        final exp = i < exported.length ? exported[i] : null;
        if (Platform.isAndroid) {
          receiveFolderUri ??= exp?.folderUri;
        }
        recentSaved.insert(
          0,
          RecentSavedFile(
            localPath: p,
            displayName: name,
            exportedLabel: exp?.label,
            receivedAt: DateTime.now(),
          ),
        );
      }
      if (recentSaved.length > 50) {
        recentSaved = recentSaved.sublist(0, 50);
      }
      refreshHistory();
      notifyListeners();
    } else if (ev.kind == 'send_ok' ||
        ev.kind == 'send_err' ||
        ev.kind == 'recv_err') {
      refreshHistory();
    }
    if (ev.kind == 'recv_ok' ||
        ev.kind == 'clip' ||
        ev.kind == 'recv_err' ||
        ev.kind == 'send_ok' ||
        ev.kind == 'send_err') {
      final isError = ev.kind == 'recv_err' || ev.kind == 'send_err';
      String? targetPath;
      if (ev.kind == 'recv_ok') {
        if (ev.savedPaths.length == 1) {
          targetPath = ev.savedPaths.first;
        } else if ((Platform.isWindows || Platform.isLinux) && recvDirPath.isNotEmpty) {
          targetPath = recvDirPath;
        }
      }
      await NativeBridge.showSystemNotification(
        title: ev.title,
        body: ev.body,
        isError: isError,
        path: targetPath,
        receiveFolderUri: receiveFolderUri,
        receiveCompleted: ev.kind == 'recv_ok',
      );
    }
    onEventToast?.call(ev, showReceiveLocation ? receiveFolderUri : null);
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _nicTimer?.cancel();
    _automaticUpdateTimer?.cancel();
    super.dispose();
  }
}
