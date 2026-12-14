import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'liquid_glass.dart';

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
    final err = await widget.controller.sendToPeer(host: host, port: port);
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
    if ((Platform.isWindows || Platform.isLinux) && (text == null || text.isEmpty)) {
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
      if (Platform.isAndroid || (Platform.isWindows || Platform.isLinux))
        Align(
          alignment: Alignment.centerLeft,
          child: ActionChip(
            avatar: const Icon(Icons.content_paste_rounded, size: 18),
            label: Text((Platform.isWindows || Platform.isLinux) ? '发送剪贴板 · Ctrl+Shift+V' : '发送剪贴板'),
            onPressed: _clipboard,
          ),
        ),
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
        SizedBox(
          height: widget.compact ? 100 : 126,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: saved.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, i) {
              final dev = saved[i];
              final live = widget.controller.findLivePeerForSaved(dev);
              final online = live?.online == true;
              return SizedBox(
                width: 152,
                child: LiquidGlassCard(
                  child: InkWell(
                    onTap: () => _onTapSavedDevice(dev, live),
                    onLongPress: () => showModalBottomSheet<void>(
                      context: context,
                      builder: (ctx) => SafeArea(
                        child: _buildSavedDeviceCard(ctx, dev, live),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                _deviceIconFor(live?.kind ?? dev.kind),
                                color: cs.primary,
                              ),
                              const Spacer(),
                              IconButton(
                                tooltip: '管理设备',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.more_horiz),
                                onPressed: () => showModalBottomSheet<void>(
                                  context: context,
                                  builder: (ctx) => SafeArea(
                                    child: _buildSavedDeviceCard(
                                      ctx,
                                      dev,
                                      live,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Text(
                            dev.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            online ? '● 在线' : '○ 离线 · 可直连',
                            style: TextStyle(
                              fontSize: 12,
                              color: online ? cs.primary : cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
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

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: running
              ? const [Color(0xFF3B5BFF), Color(0xFF5A78FF)]
              : const [Color(0xFF3A4150), Color(0xFF282D39)],
        ),
        boxShadow: [
          BoxShadow(
            color: (running ? const Color(0xFF3B5BFF) : Colors.black)
                .withValues(alpha: 0.18),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      padding: EdgeInsets.all(widget.compact ? 14 : 20),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          running
                              ? Icons.wifi_tethering_rounded
                              : Icons.wifi_off_rounded,
                          color: Colors.white,
                          size: 15,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            running ? '监听中 · 端口 ${snap.port}' : '服务已暂停',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Switch(
                  value: running,
                  activeThumbColor: Colors.white,
                  activeTrackColor: Colors.white.withValues(alpha: 0.38),
                  inactiveThumbColor: Colors.white70,
                  onChanged: widget.controller.toggleService,
                ),
              ],
            ),
            SizedBox(height: widget.compact ? 6 : 12),
            InkWell(
              onTap: _showRenameDialog,
              borderRadius: BorderRadius.circular(12),
              hoverColor: Colors.white.withValues(alpha: 0.12),
              splashColor: Colors.white.withValues(alpha: 0.22),
              highlightColor: Colors.white.withValues(alpha: 0.16),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        snap.deviceName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: widget.compact ? 19 : 24,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.edit_rounded,
                      color: Colors.white.withValues(alpha: 0.85),
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              ipText,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.86),
                fontSize: 13,
                fontFamily: 'monospace',
              ),
            ),
            SizedBox(height: widget.compact ? 10 : 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _HeroActionChip(
                  icon: snap.autoAccept
                      ? Icons.bolt_rounded
                      : Icons.verified_user_outlined,
                  label: snap.autoAccept ? '自动接收：开' : '自动接收：关',
                  highlighted: snap.autoAccept,
                  onTap: () =>
                      widget.controller.setAutoAccept(!snap.autoAccept),
                ),
                if (snap.campusMode)
                  _HeroActionChip(
                    icon: Icons.travel_explore_rounded,
                    label:
                        (snap.probeIps.length + snap.probeSubnets.length) == 0
                        ? '校园网 IP 探测'
                        : 'IP 探测 (${snap.probeIps.length + snap.probeSubnets.length})',
                    highlighted: false,
                    onTap: _showCampusProbeDialog,
                  ),
                if ((Platform.isWindows || Platform.isLinux))
                  _HeroActionChip(
                    icon: Icons.folder_copy_outlined,
                    label: '选择文件夹',
                    highlighted: false,
                    onTap: widget.controller.pickFoldersForPending,
                  ),
                _HeroActionChip(
                  icon: Icons.lan_rounded,
                  label: '直连 IP 发送',
                  highlighted: false,
                  onTap: _showDirectIpDialog,
                ),
              ],
            ),
          ],
        ),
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

  Widget _buildSavedDeviceCard(
    BuildContext context,
    SavedDevice dev,
    PeerDevice? live,
  ) {
    final cs = Theme.of(context).colorScheme;
    final online = live?.online == true;
    final shareOff = live != null && !live.online && !live.accepts;
    final host = (live != null && live.host.isNotEmpty) ? live.host : dev.host;
    final kind = (live != null && live.kind != 'unknown')
        ? live.kind
        : dev.kind;

    final Color badgeColor = online
        ? Colors.green.shade600
        : (shareOff ? Colors.amber.shade700 : cs.onSurfaceVariant);
    final String badgeText = online
        ? '在线 · ${dev.kindLabel}'
        : (shareOff ? '未开分享' : '离线 · 可直连');

    return FadeSlideIn(
      child: PressScale(
        onTap: () {},
        child: LiquidGlassCard(
          borderRadius: 20,
          child: InkWell(
            onTap: () => _onTapSavedDevice(dev, live),
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: widget.compact ? 10 : 13,
              ),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: (online ? cs.primary : cs.outline).withValues(
                        alpha: 0.14,
                      ),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      _deviceIconFor(kind),
                      color: online ? cs.primary : cs.onSurfaceVariant,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                dev.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15.5,
                                  color: cs.onSurface,
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Icon(
                              Icons.star_rounded,
                              size: 15,
                              color: Colors.amber.shade600,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _buildDeviceBadge(badgeText, badgeColor),
                            Text(
                              host,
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
                  const SizedBox(width: 6),
                  FilledButton.tonal(
                    onPressed: () => _onTapSavedDevice(dev, live),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(
                      widget.controller.pendingSharedFiles.isNotEmpty
                          ? '立即发送'
                          : (online ? '发文件' : '直连发'),
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                  SizedBox(
                    width: 30,
                    height: 36,
                    child: PopupMenuButton<String>(
                      padding: EdgeInsets.zero,
                      tooltip: '更多操作',
                      icon: Icon(
                        Icons.more_vert_rounded,
                        size: 20,
                        color: cs.onSurfaceVariant,
                      ),
                      onSelected: (action) {
                        if (action == 'probe') {
                          widget.controller.pingSavedDevice(dev);
                        } else if (action == 'edit') {
                          _showSaveDeviceDialog(existing: dev);
                        } else if (action == 'remove') {
                          widget.controller.removeSavedDevice(dev);
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'probe',
                          child: Row(
                            children: [
                              Icon(Icons.radar_rounded, size: 18),
                              SizedBox(width: 10),
                              Text('单播探测'),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'edit',
                          child: Row(
                            children: [
                              Icon(Icons.edit_outlined, size: 18),
                              SizedBox(width: 10),
                              Text('编辑设备'),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'remove',
                          child: Row(
                            children: [
                              Icon(Icons.delete_outline_rounded, size: 18),
                              SizedBox(width: 10),
                              Text('移出我的设备'),
                            ],
                          ),
                        ),
                      ],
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

class _HeroActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool highlighted;
  final VoidCallback onTap;

  const _HeroActionChip({
    required this.icon,
    required this.label,
    required this.highlighted,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: highlighted ? Colors.white : Colors.white.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        hoverColor: highlighted
            ? AppPalette.accent.withValues(alpha: 0.08)
            : Colors.white.withValues(alpha: 0.14),
        splashColor: highlighted
            ? AppPalette.accent.withValues(alpha: 0.16)
            : Colors.white.withValues(alpha: 0.24),
        highlightColor: highlighted
            ? AppPalette.accent.withValues(alpha: 0.10)
            : Colors.white.withValues(alpha: 0.16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: highlighted ? const Color(0xFF3B5BFF) : Colors.white,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: highlighted ? const Color(0xFF3B5BFF) : Colors.white,
                ),
              ),
            ],
          ),
        ),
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
