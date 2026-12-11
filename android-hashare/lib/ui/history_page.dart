import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'liquid_glass.dart';

class HistoryPage extends StatelessWidget {
  final AppController controller;
  final bool useTwoColumn;
  final bool hasBottomBar;
  final double hingeGap;
  final bool compact;

  const HistoryPage({
    super.key,
    required this.controller,
    required this.useTwoColumn,
    required this.hasBottomBar,
    this.hingeGap = 16,
    this.compact = false,
  });

  String _resolvePeerName(String rawPeer) {
    final trimmed = rawPeer.trim();
    if (trimmed.isEmpty) return '未知设备';
    final cleanHost =
        trimmed.contains(':') && RegExp(r':\d+$').hasMatch(trimmed)
        ? trimmed.substring(0, trimmed.lastIndexOf(':'))
        : trimmed;
    for (final p in controller.snapshot.peers) {
      if (p.host == cleanHost && p.name.trim().isNotEmpty) {
        return p.name;
      }
    }
    return cleanHost;
  }

  Future<void> _confirmClear(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空传输记录'),
        content: const Text('仅清空历史日志，不会删除已保存到手机的文件。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok == true) controller.clearHistory();
  }

  @override
  Widget build(BuildContext context) {
    final recent = controller.recentSaved;
    final items = controller.history;

    final bottomPad = hasBottomBar ? 104.0 : (compact ? 12.0 : 24.0);

    // 横屏双栏且没有“本次已接收”时：记录列表拆成两列，避免大片空白
    if (useTwoColumn && recent.isEmpty && items.length > 1) {
      final left = <HistoryRecord>[];
      final right = <HistoryRecord>[];
      for (var i = 0; i < items.length; i++) {
        (i.isEven ? left : right).add(items[i]);
      }
      return RefreshIndicator(
        onRefresh: () async => controller.refreshHistory(),
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            hasBottomBar ? 20 : 8,
            compact ? 2 : 8,
            20,
            bottomPad,
          ),
          children: [
            ..._buildLogsHeader(context, items),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    children: [for (final rec in left) _historyItem(rec)],
                  ),
                ),
                SizedBox(width: hingeGap),
                Expanded(
                  child: Column(
                    children: [for (final rec in right) _historyItem(rec)],
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (useTwoColumn && recent.isNotEmpty) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
          hasBottomBar ? 20 : 8,
          compact ? 2 : 8,
          20,
          0,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 4,
              child: ListView(
                padding: EdgeInsets.only(bottom: bottomPad),
                children: _buildRecentSection(context, recent),
              ),
            ),
            SizedBox(width: hingeGap),
            Expanded(
              flex: 6,
              child: RefreshIndicator(
                onRefresh: () async => controller.refreshHistory(),
                child: ListView(
                  padding: EdgeInsets.only(bottom: bottomPad),
                  children: _buildLogsSection(context, items),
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
          onRefresh: () async => controller.refreshHistory(),
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, 8, 20, bottomPad),
            children: [
              if (recent.isNotEmpty) ...[
                ..._buildRecentSection(context, recent),
                const SizedBox(height: 14),
              ],
              ..._buildLogsSection(context, items),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildRecentSection(
    BuildContext context,
    List<RecentSavedFile> recent,
  ) {
    final cs = Theme.of(context).colorScheme;
    return [
      Row(
        children: [
          Icon(Icons.folder_open_rounded, size: 18, color: cs.primary),
          const SizedBox(width: 8),
          Text(
            '本次已接收文件（点击打开）',
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ],
      ),
      const SizedBox(height: 8),
      for (final f in recent) ...[
        LiquidGlassCard(
          borderRadius: 18,
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: cs.primaryContainer,
              child: Icon(
                Icons.insert_drive_file_rounded,
                color: cs.onPrimaryContainer,
                size: 20,
              ),
            ),
            title: Text(
              f.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              f.exportedLabel == null
                  ? '未导出到接收目录'
                  : '已保存到 ${f.exportedLabel}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
            trailing: const Icon(Icons.open_in_new_rounded, size: 18),
            onTap: () => controller.openSavedFile(f.localPath),
          ),
        ),
        const SizedBox(height: 8),
      ],
    ];
  }

  Widget _historyItem(HistoryRecord rec) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: FadeSlideIn(
      child: _HistoryCard(rec: rec, deviceName: _resolvePeerName(rec.peer)),
    ),
  );

  List<Widget> _buildLogsHeader(
    BuildContext context,
    List<HistoryRecord> items,
  ) {
    final cs = Theme.of(context).colorScheme;
    return [
      Row(
        children: [
          Icon(Icons.history_rounded, size: 18, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '全部传输记录 (${items.length})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          if (items.isNotEmpty)
            TextButton(
              onPressed: () => _confirmClear(context),
              child: const Text('清空'),
            ),
        ],
      ),
      const SizedBox(height: 8),
    ];
  }

  List<Widget> _buildLogsSection(
    BuildContext context,
    List<HistoryRecord> items,
  ) {
    final cs = Theme.of(context).colorScheme;
    return [
      ..._buildLogsHeader(context, items),
      if (items.isEmpty)
        LiquidGlassCard(
          borderRadius: 22,
          padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 20),
          child: Column(
            children: [
              Icon(Icons.inbox_outlined, size: 42, color: cs.outline),
              const SizedBox(height: 10),
              Text(
                '还没有传输记录',
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        )
      else
        for (final rec in items) _historyItem(rec),
    ];
  }
}

class _HistoryCard extends StatelessWidget {
  final HistoryRecord rec;
  final String deviceName;

  const _HistoryCard({required this.rec, required this.deviceName});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final badgeColor = rec.isOk ? Colors.green.shade600 : cs.error;

    return LiquidGlassCard(
      borderRadius: 18,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                rec.isSend
                    ? Icons.north_east_rounded
                    : Icons.south_west_rounded,
                size: 18,
                color: rec.isSend ? cs.primary : cs.tertiary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${rec.direction} · $deviceName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  rec.status,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: badgeColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            rec.files,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: cs.onSurface),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: [
              _metaChip(cs, rec.count),
              _metaChip(cs, rec.size),
              _metaChip(cs, rec.speed),
              _metaChip(cs, rec.time),
            ],
          ),
          if (rec.note.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              rec.note,
              style: TextStyle(
                fontSize: 12,
                color: rec.isOk ? cs.onSurfaceVariant : cs.error,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _metaChip(ColorScheme cs, String text) {
    return Text(
      text,
      style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
    );
  }
}
