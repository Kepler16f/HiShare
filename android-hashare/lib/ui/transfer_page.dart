import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'liquid_glass.dart';

class TransferPage extends StatefulWidget {
  final AppController controller;
  final bool useTwoColumn;
  final bool hasBottomBar;
  final double hingeGap;

  const TransferPage({
    super.key,
    required this.controller,
    required this.useTwoColumn,
    required this.hasBottomBar,
    this.hingeGap = 16,
  });

  @override
  State<TransferPage> createState() => _TransferPageState();
}

class _TransferPageState extends State<TransferPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  Future<void> _showRenameDialog() async {
    final ctrl =
        TextEditingController(text: widget.controller.snapshot.deviceName);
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
    final hostCtrl = TextEditingController();
    final portCtrl = TextEditingController(text: '5684');
    final target = await showDialog<(String, int)>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('直连 IP 发送'),
        content: Column(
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
          ],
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
                Navigator.pop(ctx, (ip, port));
              }
            },
            child: const Text('选择文件并发送'),
          ),
        ],
      ),
    );
    if (target != null && mounted) {
      final err = await widget.controller.sendToPeer(
        host: target.$1,
        port: target.$2,
      );
      if (err != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      }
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
                    style: Theme.of(ctx)
                        .textTheme
                        .bodySmall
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
                            avatar: const Icon(Icons.travel_explore_rounded,
                                size: 16),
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
                                  fontSize: 12, fontFamily: 'monospace'),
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
                                  fontSize: 12, fontFamily: 'monospace'),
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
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

    final bottomPad = widget.hasBottomBar ? 112.0 : 24.0;

    if (widget.useTwoColumn) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
          widget.hasBottomBar ? 16 : 8,
          8,
          16,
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
                  ],
                  if (snap.activeTransfers.isNotEmpty) ...[
                    _buildSectionHeader(
                        context, '正在传输', Icons.swap_vert_rounded),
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
            padding: EdgeInsets.fromLTRB(16, 8, 16, bottomPad),
            children: [
              _buildHeroCard(context, snap),
              const SizedBox(height: 14),
              if (widget.controller.pendingSharedFiles.isNotEmpty) ...[
                _buildPendingShareBanner(context),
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
                  context, snap, onlinePeers, offlinePeers),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildDeviceListWidgets(
    BuildContext context,
    EngineSnapshot snap,
    List<PeerDevice> onlinePeers,
    List<PeerDevice> offlinePeers,
  ) {
    final cs = Theme.of(context).colorScheme;
    return [
      Row(
        children: [
          _buildPulseDot(cs, snap.running),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              onlinePeers.isEmpty
                  ? '正在搜索附近设备'
                  : '附近可互传设备 (${onlinePeers.length})',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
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
      if (onlinePeers.isEmpty)
        _buildEmptyDiscoveryCard(context, snap.running, snap.campusMode)
      else
        for (final p in onlinePeers) ...[
          _buildPeerCard(context, p),
          const SizedBox(height: 10),
        ],
      if (offlinePeers.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(
          '最近见过 / 未开启接收 (${offlinePeers.length})',
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: cs.onSurfaceVariant,
              ),
        ),
        const SizedBox(height: 8),
        for (final p in offlinePeers) ...[
          _buildPeerCard(context, p),
          const SizedBox(height: 8),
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

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: running
              ? const [Color(0xFF0A58FF), Color(0xFF157BFF), Color(0xFF00BDD6)]
              : const [Color(0xFF3E4A5E), Color(0xFF283142)],
        ),
        border: Border.all(
          width: 1.2,
          color: Colors.white.withValues(alpha: 0.28),
        ),
        boxShadow: [
          BoxShadow(
            color: (running ? const Color(0xFF0A58FF) : Colors.black)
                .withValues(alpha: 0.24),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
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
          const SizedBox(height: 12),
          InkWell(
            onTap: _showRenameDialog,
            borderRadius: BorderRadius.circular(12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    snap.deviceName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.2,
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
          const SizedBox(height: 4),
          Text(
            ipText,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.86),
              fontSize: 13,
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(height: 16),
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
                onTap: () => widget.controller.setAutoAccept(!snap.autoAccept),
              ),
              if (snap.campusMode)
                _HeroActionChip(
                  icon: Icons.travel_explore_rounded,
                  label: (snap.probeIps.length + snap.probeSubnets.length) == 0
                      ? '校园网 IP 探测'
                      : 'IP 探测 (${snap.probeIps.length + snap.probeSubnets.length})',
                  highlighted: false,
                  onTap: _showCampusProbeDialog,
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
    );
  }

  Widget _buildPendingShareBanner(BuildContext context) {
    final files = widget.controller.pendingSharedFiles;
    final cs = Theme.of(context).colorScheme;
    final preview = files
        .take(2)
        .map((p) => p.split(RegExp(r'[/\\]')).last)
        .join('、');
    final suffix = files.length > 2 ? ' 等 ${files.length} 个文件' : '';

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
                  '已从系统分享待发送 ${files.length} 个文件',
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
            tooltip: '取消待发文件',
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 8),
        Text(
          title,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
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
    return AnimatedBuilder(
      animation: _pulseCtrl,
      builder: (_, __) {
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
    );
  }

  Widget _buildTransferCard(BuildContext context, ActiveTransfer t) {
    final cs = Theme.of(context).colorScheme;
    final pct = t.progress;

    return LiquidGlassCard(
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
            child: LinearProgressIndicator(
              value: pct,
              minHeight: 7,
            ),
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
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: cs.primary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPeerCard(BuildContext context, PeerDevice peer) {
    final cs = Theme.of(context).colorScheme;
    final IconData deviceIcon;
    switch (peer.kind) {
      case 'phone':
        deviceIcon = Icons.smartphone_rounded;
        break;
      case 'tablet':
        deviceIcon = Icons.tablet_mac_rounded;
        break;
      case 'computer':
        deviceIcon = Icons.laptop_windows_rounded;
        break;
      default:
        deviceIcon = Icons.devices_other_rounded;
    }

    return LiquidGlassCard(
      borderRadius: 20,
      child: InkWell(
        onTap: peer.online ? () => _onTapPeer(peer) : null,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: (peer.online ? cs.primary : cs.outline)
                      .withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  deviceIcon,
                  color: peer.online ? cs.primary : cs.outline,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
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
                        fontSize: 15.5,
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
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: (peer.online ? Colors.green : cs.outline)
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            peer.online
                                ? peer.kindLabel
                                : (peer.accepts ? '离线' : '未开分享'),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: peer.online
                                  ? Colors.green.shade600
                                  : cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                        Text(
                          peer.host,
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
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: peer.online ? () => _onTapPeer(peer) : null,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  widget.controller.pendingSharedFiles.isNotEmpty
                      ? '立即发送'
                      : '发文件',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyDiscoveryCard(
      BuildContext context, bool running, bool campusMode) {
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
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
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
      color: highlighted
          ? Colors.white
          : Colors.white.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: highlighted ? const Color(0xFF0A58FF) : Colors.white,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: highlighted ? const Color(0xFF0A58FF) : Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
