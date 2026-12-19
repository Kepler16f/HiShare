enum LiquidGlassMode {
  off,
  standard,
  ultra;

  bool get enabled => this != LiquidGlassMode.off;

  static LiquidGlassMode fromName(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'off':
      case 'none':
      case 'false':
        return LiquidGlassMode.off;
      case 'ultra':
        return LiquidGlassMode.ultra;
      case 'standard':
      case 'true':
      default:
        return LiquidGlassMode.standard;
    }
  }
}

class SavedDevice {
  final String id;
  final String name;
  final String originalName;
  final String host;
  final int port;
  final String kind;
  final bool customName;
  final int savedAtMs;

  const SavedDevice({
    required this.id,
    required this.name,
    this.originalName = '',
    required this.host,
    required this.port,
    required this.kind,
    this.customName = false,
    required this.savedAtMs,
  });

  factory SavedDevice.fromJson(Map<String, dynamic> j) {
    final name = (j['name'] ?? '').toString().trim();
    final orig = (j['originalName'] ?? '').toString().trim();
    final custom = j['customName'] == true;
    return SavedDevice(
      id: (j['id'] ?? '').toString().trim(),
      name: name,
      originalName: orig.isNotEmpty ? orig : (custom ? '' : name),
      host: (j['host'] ?? '').toString().trim(),
      port: (j['port'] as num?)?.toInt() ?? 5684,
      kind: (j['kind'] ?? 'unknown').toString(),
      customName: custom,
      savedAtMs: (j['savedAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'originalName': originalName,
        'host': host,
        'port': port,
        'kind': kind,
        'customName': customName,
        'savedAtMs': savedAtMs,
      };

  SavedDevice copyWith({
    String? id,
    String? name,
    String? originalName,
    String? host,
    int? port,
    String? kind,
    bool? customName,
    int? savedAtMs,
  }) {
    return SavedDevice(
      id: id ?? this.id,
      name: name ?? this.name,
      originalName: originalName ?? this.originalName,
      host: host ?? this.host,
      port: port ?? this.port,
      kind: kind ?? this.kind,
      customName: customName ?? this.customName,
      savedAtMs: savedAtMs ?? this.savedAtMs,
    );
  }

  bool matchesExactId(PeerDevice peer) {
    return id.isNotEmpty && peer.id.isNotEmpty && id == peer.id;
  }

  bool matchesName(PeerDevice peer) {
    final peerName = peer.name.trim().toLowerCase();
    if (peerName.isEmpty) return false;
    final kindCompatible =
        kind == 'unknown' || peer.kind == 'unknown' || kind == peer.kind;
    if (!kindCompatible) return false;
    final orig = originalName.trim().toLowerCase();
    if (orig.isNotEmpty && orig == peerName) return true;
    if (!customName) {
      final n = name.trim().toLowerCase();
      if (n.isNotEmpty && n == peerName) return true;
    }
    return false;
  }

  bool matchesHost(PeerDevice peer) {
    return host.isNotEmpty && peer.host.isNotEmpty && host == peer.host;
  }

  bool matchesPeer(PeerDevice peer) {
    return matchesExactId(peer) || matchesName(peer) || matchesHost(peer);
  }

  String get displayName => name.isNotEmpty ? name : host;

  String get kindLabel {
    switch (kind) {
      case 'phone':
        return '手机';
      case 'android':
        return 'Android 设备';
      case 'tablet':
        return '平板 / iPad';
      case 'computer':
        return '电脑 / HiShare';
      default:
        return '互传设备';
    }
  }
}

class PeerDevice {
  final String id;
  final String shortId;
  final String name;
  final String host;
  final int port;
  final String kind;
  final bool online;
  final bool accepts;
  final int seenSecsAgo;

  const PeerDevice({
    required this.id,
    required this.shortId,
    required this.name,
    required this.host,
    required this.port,
    required this.kind,
    required this.online,
    required this.accepts,
    required this.seenSecsAgo,
  });

  factory PeerDevice.fromJson(Map<String, dynamic> j) {
    return PeerDevice(
      id: (j['id'] ?? '').toString(),
      shortId: (j['short_id'] ?? '').toString(),
      name: (j['name'] ?? '未知设备').toString(),
      host: (j['host'] ?? '').toString(),
      port: (j['port'] as num?)?.toInt() ?? 5684,
      kind: (j['kind'] ?? 'unknown').toString(),
      online: j['online'] == true,
      accepts: j['accepts'] == true,
      seenSecsAgo: (j['seen_secs_ago'] as num?)?.toInt() ?? 0,
    );
  }

  String get kindLabel {
    switch (kind) {
      case 'phone':
        return '手机';
      case 'android':
        return 'Android 设备';
      case 'tablet':
        return '平板 / iPad';
      case 'computer':
        return 'HiShare / 电脑端';
      default:
        return '互传设备';
    }
  }
}

class IncomingShare {
  final int id;
  final String peerIp;
  final String peerName;
  final int fileCount;
  final int folders;
  final int totalBytes;
  final int remainingSecs;
  final int written;

  const IncomingShare({
    required this.id,
    required this.peerIp,
    required this.peerName,
    required this.fileCount,
    required this.folders,
    required this.totalBytes,
    required this.remainingSecs,
    required this.written,
  });

  factory IncomingShare.fromJson(Map<String, dynamic> j) {
    return IncomingShare(
      id: (j['id'] as num?)?.toInt() ?? 0,
      peerIp: (j['peer_ip'] ?? '').toString(),
      peerName: (j['peer_name'] ?? '').toString(),
      fileCount: (j['file_count'] as num?)?.toInt() ?? 0,
      folders: (j['folders'] as num?)?.toInt() ?? 0,
      totalBytes: (j['total_bytes'] as num?)?.toInt() ?? 0,
      remainingSecs: (j['remaining_secs'] as num?)?.toInt() ?? 0,
      written: (j['written'] as num?)?.toInt() ?? 0,
    );
  }
}

class ActiveTransfer {
  final bool outgoing;
  final String target;
  final String label;
  final int files;
  final int written;
  final int total;
  final int speedKb;
  final int state;

  const ActiveTransfer({
    required this.outgoing,
    required this.target,
    required this.label,
    required this.files,
    required this.written,
    required this.total,
    required this.speedKb,
    required this.state,
  });

  factory ActiveTransfer.fromJson(Map<String, dynamic> j) {
    return ActiveTransfer(
      outgoing: j['outgoing'] == true,
      target: (j['target'] ?? '').toString(),
      label: (j['label'] ?? '').toString(),
      files: (j['files'] as num?)?.toInt() ?? 0,
      written: (j['written'] as num?)?.toInt() ?? 0,
      total: (j['total'] as num?)?.toInt() ?? 0,
      speedKb: (j['speed_kb'] as num?)?.toInt() ?? 0,
      state: (j['state'] as num?)?.toInt() ?? 0,
    );
  }

  double? get progress => total > 0 ? (written / total).clamp(0.0, 1.0) : null;

  String get speedLabel {
    if (speedKb <= 0) return '计算中...';
    if (speedKb >= 1024) {
      return '${(speedKb / 1024.0).toStringAsFixed(1)} MB/s';
    }
    return '$speedKb KB/s';
  }

  String get stateLabel {
    switch (state) {
      case 0:
        return '准备中';
      case 1:
        return outgoing ? '等待对方接受' : '等待确认';
      case 2:
        return outgoing ? '发送中' : '接收中';
      default:
        return '处理中';
    }
  }
}

class CoreEvent {
  final String kind;
  final String title;
  final String body;
  final List<String> savedPaths;
  final String? clipText;
  final int timestampMs;
  final int? receiveId;
  final int bytes;

  const CoreEvent({
    required this.kind,
    required this.title,
    required this.body,
    required this.savedPaths,
    required this.clipText,
    required this.timestampMs,
    this.receiveId,
    this.bytes = 0,
  });

  factory CoreEvent.fromJson(Map<String, dynamic> j) {
    final rawPaths = j['saved_paths'];
    final paths = rawPaths is List
        ? rawPaths.map((e) => e.toString()).toList()
        : const <String>[];
    return CoreEvent(
      kind: (j['kind'] ?? 'info').toString(),
      title: (j['title'] ?? '').toString(),
      body: (j['body'] ?? '').toString(),
      savedPaths: paths,
      clipText: j['clip_text']?.toString(),
      timestampMs: (j['timestamp_ms'] as num?)?.toInt() ?? 0,
      receiveId: (j['receive_id'] as num?)?.toInt(),
      bytes: (j['bytes'] as num?)?.toInt() ?? 0,
    );
  }
}

class PendingP2pRequest {
  final int id;
  final String ssid;
  final String passphrase;
  final String goIp;

  const PendingP2pRequest({
    required this.id,
    required this.ssid,
    required this.passphrase,
    required this.goIp,
  });

  factory PendingP2pRequest.fromJson(Map<String, dynamic> j) {
    return PendingP2pRequest(
      id: (j['id'] as num?)?.toInt() ?? 0,
      ssid: (j['ssid'] ?? '').toString(),
      passphrase: (j['passphrase'] ?? '').toString(),
      goIp: (j['go_ip'] ?? '192.168.49.1').toString(),
    );
  }
}

class EngineSnapshot {
  final bool running;
  final int port;
  final int udpPort;
  final int udpBoundPort;
  final bool udpFallback;
  final String deviceName;
  final String destDir;
  final bool autoAccept;
  final bool campusMode;
  final List<String> probeIps;
  final List<String> probeSubnets;
  final bool deepScanActive;
  final String deepScanPrefix;
  final int deepScanDone;
  final int deepScanTotal;
  final List<String> localIps;
  final String identityShort;
  final List<PeerDevice> peers;
  final IncomingShare? pendingConfirm;
  final List<IncomingShare> incoming;
  final PendingP2pRequest? pendingP2p;
  final int p2pDisconnectSeq;
  final List<ActiveTransfer> activeTransfers;
  final List<CoreEvent> events;

  const EngineSnapshot({
    required this.running,
    required this.port,
    required this.udpPort,
    required this.udpBoundPort,
    required this.udpFallback,
    required this.deviceName,
    required this.destDir,
    required this.autoAccept,
    required this.campusMode,
    required this.probeIps,
    required this.probeSubnets,
    required this.deepScanActive,
    required this.deepScanPrefix,
    required this.deepScanDone,
    required this.deepScanTotal,
    required this.localIps,
    required this.identityShort,
    required this.peers,
    required this.pendingConfirm,
    this.incoming = const [],
    this.pendingP2p,
    this.p2pDisconnectSeq = 0,
    required this.activeTransfers,
    required this.events,
  });

  factory EngineSnapshot.empty() => const EngineSnapshot(
        running: false,
        port: 5684,
        udpPort: 5684,
        udpBoundPort: 5684,
        udpFallback: false,
        deviceName: 'hAshare',
        destDir: '',
        autoAccept: false,
        campusMode: false,
        probeIps: [],
        probeSubnets: [],
        deepScanActive: false,
        deepScanPrefix: '',
        deepScanDone: 0,
        deepScanTotal: 0,
        localIps: [],
        identityShort: '',
        peers: [],
        pendingConfirm: null,
        pendingP2p: null,
        p2pDisconnectSeq: 0,
        activeTransfers: [],
        events: [],
      );

  factory EngineSnapshot.fromJson(Map<String, dynamic> j) {
    final rawPeers = (j['peers'] as List?) ?? const [];
    final rawTransfers = (j['active_transfers'] as List?) ?? const [];
    final rawEvents = (j['events'] as List?) ?? const [];
    final rawIps = (j['local_ips'] as List?) ?? const [];
    final rawProbeIps = (j['probe_ips'] as List?) ?? const [];
    final rawProbeSubnets = (j['probe_subnets'] as List?) ?? const [];
    final confirmMap = j['pending_confirm'];
    final p2pMap = j['pending_p2p'];

    final peers = rawPeers
        .whereType<Map<String, dynamic>>()
        .map(PeerDevice.fromJson)
        .toList()
      ..sort((a, b) {
        if (a.online != b.online) return a.online ? -1 : 1;
        final nameCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        if (nameCmp != 0) return nameCmp;
        return a.host.compareTo(b.host);
      });

    return EngineSnapshot(
      running: j['running'] == true,
      port: (j['port'] as num?)?.toInt() ?? 5684,
      udpPort: (j['udp_port'] as num?)?.toInt() ?? 5684,
      udpBoundPort: (j['udp_bound_port'] as num?)?.toInt() ?? 0,
      udpFallback: j['udp_fallback'] == true,
      deviceName: (j['device_name'] ?? 'hAshare').toString(),
      destDir: (j['dest_dir'] ?? '').toString(),
      autoAccept: j['auto_accept'] == true,
      campusMode: j['campus_mode'] != false,
      probeIps: rawProbeIps.map((e) => e.toString()).toList(),
      probeSubnets: rawProbeSubnets.map((e) => e.toString()).toList(),
      deepScanActive: j['deep_scan_active'] == true,
      deepScanPrefix: (j['deep_scan_prefix'] ?? '').toString(),
      deepScanDone: (j['deep_scan_done'] as num?)?.toInt() ?? 0,
      deepScanTotal: (j['deep_scan_total'] as num?)?.toInt() ?? 0,
      localIps: rawIps.map((e) => e.toString()).toList(),
      identityShort: (j['identity_short'] ?? '').toString(),
      peers: peers,
      pendingConfirm: confirmMap is Map<String, dynamic>
          ? IncomingShare.fromJson(confirmMap)
          : null,
      incoming: ((j['incoming'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(IncomingShare.fromJson)
          .toList(),
      pendingP2p: p2pMap is Map<String, dynamic>
          ? PendingP2pRequest.fromJson(p2pMap)
          : null,
      p2pDisconnectSeq: (j['p2p_disconnect_seq'] as num?)?.toInt() ?? 0,
      activeTransfers: rawTransfers
          .whereType<Map<String, dynamic>>()
          .map(ActiveTransfer.fromJson)
          .toList(),
      events: rawEvents
          .whereType<Map<String, dynamic>>()
          .map(CoreEvent.fromJson)
          .toList(),
    );
  }
}

class HistoryRecord {
  final String time;
  final String direction;
  final String peer;
  final String status;
  final String count;
  final String size;
  final String elapsed;
  final String speed;
  final String files;
  final String note;

  const HistoryRecord({
    required this.time,
    required this.direction,
    required this.peer,
    required this.status,
    required this.count,
    required this.size,
    required this.elapsed,
    required this.speed,
    required this.files,
    required this.note,
  });

  factory HistoryRecord.fromJson(Map<String, dynamic> j) {
    return HistoryRecord(
      time: (j['time'] ?? '').toString(),
      direction: (j['direction'] ?? '').toString(),
      peer: (j['peer'] ?? '').toString(),
      status: (j['status'] ?? '').toString(),
      count: (j['count'] ?? '').toString(),
      size: (j['size'] ?? '').toString(),
      elapsed: (j['elapsed'] ?? '').toString(),
      speed: (j['speed'] ?? '').toString(),
      files: (j['files'] ?? '').toString(),
      note: (j['note'] ?? '').toString(),
    );
  }

  bool get isSend => direction == '发送';
  bool get isOk => status == '成功';
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
