import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/app_controller.dart';
import '../core/native_bridge.dart';
import '../core/pairing.dart';

Future<void> showPairSheet(
  BuildContext context,
  AppController controller,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 470),
    builder: (_) => _PairPanel(controller),
  );
}

class _PairPanel extends StatefulWidget {
  const _PairPanel(this.controller);
  final AppController controller;
  @override
  State<_PairPanel> createState() => _PairPanelState();
}

class _PairPanelState extends State<_PairPanel> {
  String? preferred;
  String? message;
  bool busy = false;

  Future<void> importCard({bool paste = false, bool gallery = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    final c = widget.controller;
    try {
      final text = paste
          ? (await Clipboard.getData(Clipboard.kTextPlain))?.text
          : await NativeBridge.scanPair(gallery);
      if (!mounted) return;
      if (text == null && !paste) return;
      final card = PairCard.parse(text ?? '');
      if (card == null || card.key == c.snapshot.pairingKey) {
        setState(
          () => message = card == null ? '这不是有效的 hAshare 局域网配对码' : '不能配对本机',
        );
        return;
      }
      bool checked = false, auto = false;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => AlertDialog(
            title: const Text('核对接收设备'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(card.name),
                Text('${card.host}:${card.port}'),
                const SizedBox(height: 12),
                Text(card.code, style: Theme.of(ctx).textTheme.titleMedium),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('已当面核对两端公钥校验码一致'),
                  value: checked,
                  onChanged: (v) => update(() {
                    checked = v == true;
                    if (!checked) auto = false;
                  }),
                ),
                if (!c.snapshot.autoAccept)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('信任这台设备并自动接收'),
                    subtitle: const Text('验证公钥后直接接收该设备的来件'),
                    value: auto,
                    onChanged: checked ? (v) => update(() => auto = v) : null,
                  )
                else
                  const Text('当前已对所有设备开启自动接收，可在设置中关闭。'),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: checked ? () => Navigator.pop(ctx, true) : null,
                child: const Text('确认配对'),
              ),
            ],
          ),
        ),
      );
      if (confirmed == true && mounted) {
        await c.pair(card, auto);
        if (mounted) Navigator.pop(context);
      }
    } on PlatformException catch (e) {
      if (mounted) setState(() => message = e.message ?? '无法读取配对码');
    } catch (_) {
      if (mounted) setState(() => message = '配对失败，请检查地址或重新扫码');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final snap = widget.controller.snapshot;
    final ips = snap.localIps.where(PairCard.lan).toSet();
    final host = ips.contains(preferred) ? preferred : ips.firstOrNull;
    final card = host == null || !snap.running || snap.pairingKey.length != 64
        ? null
        : PairCard(
            snap.deviceName,
            host,
            snap.port,
            snap.identityShort,
            snap.pairingKey,
          );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('扫码连接', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (card != null) ...[
              Text(card.name, textAlign: TextAlign.center),
              if (ips.length > 1)
                DropdownButton<String>(
                  value: host,
                  items: [
                    for (final ip in ips)
                      DropdownMenuItem(value: ip, child: Text(ip)),
                  ],
                  onChanged: (v) => setState(() => preferred = v),
                )
              else
                Text('${card.host}:${card.port}'),
              const SizedBox(height: 12),
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(12),
                child: QrImageView(
                  data: card.encode(),
                  size: 226,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 10),
              SelectableText(
                card.code,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              TextButton.icon(
                icon: const Icon(Icons.copy_rounded),
                label: const Text('复制配对码'),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: card.encode()));
                  if (mounted) setState(() => message = '已复制，请仅分享给要连接的设备');
                },
              ),
            ] else
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('开启互传并连接局域网后可显示本机二维码'),
              ),
            const Text(
              '用另一台设备扫描并核对校验码。配对为单向，双方互信需要各自确认。',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                if (Platform.isAndroid) ...[
                  FilledButton.icon(
                    icon: const Icon(Icons.qr_code_scanner),
                    onPressed: busy ? null : () => importCard(),
                    label: const Text('拍照扫码'),
                  ),
                  OutlinedButton(
                    onPressed: busy ? null : () => importCard(gallery: true),
                    child: const Text('相册'),
                  ),
                ],
                OutlinedButton(
                  onPressed: busy ? null : () => importCard(paste: true),
                  child: const Text('粘贴配对码'),
                ),
              ],
            ),
            if (message != null) Text(message!),
          ],
        ),
      ),
    );
  }
}
