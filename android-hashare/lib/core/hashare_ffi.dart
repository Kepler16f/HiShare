import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'models.dart';

typedef _FreeStringNative = Void Function(Pointer<Utf8>);
typedef _FreeStringDart = void Function(Pointer<Utf8>);

typedef _InitNative = Int32 Function(
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Int64,
);
typedef _InitDart = int Function(
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  int,
);

typedef _StrArgNative = Int32 Function(Pointer<Utf8>);
typedef _StrArgDart = int Function(Pointer<Utf8>);

typedef _IntArgNative = Int32 Function(Int32);
typedef _IntArgDart = int Function(int);

typedef _U16ArgNative = Int32 Function(Uint16);
typedef _U16ArgDart = int Function(int);

typedef _NoArgNative = Int32 Function();
typedef _NoArgDart = int Function();

typedef _RespondConfirmNative = Int32 Function(Uint64, Int32);
typedef _RespondConfirmDart = int Function(int, int);

typedef _CompleteP2pNative = Int32 Function(
  Uint64,
  Int32,
  Pointer<Utf8>,
  Pointer<Utf8>,
);
typedef _CompleteP2pDart = int Function(int, int, Pointer<Utf8>, Pointer<Utf8>);

typedef _SendFilesNative = Int32 Function(Pointer<Utf8>, Uint16, Pointer<Utf8>);
typedef _SendFilesDart = int Function(Pointer<Utf8>, int, Pointer<Utf8>);

typedef _GetStrNative = Pointer<Utf8> Function();
typedef _GetStrDart = Pointer<Utf8> Function();

class HaShareFfi {
  static HaShareFfi? _instance;

  late final DynamicLibrary _lib;
  late final _FreeStringDart _freeString;
  late final _InitDart _init;
  late final _StrArgDart _setNics;
  late final _StrArgDart _setDeviceName;
  late final _StrArgDart _setDestDir;
  late final _IntArgDart _setAutoAccept;
  late final _U16ArgDart _setUdpPort;
  late final _U16ArgDart _startService;
  late final _NoArgDart _stopService;
  late final _NoArgDart _triggerScan;
  late final _IntArgDart _setCampusMode;
  late final _StrArgDart _probeIp;
  _StrArgDart? _pingIp;
  late final _StrArgDart _removeProbeIp;
  late final _StrArgDart _removeProbeSubnet;
  late final _StrArgDart _startDeepScan;
  late final _NoArgDart _stopDeepScan;
  late final _RespondConfirmDart _respondConfirm;
  late final _CompleteP2pDart _completeP2p;
  late final _NoArgDart _cancelRecv;
  late final _NoArgDart _cancelSend;
  late final _SendFilesDart _sendFiles;
  late final _GetStrDart _pollState;
  late final _GetStrDart _getHistory;
  late final _NoArgDart _clearHistory;

  HaShareFfi._() {
    if (Platform.isLinux) {
      _lib = DynamicLibrary.open(
        '${File(Platform.resolvedExecutable).parent.path}/lib/libhashare_core.so',
      );
    } else if (Platform.isAndroid) {
      _lib = DynamicLibrary.open('libhashare_core.so');
    } else if (Platform.isWindows) {
      _lib = DynamicLibrary.open('hashare_core.dll');
    } else {
      _lib = DynamicLibrary.process();
    }

    _freeString = _lib.lookupFunction<_FreeStringNative, _FreeStringDart>(
      'hashare_free_string',
    );
    _init = _lib.lookupFunction<_InitNative, _InitDart>('hashare_init');
    _setNics = _lib.lookupFunction<_StrArgNative, _StrArgDart>(
      'hashare_set_nics',
    );
    _setDeviceName = _lib.lookupFunction<_StrArgNative, _StrArgDart>(
      'hashare_set_device_name',
    );
    _setDestDir = _lib.lookupFunction<_StrArgNative, _StrArgDart>(
      'hashare_set_dest_dir',
    );
    _setAutoAccept = _lib.lookupFunction<_IntArgNative, _IntArgDart>(
      'hashare_set_auto_accept',
    );
    _setUdpPort = _lib.lookupFunction<_U16ArgNative, _U16ArgDart>(
      'hashare_set_udp_port',
    );
    _startService = _lib.lookupFunction<_U16ArgNative, _U16ArgDart>(
      'hashare_start_service',
    );
    _stopService = _lib.lookupFunction<_NoArgNative, _NoArgDart>(
      'hashare_stop_service',
    );
    _triggerScan = _lib.lookupFunction<_NoArgNative, _NoArgDart>(
      'hashare_trigger_scan',
    );
    _setCampusMode = _lib.lookupFunction<_IntArgNative, _IntArgDart>(
      'hashare_set_campus_mode',
    );
    _probeIp = _lib.lookupFunction<_StrArgNative, _StrArgDart>(
      'hashare_probe_ip',
    );
    try {
      _pingIp = _lib.lookupFunction<_StrArgNative, _StrArgDart>(
        'hashare_ping_ip',
      );
    } catch (_) {
      _pingIp = null;
    }
    _removeProbeIp = _lib.lookupFunction<_StrArgNative, _StrArgDart>(
      'hashare_remove_probe_ip',
    );
    _removeProbeSubnet = _lib.lookupFunction<_StrArgNative, _StrArgDart>(
      'hashare_remove_probe_subnet',
    );
    _startDeepScan = _lib.lookupFunction<_StrArgNative, _StrArgDart>(
      'hashare_start_deep_scan',
    );
    _stopDeepScan = _lib.lookupFunction<_NoArgNative, _NoArgDart>(
      'hashare_stop_deep_scan',
    );
    _respondConfirm = _lib
        .lookupFunction<_RespondConfirmNative, _RespondConfirmDart>(
          'hashare_respond_confirm',
        );
    _completeP2p = _lib.lookupFunction<_CompleteP2pNative, _CompleteP2pDart>(
      'hashare_complete_p2p',
    );
    _cancelRecv = _lib.lookupFunction<_NoArgNative, _NoArgDart>(
      'hashare_cancel_recv',
    );
    _cancelSend = _lib.lookupFunction<_NoArgNative, _NoArgDart>(
      'hashare_cancel_send',
    );
    _sendFiles = _lib.lookupFunction<_SendFilesNative, _SendFilesDart>(
      'hashare_send_files',
    );
    _pollState = _lib.lookupFunction<_GetStrNative, _GetStrDart>(
      'hashare_poll_state',
    );
    _getHistory = _lib.lookupFunction<_GetStrNative, _GetStrDart>(
      'hashare_get_history',
    );
    _clearHistory = _lib.lookupFunction<_NoArgNative, _NoArgDart>(
      'hashare_clear_history',
    );
  }

  static HaShareFfi get instance => _instance ??= HaShareFfi._();

  String _consumeString(Pointer<Utf8> ptr) {
    if (ptr == nullptr) return '{}';
    try {
      return ptr.toDartString();
    } finally {
      _freeString(ptr);
    }
  }

  int init({
    required String dataDir,
    required String destDir,
    required String deviceName,
    required int tzOffsetSecs,
  }) {
    final pData = dataDir.toNativeUtf8();
    final pDest = destDir.toNativeUtf8();
    final pName = deviceName.toNativeUtf8();
    try {
      return _init(pData, pDest, pName, tzOffsetSecs);
    } finally {
      calloc.free(pData);
      calloc.free(pDest);
      calloc.free(pName);
    }
  }

  int setNics(List<Map<String, String>> nics) {
    final p = jsonEncode(nics).toNativeUtf8();
    try {
      return _setNics(p);
    } finally {
      calloc.free(p);
    }
  }

  int setDeviceName(String name) {
    final p = name.toNativeUtf8();
    try {
      return _setDeviceName(p);
    } finally {
      calloc.free(p);
    }
  }

  int setDestDir(String destDir) {
    final p = destDir.toNativeUtf8();
    try {
      return _setDestDir(p);
    } finally {
      calloc.free(p);
    }
  }

  int setAutoAccept(bool enabled) => _setAutoAccept(enabled ? 1 : 0);

  int setUdpPort(int port) => _setUdpPort(port);

  int startService({int port = 5684}) => _startService(port);

  int stopService() => _stopService();

  int triggerScan() => _triggerScan();

  int setCampusMode(bool enabled) => _setCampusMode(enabled ? 1 : 0);

  int probeIp(String ip) {
    final p = ip.toNativeUtf8();
    try {
      return _probeIp(p);
    } finally {
      calloc.free(p);
    }
  }

  int pingIp(String ip) {
    final fn = _pingIp;
    if (fn == null) return 0;
    final p = ip.toNativeUtf8();
    try {
      return fn(p);
    } finally {
      calloc.free(p);
    }
  }

  int removeProbeIp(String ip) {
    final p = ip.toNativeUtf8();
    try {
      return _removeProbeIp(p);
    } finally {
      calloc.free(p);
    }
  }

  int removeProbeSubnet(String prefix) {
    final p = prefix.toNativeUtf8();
    try {
      return _removeProbeSubnet(p);
    } finally {
      calloc.free(p);
    }
  }

  int startDeepScan(String prefix) {
    final p = prefix.toNativeUtf8();
    try {
      return _startDeepScan(p);
    } finally {
      calloc.free(p);
    }
  }

  int stopDeepScan() => _stopDeepScan();

  int respondConfirm(int confirmId, bool accept) =>
      _respondConfirm(confirmId, accept ? 1 : 0);

  int completeP2p({
    required int reqId,
    required bool ok,
    required String localIp,
    required String error,
  }) {
    final pIp = localIp.toNativeUtf8();
    final pErr = error.toNativeUtf8();
    try {
      return _completeP2p(reqId, ok ? 1 : 0, pIp, pErr);
    } finally {
      calloc.free(pIp);
      calloc.free(pErr);
    }
  }

  int cancelRecv() => _cancelRecv();

  int cancelSend() => _cancelSend();

  void classify(bool enabled) {
    _lib.lookupFunction<_IntArgNative, _IntArgDart>('hashare_classify')(
      enabled ? 1 : 0,
    );
  }

  void setSavedHosts(Iterable<String> hosts) {
    if (!Platform.isWindows && !Platform.isLinux) return;
    final data = jsonEncode(hosts.toList()).toNativeUtf8();
    try {
      final rc = _lib.lookupFunction<_StrArgNative, _StrArgDart>(
        'hashare_set_saved_hosts',
      )(data);
      if (rc != 0) throw StateError('同步已保存设备失败');
    } finally {
      malloc.free(data);
    }
  }

  void setTrusted(Iterable<String> keys) {
    final data = jsonEncode(keys.toList()).toNativeUtf8();
    try {
      final rc = _lib.lookupFunction<_StrArgNative, _StrArgDart>(
        'hashare_set_trusted',
      )(data);
      if (rc != 0) throw StateError('可信公钥无效');
    } finally {
      malloc.free(data);
    }
  }

  int sendFiles({
    String? pin,
    String? recipientId,
    required String host,
    required int port,
    required List<String> paths,
  }) {
    final pHost = host.toNativeUtf8();
    final pPaths = jsonEncode(
      pin == null && recipientId == null
          ? paths
          : {'paths': paths, 'pin': ?pin, 'recipient_id': ?recipientId},
    ).toNativeUtf8();
    try {
      return _sendFiles(pHost, port, pPaths);
    } finally {
      calloc.free(pHost);
      calloc.free(pPaths);
    }
  }

  String pollStateRaw() => _consumeString(_pollState());

  EngineSnapshot pollState() {
    final raw = pollStateRaw();
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return EngineSnapshot.fromJson(map);
  }

  List<HistoryRecord> getHistory() {
    final raw = _consumeString(_getHistory());
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .whereType<Map<String, dynamic>>()
        .map(HistoryRecord.fromJson)
        .toList();
  }

  bool deleteHistory(Set<String> rows) {
    final raw = jsonEncode(rows.toList()).toNativeUtf8();
    try {
      return _lib.lookupFunction<_StrArgNative, _StrArgDart>(
            'hashare_delete_history',
          )(raw) ==
          0;
    } on ArgumentError {
      return false;
    } finally {
      malloc.free(raw);
    }
  }

  int clearHistory() => _clearHistory();
}
