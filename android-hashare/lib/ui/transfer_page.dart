import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'liquid_glass.dart';
import 'pair_sheet.dart';

class TransferPage extends StatefulWidget {
  final AppController controller;
  final bool useTwoColumn;
  final bool hasBottomBar;
  final double hingeGap;
  final bool active;
  final bool compact;

  const TransferPage({
    super.key,
    this.active = true,
    required this.controller,
    required this.useTwoColumn,
    required this.hasBottomBar,
    this.hingeGap = 16,
    this.compact = false,
  });

  @override
  State<TransferPage> createState() => _TransferPageState();
}

class _TransferPageState extends State<TransferPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  bool _showInactivePeers = false;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    if ((Platform.isWindows || Platform.isLinux)) {
      HardwareKeyboard.instance.addHandler(_handleShortcut);
    }
    if (!(Platform.isWindows || Platform.isLinux)) {
      _pulseCtrl.repeat();
    }
  }

  @override
  void dispose() {
    if ((Platform.isWindows || Platform.isLinux)) {
      HardwareKeyboard.instance.removeHandler(_handleShortcut);
    }
    _pulseCtrl.dispose();
    super.dispose();
  }

  Future<void> _showRenameDialog() async {
    final ctrl = TextEditingController(
      text: widget.controller.snapshot.deviceName,
    );
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('修改本机名称'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 32,
          decoration: const InputDecoration(
            hintText: '对端设备看到的名称',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (res != null && res.trim().isNotEmpty) {
      await widget.controller.updateDeviceName(res.trim());
    }
  }

  Future<void> _showDirectIpDialog() async {
    final nameCtrl = TextEditingController();
    final hostCtrl = TextEditingController();
    final portCtrl = TextEditingController(text: '5684');
    var saveToMyDevices = true;
    final target = await showDialog<(String, String, int, bool)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocalState) => AlertDialog(
          title: const Text('直连 IP 发送'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '支持直连 Windows HiShare、其他 hAshare 或已开启分享的局域网设备。',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: hostCtrl,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '目标 IP 地址',
                    hintText: '例如 192.168.1.20',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: portCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '端口（HiShare / hAshare 默认 5684）',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtrl,
                  maxLength: 32,
                  decoration: const InputDecoration(
                    labelText: '设备备注名（可选）',
                    hintText: '例如 我的 Windows 电脑',
                    border: OutlineInputBorder(),
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: saveToMyDevices,
                  onChanged: (v) =>
                      setLocalState(() => saveToMyDevices = v ?? true),
                  title: const Text('同时保存到「我的设备」'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final ip = hostCtrl.text.trim();
                final port = int.tryParse(portCtrl.text.trim()) ?? 5684;
                if (ip.isNotEmpty) {
                  Navigator.pop(ctx, (
                    nameCtrl.text.trim(),
                    ip,
                    port,
                    saveToMyDevices,
                  ));
                }
              },
              child: const Text('选择文件并发送'),
            ),
          ],
        ),
      ),
    );
    if (target != null && mounted) {
      if (target.$4) {
        await widget.controller.saveOrUpdateDevice(
          name: target.$1.isEmpty ? target.$2 : target.$1,
          host: target.$2,
          port: target.$3,
          customName: target.$1.isNotEmpty,
        );
      }
      final err = await widget.controller.sendToPeer(
        host: target.$2,
        port: target.$3,
      );
      if (err != null && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(err)));
      }
    }
  }

  Future<void> _showSaveDeviceDialog({SavedDevice? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final hostCtrl = TextEditingController(text: existing?.host ?? '');
    final portCtrl = TextEditingController(
      text: (existing?.port ?? 5684).toString(),
    );
    var kind = existing?.kind ?? 'computer';
    if (!['phone', 'tablet', 'computer', 'unknown'].contains(kind)) {
      kind = 'unknown';
    }

    final saved = await showDialog<(String, String, int, String)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocalState) => AlertDialog(
          title: Text(existing == null ? '添加到我的设备' : '编辑已保存设备'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: existing == null,
                  maxLength: 32,
                  decoration: const InputDecoration(
                    labelText: '设备名称 / 备注',
                    hintText: '例如 我的笔记本 / 鸿蒙平板',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: hostCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'IPv4 地址',
                    hintText: '例如 10.195.12.88 或 192.168.1.20',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: portCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'TCP 端口（默认 5684）',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                Text('设备类型', style: Theme.of(ctx).textTheme.labelMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final item in const [
                      ('computer', '电脑', Icons.laptop_windows_rounded),
                      ('phone', '手机', Icons.smartphone_rounded),
                      ('tablet', '平板', Icons.tablet_mac_rounded),
                      ('unknown', '其他', Icons.devices_other_rounded),
                    ])
                      ChoiceChip(
                        avatar: Icon(item.$3, size: 16),
                        label: Text(item.$2),
                        selected: kind == item.$1,
                        onSelected: (_) => setLocalState(() => kind = item.$1),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final host = hostCtrl.text.trim();
                if (host.isEmpty) return;
                final port = int.tryParse(portCtrl.text.trim()) ?? 5684;
                final name = nameCtrl.text.trim().isEmpty
                    ? host
                    : nameCtrl.text.trim();
                Navigator.pop(ctx, (name, host, port, kind));
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (saved != null && mounted) {
      await widget.controller.saveOrUpdateDevice(
        existing: existing,
        id: existing?.id ?? '',
        name: saved.$1,
        host: saved.$2,
        port: saved.$3,
        kind: saved.$4,
        customName: true,
      );
    }
  }

  Future<void> _showCampusProbeDialog() async {
    final ipCtrl = TextEditingController();
    final suggested = widget.controller.suggestedCrossSubnets();
    final added = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('跨网段 / IP 单播探测'),
        content: AnimatedBuilder(
          animation: widget.controller,
          builder: (ctx, _) {
            final snap = widget.controller.snapshot;
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '支持输入单 IP（如 10.195.12.88）、/24 网段（如 10.195.12）或 /16 大网段（如 10.195）进行跨网段单播扫描；点 × 删除的 /24 标签会永久停止扫描，除非手动重新输入。',
                    style: Theme.of(ctx).textTheme.bodySmall
                        ?.copyWith(height: 1.45),
                  ),
                  if (suggested.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      '一键跨网段深度扫描：',
                      style: Theme.of(ctx).textTheme.labelMedium,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final s in suggested)
                          ActionChip(
                            avatar: const Icon(
                              Icons.travel_explore_rounded,
                              size: 16,
                            ),
                            label: Text('扫 $s.*.*'),
                            onPressed: () => Navigator.pop(ctx, s),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: ipCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '目标 IP 或网段前缀',
                      hintText: '如 10.195 或 10.195.12 或 10.195.12.88',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (snap.probeSubnets.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      '已记忆的跨段 /24 网段（刷新自动扫）：',
                      style: Theme.of(ctx).textTheme.labelMedium,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final sub in snap.probeSubnets)
                          InputChip(
                            label: Text(
                              sub,
                              style: const TextStyle(
                                fontSize: 12,
                                fontFamily: 'monospace',
                              ),
                            ),
                            onDeleted: () =>
                                widget.controller.removeProbeSubnet(sub),
                          ),
                      ],
                    ),
                  ],
                  if (snap.probeIps.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      '已保存的单 IP 探测目标：',
                      style: Theme.of(ctx).textTheme.labelMedium,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final ip in snap.probeIps)
                          InputChip(
                            label: Text(
                              ip,
                              style: const TextStyle(
                                fontSize: 12,
                                fontFamily: 'monospace',
                              ),
                            ),
                            onDeleted: () =>
                                widget.controller.removeProbeIp(ip),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            );
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, ipCtrl.text.trim()),
            icon: const Icon(Icons.travel_explore_rounded, size: 18),
            label: const Text('开始探测'),
          ),
        ],
      ),
    );
    if (added != null && added.isNotEmpty && mounted) {
      final err = widget.controller.addProbeTarget(added);
      if (err != null && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(err)));
      }
    }
  }

  Future<void> _onTapPeer(PeerDevice peer) async {
    final err = await widget.controller.sendToPeer(
      host: peer.host,
      port: peer.port,
      recipientId: peer.id,
    );
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final snap = widget.controller.snapshot;
    final onlinePeers = snap.peers.where((p) => p.online).toList();
    final offlinePeers = snap.peers.where((p) => !p.online).toList();

    final bottomPad = widget.hasBottomBar
        ? 104.0
        : (widget.compact ? 12.0 : 24.0);

    if (widget.useTwoColumn) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
          widget.hasBottomBar ? 20 : 8,
          widget.compact ? 2 : 8,
          20,
          0,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 5,
              child: ListView(
                padding: EdgeInsets.only(bottom: bottomPad),
                children: [
                  _buildHeroCard(context, snap),
                  const SizedBox(height: 14),
                  if (widget.controller.pendingSharedFiles.isNotEmpty) ...[
                    _buildPendingShareBanner(context),
                    const SizedBox(height: 14),
                  ] else if ((Platform.isWindows || Platform.isLinux)) ...[
                    _buildDesktopDropHint(context),
                    const SizedBox(height: 14),
                  ],
                  if (widget.controller.importingSharedFiles ||
                      widget.controller.sharedImportError != null) ...[
                    _buildSharedImportStatus(context),
                    const SizedBox(height: 14),
                  ],
                  if (snap.activeTransfers.isNotEmpty) ...[
                    _buildSectionHeader(
                      context,
                      '正在传输',
                      Icons.swap_vert_rounded,
                    ),
                    const SizedBox(height: 8),
                    for (final t in snap.activeTransfers) ...[
                      _buildTransferCard(context, t),
                      const SizedBox(height: 10),
                    ],
                  ],
                ],
              ),
            ),
            SizedBox(width: widget.hingeGap),
            Expanded(
              flex: 6,
              child: RefreshIndicator(
                onRefresh: () async {
                  widget.controller.triggerRefresh();
                  await Future.delayed(const Duration(milliseconds: 450));
                },
                child: ListView(
                  padding: EdgeInsets.only(bottom: bottomPad),
                  children: _buildDeviceListWidgets(
                    context,
                    snap,
                    onlinePeers,
                    offlinePeers,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: RefreshIndicator(
          onRefresh: () async {
            widget.controller.triggerRefresh();
            await Future.delayed(const Duration(milliseconds: 450));
          },
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, 8, 20, bottomPad),
            children: [
              _buildHeroCard(context, snap),
              const SizedBox(height: 14),
              if (widget.controller.pendingSharedFiles.isNotEmpty) ...[
                _buildPendingShareBanner(context),
                const SizedBox(height: 14),
              ],
              if (widget.controller.importingSharedFiles ||
                  widget.controller.sharedImportError != null) ...[
                _buildSharedImportStatus(context),
                const SizedBox(height: 14),
              ],
              if (snap.activeTransfers.isNotEmpty) ...[
                _buildSectionHeader(context, '正在传输', Icons.swap_vert_rounded),
                const SizedBox(height: 8),
                for (final t in snap.activeTransfers) ...[
                  _buildTransferCard(context, t),
                  const SizedBox(height: 10),
                ],
                const SizedBox(height: 6),
              ],
              ..._buildDeviceListWidgets(
                context,
                snap,
                onlinePeers,
                offlinePeers,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _onTapSavedDevice(SavedDevice dev, PeerDevice? live) async {
    final host = (live != null && live.host.isNotEmpty) ? live.host : dev.host;
    final port = (live != null && live.port > 0) ? live.port : dev.port;
    final err = await widget.controller.sendToPeer(
      host: host,
      port: port,
      fingerprint: widget.controller.paired[dev.id]?.key,
      recipientId: dev.id.isEmpty ? live?.id : dev.id,
    );
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  bool _handleShortcut(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyV ||
        !HardwareKeyboard.instance.isControlPressed ||
        !HardwareKeyboard.instance.isShiftPressed ||
        ModalRoute.of(context)?.isCurrent != true ||
        !widget.active) {
      return false;
    }
    _clipboard();
    return true;
  }

  Future<void> _clipboard() async {
    ClipboardData? data;
    try {
      data = await Clipboard.getData(Clipboard.kTextPlain);
    } on PlatformException {
      widget.controller.onBannerMessage?.call('无法读取剪贴板，请检查权限', true);
      return;
    }
    if (!mounted) return;
    final text = data?.text;
    if ((Platform.isWindows || Platform.isLinux) &&
        (text == null || text.isEmpty)) {
      widget.controller.onBannerMessage?.call('请先复制文本或链接', true);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('发送剪贴板'),
        content: Text(
          text == null || text.isEmpty ? '尝试读取剪贴板图片，添加后请选择接收设备。' : text,
          maxLines: 7,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('加入待发送'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await widget.controller.stageClipboard(
        text == null || text.isEmpty ? null : text,
      );
    }
  }

  List<Widget> _buildDeviceListWidgets(
    BuildContext context,
    EngineSnapshot snap,
    List<PeerDevice> onlinePeers,
    List<PeerDevice> offlinePeers,
  ) {
    final cs = Theme.of(context).colorScheme;
    final saved = [...widget.controller.savedDevices];
    int rank(SavedDevice d) =>
        widget.controller.findLivePeerForSaved(d)?.online == true ? 0 : 1;
    saved.sort((a, b) => rank(a).compareTo(rank(b)));
    final nearbyOnline = onlinePeers
        .where((p) => !widget.controller.isDeviceSaved(p))
        .toList();
    final nearbyOffline = offlinePeers
        .where((p) => !widget.controller.isDeviceSaved(p))
        .toList();

    return [
      if (widget.controller.queue.isNotEmpty) ...[
        LiquidGlassCard(
          child: ExpansionTile(
            leading: Icon(Icons.queue_rounded, color: cs.primary),
            title: Text('等待发送 · ${widget.controller.queue.length}'),
            children: [
              for (final job in widget.controller.queue)
                ListTile(
                  title: Text(
                    job.paths.first.split(RegExp(r'[/\\]')).last,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text('${job.paths.length} 项 → ${job.host}'),
                  trailing: IconButton(
                    tooltip: '移出队列',
                    icon: const Icon(Icons.close),
                    onPressed: () => widget.controller.removeQueued(job),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
      for (final job in widget.controller.failedSends)
        LiquidGlassCard(
          child: ListTile(
            leading: Icon(Icons.error_outline, color: cs.error),
            title: Text(
              '发送至 ${job.host} 失败',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              job.paths.first.split('/').last,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () => widget.controller.retry(job),
                  child: const Text('重试'),
                ),
                IconButton(
                  tooltip: '移除任务',
                  onPressed: () => widget.controller.discardFailure(job),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
        ),
      Row(
        children: [
          Icon(Icons.star_rounded, size: 19, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              saved.isEmpty ? '我的设备' : '我的设备 (${saved.length})',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          TextButton.icon(
            onPressed: () => _showSaveDeviceDialog(),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('添加'),
          ),
        ],
      ),
      const SizedBox(height: 6),
      if (saved.isEmpty) ...[
        LiquidGlassCard(
          borderRadius: 18,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(
                Icons.bookmark_border_rounded,
                size: 20,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '点击下方设备旁的星标可保存常用设备，支持跨网段一键探测与直连',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: cs.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
      ] else ...[
        LayoutBuilder(
          builder: (context, box) {
            final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
            final columns = ((box.maxWidth + 12) / (260 * scale.clamp(1, 2)))
                .floor()
                .clamp(1, 3);
            final width = (box.maxWidth - 12 * (columns - 1)) / columns;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final dev in saved)
                  SizedBox(
                    width: width,
                    child: _saved(
                      context,
                      dev,
                      widget.controller.findLivePeerForSaved(dev),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 18),
      ],
      Row(
        children: [
          _buildPulseDot(cs, snap.running),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              nearbyOnline.isEmpty
                  ? (saved.isNotEmpty && onlinePeers.isNotEmpty
                        ? '附近其他设备'
                        : '正在搜索附近设备')
                  : '附近可互传设备 (${nearbyOnline.length})',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          if (snap.campusMode)
            TextButton.icon(
              onPressed: () {
                final err = widget.controller.startFullSearch();
                if (err != null && mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text(err)));
                }
              },
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                foregroundColor: snap.deepScanActive ? cs.error : cs.primary,
              ),
              icon: Icon(
                snap.deepScanActive
                    ? Icons.stop_circle_outlined
                    : Icons.search_rounded,
                size: 18,
              ),
              label: Text(snap.deepScanActive ? '停止' : '搜索'),
            ),
          TextButton.icon(
            onPressed: widget.controller.triggerRefresh,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('刷新'),
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (snap.campusMode && snap.deepScanActive) ...[
        _buildDeepScanCard(context, snap),
        const SizedBox(height: 10),
      ],
      if (nearbyOnline.isEmpty)
        if (saved.isNotEmpty && onlinePeers.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
            child: Text(
              '当前在线设备均已保存在「我的设备」中',
              style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
            ),
          )
        else
          _buildEmptyDiscoveryCard(context, snap.running, snap.campusMode)
      else
        for (final p in nearbyOnline) ...[
          KeyedSubtree(
            key: ValueKey('peer:${p.id.isNotEmpty ? p.id : p.host}'),
            child: _buildPeerCard(context, p),
          ),
          const SizedBox(height: 10),
        ],
      if (nearbyOffline.isNotEmpty) ...[
        const SizedBox(height: 10),
        LiquidGlassCard(
          borderRadius: 16,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () =>
                setState(() => _showInactivePeers = !_showInactivePeers),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                children: [
                  Icon(
                    Icons.visibility_off_outlined,
                    size: 17,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '未开启接收 / 仅联系人可见或已离线 (${nearbyOffline.length})',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    _showInactivePeers
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_showInactivePeers) ...[
          const SizedBox(height: 8),
          for (final p in nearbyOffline) ...[
            KeyedSubtree(
              key: ValueKey('peer:${p.id.isNotEmpty ? p.id : p.host}'),
              child: _buildPeerCard(context, p),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ],
    ];
  }

  Widget _buildDeepScanCard(BuildContext context, EngineSnapshot snap) {
    final cs = Theme.of(context).colorScheme;
    final total = snap.deepScanTotal > 0 ? snap.deepScanTotal : 1;
    final pct = (snap.deepScanDone / total).clamp(0.0, 1.0);
    return LiquidGlassCard(
      borderRadius: 18,
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.travel_explore_rounded, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '正在跨网段扫描 ${snap.deepScanPrefix}（${snap.deepScanDone}/${snap.deepScanTotal} 子段）',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
              TextButton(
                onPressed: widget.controller.stopDeepScan,
                style: TextButton.styleFrom(foregroundColor: cs.error),
                child: const Text('停止'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: pct, minHeight: 5),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroCard(BuildContext context, EngineSnapshot snap) {
    final running = snap.running;
    final ipText = snap.localIps.isEmpty
        ? '未检测到局域网 Wi-Fi'
        : snap.localIps.join(' · ');

    final c = widget.controller;
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFADC7FF) : const Color(0xFF3154A1);
    final actions = <(IconData, String, VoidCallback)>[
      (Icons.qr_code_rounded, '扫码连接', () => showPairSheet(context, c)),
      (Icons.content_paste_rounded, '剪贴板', _clipboard),
      (Icons.lan_outlined, '直连 IP', _showDirectIpDialog),
      if (snap.campusMode) (Icons.radar_rounded, '探测', _showCampusProbeDialog),
      if (!Platform.isAndroid)
        (Icons.folder_outlined, '文件夹', c.pickFoldersForPending),
    ];
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: ink.withValues(alpha: .18)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF20335A), Color(0xFF182544), Color(0xFF182039)]
              : const [Color(0xFFE4EFFF), Color(0xFFF2F5FF), Color(0xFFECEAFF)],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: _showRenameDialog,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: running
                                  ? const Color(0xff34be93)
                                  : cs.outline,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            running ? '互传已开启' : '互传已关闭',
                            style: TextStyle(
                              color: ink,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text.rich(
                        TextSpan(
                          text: snap.deviceName.isEmpty
                              ? '我的设备'
                              : snap.deviceName,
                          children: [
                            WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: Icon(
                                  Icons.edit_outlined,
                                  size: 16,
                                  color: ink,
                                ),
                              ),
                            ),
                          ],
                        ),
                        style: TextStyle(
                          color: cs.onSurface,
                          fontWeight: FontWeight.w700,
                          fontSize: 19,
                          height: 1.28,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Switch(value: running, onChanged: c.toggleService),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SelectableText(
                ipText,
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              InkWell(
                onTap: () => c.setAutoAccept(!snap.autoAccept),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    snap.autoAccept
                        ? '全部自动接收'
                        : c.trusted.isEmpty
                        ? '接收需确认'
                        : '仅信任设备自动接收',
                    style: TextStyle(
                      color: ink,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          Divider(color: ink.withValues(alpha: .18), height: 18),
          LayoutBuilder(
            builder: (context, box) {
              final maxColumns =
                  (box.maxWidth / MediaQuery.textScalerOf(context).scale(68))
                      .floor()
                      .clamp(1, actions.length);
              final columns =
                  maxColumns < actions.length &&
                      actions.length == 4 &&
                      maxColumns == 3
                  ? 2
                  : maxColumns;
              return Wrap(
                runSpacing: 8,
                children: [
                  for (final action in actions)
                    SizedBox(
                      width: box.maxWidth / columns,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: action.$3,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(action.$1, size: 23, color: ink),
                              const SizedBox(height: 5),
                              Text(
                                action.$2,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: cs.onSurface,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopDropHint(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LiquidGlassCard(
      borderRadius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.drive_folder_upload_rounded,
              size: 20,
              color: cs.primary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '拖拽文件或文件夹到窗口发送',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                ),
                const SizedBox(height: 2),
                Text(
                  '也可直接点击右侧设备卡片选择文件，或点击上方「选择文件夹」',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSharedImportStatus(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (controller.importingSharedFiles) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 6),
          const Text('正在暂存分享文件…'),
        ],
        if (controller.sharedImportError case final message?)
          Text(message, style: TextStyle(color: theme.colorScheme.error)),
      ],
    );
  }

  Widget _buildPendingShareBanner(BuildContext context) {
    final files = widget.controller.pendingSharedFiles;
    final cs = Theme.of(context).colorScheme;
    final preview = files
        .take(2)
        .map((p) => p.split(RegExp(r'[/\\]')).last)
        .join('、');
    final suffix = files.length > 2 ? ' 等 ${files.length} 个项目' : '';

    return LiquidGlassCard(
      borderRadius: 20,
      tint: cs.primaryContainer,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Icon(Icons.file_present_rounded, color: cs.onPrimaryContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  (Platform.isWindows || Platform.isLinux)
                      ? '待发送 ${files.length} 个项目（点击设备发送）'
                      : '待发送 ${files.length} 个项目',
                  style: TextStyle(
                    color: cs.onPrimaryContainer,
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$preview$suffix — 请点击设备发送',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cs.onPrimaryContainer.withValues(alpha: 0.85),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: widget.controller.clearPendingShared,
            icon: Icon(Icons.close_rounded, color: cs.onPrimaryContainer),
            tooltip: '取消待发项目',
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(
    BuildContext context,
    String title,
    IconData icon,
  ) {
    return Row(
      children: [
        Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 8),
        Text(
          title,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
      ],
    );
  }

  Widget _buildPulseDot(ColorScheme cs, bool running) {
    if (!running) {
      return Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: cs.outlineVariant,
          shape: BoxShape.circle,
        ),
      );
    }
    if ((Platform.isWindows || Platform.isLinux)) {
      return SizedBox(
        width: 24,
        height: 24,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: cs.primary.withValues(alpha: 0.22),
              ),
            ),
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: cs.primary,
              ),
            ),
          ],
        ),
      );
    }
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _pulseCtrl,
        builder: (_, _) {
          final v = _pulseCtrl.value;
          return SizedBox(
            width: 24,
            height: 24,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 10 + 14 * v,
                  height: 10 + 14 * v,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: cs.primary.withValues(alpha: (1 - v) * 0.4),
                  ),
                ),
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: cs.primary,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildTransferCard(BuildContext context, ActiveTransfer t) {
    final cs = Theme.of(context).colorScheme;
    final pct = t.progress;

    return FadeSlideIn(
      child: LiquidGlassCard(
        borderRadius: 20,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: (t.outgoing ? cs.primary : cs.tertiary)
                      .withValues(alpha: 0.16),
                  child: Icon(
                    t.outgoing ? Icons.upload_rounded : Icons.download_rounded,
                    color: t.outgoing ? cs.primary : cs.tertiary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${t.stateLabel} · ${t.target}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      Text(
                        t.label.isEmpty ? '正在协商通道...' : t.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      widget.controller.cancelActiveTransfer(t.outgoing),
                  style: TextButton.styleFrom(foregroundColor: cs.error),
                  child: const Text('取消'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: pct == null
                  ? const LinearProgressIndicator()
                  : TweenAnimationBuilder<double>(
                      tween: Tween(end: pct),
                      duration: Duration(
                        milliseconds: MediaQuery.disableAnimationsOf(context)
                            ? 0
                            : 260,
                      ),
                      builder: (_, value, _) =>
                          LinearProgressIndicator(value: value, minHeight: 7),
                    ),
            ),
            if (t.speedKb > 0 && !MediaQuery.disableAnimationsOf(context))
              _SpeedGraph(
                key: ValueKey((t.outgoing, t.target)),
                speed: t.speedKb,
              ),
            if (pct != null)
              Text(
                '${(pct * 100).toStringAsFixed(1)}% · ${t.files} 个文件${t.speedKb > 0 && t.total > t.written ? " · 预计剩余 ${((t.total - t.written) / (1024 * t.speedKb)).ceil()} 秒" : ""}',
              ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  t.total > 0
                      ? '${formatBytes(t.written)} / ${formatBytes(t.total)}'
                      : '准备传输...',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                Text(
                  t.speedLabel,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: cs.primary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  IconData _deviceIconFor(String kind) {
    switch (kind) {
      case 'phone':
        return Icons.smartphone_rounded;
      case 'tablet':
        return Icons.tablet_mac_rounded;
      case 'computer':
        return Icons.laptop_windows_rounded;
      default:
        return Icons.devices_other_rounded;
    }
  }

  Widget _buildDeviceBadge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.visible,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ),
    );
  }

  Widget _saved(BuildContext context, SavedDevice dev, PeerDevice? live) {
    final online = live?.online == true;
    final cs = Theme.of(context).colorScheme;
    final kind = live?.kind ?? dev.kind;
    final color = kind == 'computer'
        ? cs.primary
        : kind == 'tablet'
        ? cs.tertiary
        : cs.secondary;
    final pin = widget.controller.paired[dev.id];
    void manage() => _manage(dev, live);
    return LiquidGlassCard(
      borderRadius: 20,
      child: InkWell(
        onTap: () => _onTapSavedDevice(dev, live),
        onLongPress: manage,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 10, 10, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(_deviceIconFor(kind), color: color, size: 23),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      online ? '●  在线' : '○  离线',
                      style: TextStyle(
                        fontSize: 12,
                        color: online
                            ? const Color(0xff18ad83)
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (pin != null)
                    Icon(
                      Icons.verified_user_outlined,
                      color: cs.primary,
                      size: 17,
                    ),
                  IconButton(
                    tooltip: '管理设备',
                    onPressed: manage,
                    icon: const Icon(Icons.more_horiz),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                dev.displayName,
                softWrap: true,
                style: TextStyle(
                  fontSize: 16,
                  height: 1.3,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      live?.host ?? dev.host,
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    widget.controller.pendingSharedFiles.isNotEmpty
                        ? '发送'
                        : online
                        ? '选文件'
                        : '直连',
                    style: TextStyle(
                      color: cs.primary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 16,
                    color: cs.primary,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _manage(SavedDevice dev, PeerDevice? live) async {
    final c = widget.controller;
    final pin = c.paired[dev.id];
    final action = await showModalBottomSheet<String>(
      context: context,
      constraints: const BoxConstraints(maxWidth: 464),
      backgroundColor: Colors.transparent,
      elevation: 0,
      showDragHandle: false,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        top: false,
        minimum: const EdgeInsets.all(12),
        child: GlassMenuSurface(
          child: _DeviceMenu(
            name: dev.displayName,
            icon: _deviceIconFor(live?.kind ?? dev.kind),
            address: '${live?.host ?? dev.host}:${live?.port ?? dev.port}',
            online: live?.online == true,
            code: pin?.code,
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'send':
        await _onTapSavedDevice(dev, live);
      case 'ping':
        c.pingSavedDevice(dev);
      case 'edit':
        await _showSaveDeviceDialog(existing: dev);
      case 'forget':
        c.forgetPair(dev.id);
      case 'remove':
        await c.removeSavedDevice(dev);
    }
  }

  Widget _buildPeerCard(BuildContext context, PeerDevice peer) {
    final cs = Theme.of(context).colorScheme;
    final deviceIcon = _deviceIconFor(peer.kind);
    final saved = widget.controller.isDeviceSaved(peer);

    return FadeSlideIn(
      child: PressScale(
        onTap: peer.online ? () {} : null,
        child: LiquidGlassCard(
          borderRadius: 20,
          child: InkWell(
            onTap: peer.online ? () => _onTapPeer(peer) : null,
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: widget.compact ? 10 : 14,
              ),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: (peer.online ? cs.primary : cs.outline).withValues(
                        alpha: 0.14,
                      ),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      deviceIcon,
                      color: peer.online ? cs.primary : cs.outline,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          peer.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                            color: peer.online
                                ? cs.onSurface
                                : cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _buildDeviceBadge(
                              peer.online
                                  ? peer.kindLabel
                                  : (peer.accepts ? '暂时离线' : '未开接收 / 仅联系人'),
                              peer.online
                                  ? Colors.green.shade600
                                  : cs.onSurfaceVariant,
                            ),
                            Text(
                              peer.host,
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: saved ? '移出我的设备' : '保存到我的设备',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => widget.controller.toggleSavePeer(peer),
                    icon: Icon(
                      saved ? Icons.star_rounded : Icons.star_outline_rounded,
                      size: 21,
                      color: saved
                          ? Colors.amber.shade600
                          : cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 2),
                  FilledButton.tonal(
                    onPressed: peer.online ? () => _onTapPeer(peer) : null,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(
                      widget.controller.pendingSharedFiles.isNotEmpty
                          ? '立即发送'
                          : '发文件',
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyDiscoveryCard(
    BuildContext context,
    bool running,
    bool campusMode,
  ) {
    final cs = Theme.of(context).colorScheme;
    return LiquidGlassCard(
      borderRadius: 22,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      child: Column(
        children: [
          Icon(
            running ? Icons.sensors_rounded : Icons.sensors_off_rounded,
            size: 42,
            color: running ? cs.primary : cs.outline,
          ),
          const SizedBox(height: 12),
          Text(
            running ? '暂未发现附近设备' : '服务已关闭，请先开启开关',
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            campusMode
                ? '请确保本机与鸿蒙手机、iPad（鸿蒙星河互联）、Windows HiShare 或其他 hAshare 设备连接在同一 Wi-Fi 下，且对端已开启分享。可使用「搜索」或「IP 探测」跨网段查找设备。'
                : '请确保本机与鸿蒙手机、iPad（鸿蒙星河互联）、Windows HiShare 或其他 hAshare 设备连接在同一 Wi-Fi 下，且对端已开启分享。若在校园网跨网段环境，可在「设置 → 高级设置」中开启校园网跨网段支持。',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: cs.onSurfaceVariant,
              fontSize: 12.5,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _SpeedGraph extends StatefulWidget {
  final int speed;
  const _SpeedGraph({super.key, required this.speed});
  @override
  State<_SpeedGraph> createState() => _SpeedGraphState();
}

class _SpeedGraphState extends State<_SpeedGraph> {
  final samples = <int>[];
  DateTime last = DateTime(0);
  @override
  void didUpdateWidget(_SpeedGraph oldWidget) {
    super.didUpdateWidget(oldWidget);
    final now = DateTime.now();
    if (now.difference(last).inMilliseconds < 400) return;
    last = now;
    if (samples.length >= 32) samples.removeAt(0);
    samples.add(widget.speed);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 32,
    width: double.infinity,
    child: CustomPaint(
      painter: _SpeedLine(
        List.of(samples),
        Theme.of(context).colorScheme.primary,
      ),
    ),
  );
}

class _SpeedLine extends CustomPainter {
  final List<int> samples;
  final Color color;
  _SpeedLine(this.samples, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    if (samples.length < 2) return;
    final peak = samples.reduce((a, b) => a > b ? a : b);
    final path = Path();
    for (var i = 0; i < samples.length; i++) {
      final x = size.width * (32 - samples.length + i) / 31;
      final y = size.height - 4 - (size.height - 8) * samples[i] / peak;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_SpeedLine oldDelegate) => true;
}

class _DeviceMenu extends StatelessWidget {
  const _DeviceMenu({
    required this.name,
    required this.icon,
    required this.address,
    required this.online,
    required this.code,
  });

  final String name, address;
  final IconData icon;
  final bool online;
  final String? code;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final muted = cs.onSurface.withValues(alpha: .73);
    final status = online ? cs.primary : muted;
    void choose(String key) => Navigator.pop(context, key);
    Widget secondary(String key, IconData icon, String label) =>
        FilledButton.tonalIcon(
          onPressed: () => choose(key),
          icon: Icon(icon, size: 18),
          label: Text(label),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            minimumSize: const Size(0, 48),
            foregroundColor: cs.onSurface,
            backgroundColor: cs.primary.withValues(alpha: .1),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        );
    final ping = secondary('ping', Icons.radar_rounded, '探测设备');
    final edit = secondary('edit', Icons.edit_outlined, '编辑设备');

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: cs.onSurface.withValues(alpha: .2),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(icon, color: cs.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: theme.textTheme.titleMedium?.copyWith(
                        height: 1.3,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 10,
                      runSpacing: 3,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          online ? '● 在线' : '○ 离线',
                          style: TextStyle(color: status, fontSize: 12),
                        ),
                        Text(
                          address,
                          style: TextStyle(
                            color: muted,
                            fontSize: 12,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (code != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                children: [
                  Icon(
                    Icons.verified_user_outlined,
                    color: cs.primary,
                    size: 16,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '公钥 $code',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: () => choose('send'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(Icons.send_rounded, size: 18),
            label: const Text('发送文件'),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (ctx, box) {
              if (box.maxWidth <
                  100 + MediaQuery.textScalerOf(ctx).scale(120)) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [ping, const SizedBox(height: 8), edit],
                );
              }
              return Row(
                children: [
                  Expanded(child: ping),
                  const SizedBox(width: 10),
                  Expanded(child: edit),
                ],
              );
            },
          ),
          Divider(height: 24, color: cs.onSurface.withValues(alpha: .1)),
          if (code != null)
            TextButton.icon(
              onPressed: () => choose('forget'),
              icon: const Icon(Icons.shield_outlined, size: 18),
              label: const Text('解除配对和信任'),
            ),
          TextButton.icon(
            onPressed: () => choose('remove'),
            style: TextButton.styleFrom(foregroundColor: cs.error),
            icon: const Icon(Icons.delete_outline_rounded, size: 19),
            label: const Text('移出我的设备'),
          ),
        ],
      ),
    );
  }
}
