import 'dart:io';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'liquid_glass.dart';

class HistoryPage extends StatefulWidget {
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

  @override
  State<HistoryPage> createState() => _HistoryState();
}

class _HistoryState extends State<HistoryPage> {
  AppController get controller => widget.controller;
  String filter = '全部';
  HistoryRecord? selected;
  final checked = <String>{};
  void toggle(List<HistoryRecord> group) {
    final ids = group.map((r) => r.rowId).where((id) => id.isNotEmpty);
    setState(() {
      if (ids.every(checked.contains)) {
        checked.removeAll(ids);
      } else {
        checked.addAll(ids);
      }
    });
  }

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
          Flexible(
            child: Text(
              '本次已接收文件',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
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
              f.exportedLabel == null ? '未导出到接收目录' : '已保存到 ${f.exportedLabel}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
            trailing: f.exportedLabel == null && Platform.isAndroid
                ? IconButton(
                    tooltip: '重新导出',
                    icon: const Icon(Icons.save_alt),
                    onPressed: () => controller.reExport(f),
                  )
                : const Icon(Icons.open_in_new_rounded, size: 18),
            onTap: () => controller.openSavedFile(f.localPath),
          ),
        ),
        const SizedBox(height: 8),
      ],
    ];
  }

  String day(String time) {
    final date = DateTime.tryParse(time);
    if (date == null) return time;
    final today = DateUtils.dateOnly(DateTime.now());
    if (DateUtils.isSameDay(date, today)) return '今天';
    if (DateUtils.isSameDay(date, DateUtils.addDaysToDate(today, -1))) {
      return '昨天';
    }
    return time.split(' ').first;
  }

  Widget details(HistoryRecord r) => LiquidGlassCard(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${r.direction} · ${_resolvePeerName(r.peer)}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const Divider(),
        SelectableText(r.files),
        const SizedBox(height: 14),
        Text('${r.count} 个 · ${r.size} · ${r.speed}'),
        Text('${r.time} · ${r.elapsed}'),
        if (r.note.isNotEmpty) SelectableText(r.note),
      ],
    ),
  );

  Widget item(HistoryRecord r, List<HistoryRecord> group) {
    final count = group.length;
    final cs = Theme.of(context).colorScheme;
    final ext = r.files.split('.').last.toLowerCase();
    final (icon, color) = switch (ext) {
      'png' || 'jpg' || 'jpeg' || 'webp' => (Icons.image_outlined, Colors.teal),
      'pdf' => (Icons.picture_as_pdf, Colors.red),
      'apk' => (Icons.android, Colors.green),
      'mp4' || 'mov' => (Icons.movie_outlined, Colors.deepPurple),
      'zip' || 'rar' => (Icons.folder_zip_outlined, Colors.orange),
      _ => (Icons.description_outlined, cs.primary),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: LiquidGlassCard(
        borderRadius: 18,
        tint: selected == r && widget.useTwoColumn ? cs.primaryContainer : null,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          leading: CircleAvatar(
            backgroundColor: color.withValues(alpha: 0.13),
            child: Icon(icon, color: color),
          ),
          title: Text(
            r.files,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            '${r.isSend ? "↗" : "↙"} ${_resolvePeerName(r.peer)}\n${r.isOk ? "${r.size} · ${r.speed}" : "失败 · 点按查看原因"}${count > 1 ? " ×$count" : ""}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                r.isOk ? Icons.check_circle_outline : Icons.error_outline,
                color: r.isOk ? Colors.green : cs.error,
                size: 19,
              ),
              Text(
                r.time.length >= 16 ? r.time.substring(11, 16) : '',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
          selected: checked.contains(r.rowId),
          onLongPress: () => toggle(group),
          onTap: () {
            if (checked.isNotEmpty) {
              toggle(group);
              return;
            }
            if (widget.useTwoColumn) {
              setState(() => selected = r);
              return;
            }
            showModalBottomSheet<void>(
              context: context,
              showDragHandle: true,
              builder: (_) =>
                  SafeArea(child: SingleChildScrollView(child: details(r))),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entries = <Widget>[];
    final rows = controller.history
        .where(
          (r) =>
              filter == '全部' ||
              filter == r.direction ||
              (filter == '失败' && !r.isOk),
        )
        .toList();
    String last = '';
    for (int i = 0; i < rows.length; i++) {
      final r = rows[i], label = day(r.time);
      if (last != label) {
        entries.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(label, style: Theme.of(context).textTheme.titleSmall),
          ),
        );
        last = label;
      }
      int count = 1;
      while (!r.isOk && i + 1 < rows.length) {
        final n = rows[i + 1];
        if (n.isOk ||
            n.files != r.files ||
            n.peer != r.peer ||
            n.direction != r.direction ||
            n.note != r.note ||
            day(n.time) != label) {
          break;
        }
        count++;
        i++;
      }
      entries.add(item(r, rows.sublist(i - count + 1, i + 1)));
    }
    final recent = filter == '全部' || filter == '接收'
        ? controller.recentSaved
        : <RecentSavedFile>[];
    final focus = rows.contains(selected) ? selected : rows.firstOrNull;
    final list = RefreshIndicator(
      onRefresh: () async => controller.refreshHistory(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(bottom: widget.hasBottomBar ? 104 : 24),
        children: [
          if (checked.isNotEmpty)
            Row(
              children: [
                IconButton(
                  tooltip: '取消选择',
                  onPressed: () => setState(checked.clear),
                  icon: const Icon(Icons.close),
                ),
                Expanded(child: Text('已选 ${checked.length} 条')),
                TextButton(
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: Text('删除 ${checked.length} 条记录？'),
                        content: const Text('只删除传输日志，保留已保存的文件。'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('取消'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('删除'),
                          ),
                        ],
                      ),
                    );
                    if (ok == true && mounted) {
                      controller.deleteHistory(checked);
                      setState(checked.clear);
                    }
                  },
                  child: const Text('删除'),
                ),
              ],
            )
          else
            Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final name in ['全部', '发送', '接收', '失败'])
                          Padding(
                            padding: const EdgeInsets.only(right: 5),
                            child: ChoiceChip(
                              label: Text(name),
                              showCheckmark: false,
                              selected: filter == name,
                              onSelected: (_) => setState(() {
                                filter = name;
                                selected = null;
                              }),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '清空传输记录',
                  onPressed: () => _confirmClear(context),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          if (filter == '失败' || filter == '全部' || filter == '发送')
            for (final job in controller.failedSends)
              ListTile(
                title: Text(
                  job.paths.first.split('/').last,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text('待重试 · ${job.host}'),
                trailing: TextButton(
                  onPressed: () => controller.retry(job),
                  child: const Text('重试'),
                ),
              ),
          if (!widget.useTwoColumn && recent.isNotEmpty)
            ..._buildRecentSection(context, recent),
          if (entries.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: Text('暂无匹配的记录')),
            ),
          ...entries,
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: widget.useTwoColumn
          ? Row(
              children: [
                Expanded(child: list),
                SizedBox(width: widget.hingeGap),
                Expanded(
                  child: ListView(
                    children: [
                      if (focus != null) details(focus),
                      const SizedBox(height: 16),
                      if (recent.isNotEmpty)
                        ..._buildRecentSection(context, recent),
                    ],
                  ),
                ),
              ],
            )
          : list,
    );
  }
}
