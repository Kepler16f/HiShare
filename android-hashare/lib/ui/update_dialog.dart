import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/native_bridge.dart';
import 'liquid_glass.dart';

/// 参考 PiliPlus 风格的更新弹窗：
/// 顶部版本演进徽章 + 发布日期 / 安装包大小元信息 + 中间独立滚动的 Markdown 更新日志 + 底部清晰操作栏。
Future<void> showUpdateDialog({
  required BuildContext context,
  required String currentVersion,
  required UpdateCheckResult update,
  required VoidCallback onUpdateNow,
  required void Function(String url) onOpenUrl,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => UpdateDialog(
      currentVersion: currentVersion,
      update: update,
      onUpdateNow: onUpdateNow,
      onOpenUrl: onOpenUrl,
    ),
  );
}

class UpdateDialog extends StatelessWidget {
  final String currentVersion;
  final UpdateCheckResult update;
  final VoidCallback onUpdateNow;
  final void Function(String url) onOpenUrl;

  const UpdateDialog({
    super.key,
    required this.currentVersion,
    required this.update,
    required this.onUpdateNow,
    required this.onOpenUrl,
  });

  String _formatDate(String iso) {
    final trimmed = iso.trim();
    if (trimmed.isEmpty) return '';
    final dt = DateTime.tryParse(trimmed)?.toLocal();
    if (dt == null) {
      final idx = trimmed.indexOf('T');
      return idx > 0 ? trimmed.substring(0, idx) : trimmed;
    }
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final glassMode = LiquidGlassScope.of(context);
    final mq = MediaQuery.of(context);
    final maxDialogHeight = (mq.size.height * 0.78).clamp(360.0, 660.0);

    final dateText = _formatDate(update.publishedAt);
    final sizeText = update.apkSize > 0 ? formatBytes(update.apkSize) : '';
    final notes = update.notes.trim();

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 顶部标题与版本演进区
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer.withValues(
                        alpha: isDark ? 0.55 : 0.85,
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      Icons.system_update_rounded,
                      color: cs.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '发现新版本',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: 18,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          Platform.isWindows
                              ? 'HiShare for Windows'
                              : 'HiShare for Android',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 20),
                    tooltip: '关闭',
                    visualDensity: VisualDensity.compact,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // 版本号演进 + 日期 / 体积元信息标签
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _MetaPill(
                    label: 'v$currentVersion',
                    foreground: cs.onSurfaceVariant,
                    background: cs.surfaceContainerHighest.withValues(
                      alpha: isDark ? 0.55 : 0.75,
                    ),
                  ),
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 14,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.75),
                  ),
                  _MetaPill(
                    label: 'v${update.latestVersion}',
                    foreground: cs.onPrimaryContainer,
                    background: cs.primaryContainer.withValues(
                      alpha: isDark ? 0.75 : 0.95,
                    ),
                    bold: true,
                  ),
                  if (sizeText.isNotEmpty)
                    _MetaPill(
                      icon: Icons.inventory_2_outlined,
                      label: sizeText,
                      foreground: cs.onSurfaceVariant,
                      background: cs.surfaceContainerHighest.withValues(
                        alpha: isDark ? 0.42 : 0.58,
                      ),
                    ),
                  if (dateText.isNotEmpty)
                    _MetaPill(
                      icon: Icons.schedule_rounded,
                      label: dateText,
                      foreground: cs.onSurfaceVariant,
                      background: cs.surfaceContainerHighest.withValues(
                        alpha: isDark ? 0.42 : 0.58,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),

        // 中部 Markdown 更新日志滚动区
        Flexible(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(
              color: isDark
                  ? cs.surfaceContainerLowest.withValues(alpha: 0.65)
                  : cs.surfaceContainerLow.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: cs.outlineVariant.withValues(
                  alpha: isDark ? 0.28 : 0.5,
                ),
                width: 0.8,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Scrollbar(
                thumbVisibility: notes.length > 260,
                child: SingleChildScrollView(
                  primary: true,
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                  child: notes.isEmpty
                      ? Text(
                          '暂无更新日志，可点击下方按钮前往 GitHub 查看本次发布详情。',
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.55,
                            color: cs.onSurfaceVariant,
                          ),
                        )
                      : SimpleMarkdownView(
                          data: notes,
                          onOpenUrl: onOpenUrl,
                        ),
                ),
              ),
            ),
          ),
        ),

        // 底部操作按钮区
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
          child: OverflowBar(
            alignment: MainAxisAlignment.end,
            overflowAlignment: OverflowBarAlignment.end,
            spacing: 8,
            overflowSpacing: 4,
            children: [
              if (update.htmlUrl.isNotEmpty)
                TextButton.icon(
                  onPressed: () => onOpenUrl(update.htmlUrl),
                  style: TextButton.styleFrom(
                    foregroundColor: cs.onSurfaceVariant,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                  ),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('GitHub'),
                ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                style: TextButton.styleFrom(
                  foregroundColor: cs.onSurfaceVariant,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                ),
                child: const Text('暂不更新'),
              ),
              FilledButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  onUpdateNow();
                },
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 11,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text(
                  '立即更新',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 460,
          maxHeight: maxDialogHeight,
        ),
        child: glassMode.enabled
            ? LiquidGlassCard(
                borderRadius: 26,
                blurSigma: 26,
                child: content,
              )
            : Material(
                color: cs.surface,
                surfaceTintColor: Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(26),
                  side: BorderSide(
                    color: cs.outlineVariant.withValues(
                      alpha: isDark ? 0.35 : 0.65,
                    ),
                    width: 0.8,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: content,
              ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  final IconData? icon;
  final String label;
  final Color foreground;
  final Color background;
  final bool bold;

  const _MetaPill({
    this.icon,
    required this.label,
    required this.foreground,
    required this.background,
    this.bold = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12.5, color: foreground),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              color: foreground,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// 轻量级零依赖 GitHub Markdown 渲染器
// 支持：标题(#~####)、无序/有序/嵌套列表、任务清单(- [x])、引用块(>)、
// 围栏代码块(```)、分割线(---)、Markdown 表格、以及行内粗体/斜体/删除线/代码/链接。
// =============================================================================

class SimpleMarkdownView extends StatelessWidget {
  final String data;
  final void Function(String url)? onOpenUrl;

  const SimpleMarkdownView({
    super.key,
    required this.data,
    this.onOpenUrl,
  });

  @override
  Widget build(BuildContext context) {
    final blocks = _parseMarkdownBlocks(data);
    final widgets = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      if (i > 0) {
        widgets.add(SizedBox(height: _spacingBefore(blocks[i - 1], block)));
      }
      widgets.add(_buildBlock(context, block));
    }
    return SelectionArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: widgets,
      ),
    );
  }

  double _spacingBefore(_MdBlock prev, _MdBlock curr) {
    if (curr is _MdHeading) {
      return curr.level <= 2 ? 14 : 11;
    }
    if (prev is _MdListItem && curr is _MdListItem) {
      return 5;
    }
    if (prev is _MdHeading) {
      return 6;
    }
    return 9;
  }

  Widget _buildBlock(BuildContext context, _MdBlock block) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseBodyStyle = TextStyle(
      fontSize: 13.5,
      height: 1.55,
      color: cs.onSurface.withValues(alpha: 0.9),
    );

    if (block is _MdHeading) {
      final fontSize = switch (block.level) {
        1 => 17.0,
        2 => 15.5,
        3 => 14.5,
        _ => 13.8,
      };
      final style = TextStyle(
        fontSize: fontSize,
        fontWeight: FontWeight.w700,
        height: 1.38,
        color: cs.onSurface,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _MarkdownInlineText(
            text: block.text,
            baseStyle: style,
            onOpenUrl: onOpenUrl,
          ),
          if (block.level <= 2) ...[
            const SizedBox(height: 5),
            Divider(
              height: 1,
              thickness: 0.7,
              color: cs.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.55),
            ),
          ],
        ],
      );
    }

    if (block is _MdDivider) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Divider(
          height: 1,
          thickness: 0.8,
          color: cs.outlineVariant.withValues(alpha: isDark ? 0.4 : 0.65),
        ),
      );
    }

    if (block is _MdCodeBlock) {
      return Container(
        decoration: BoxDecoration(
          color: isDark
              ? const Color(0xFF141822)
              : cs.surfaceContainerHighest.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: cs.outlineVariant.withValues(alpha: isDark ? 0.32 : 0.55),
            width: 0.7,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (block.language.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: cs.onSurface.withValues(alpha: 0.05),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(10),
                  ),
                ),
                child: Text(
                  block.language,
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Text(
                block.code,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12.2,
                  height: 1.48,
                  color: cs.onSurface.withValues(alpha: 0.92),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (block is _MdQuote) {
      return Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: BoxDecoration(
          color: cs.primaryContainer.withValues(alpha: isDark ? 0.16 : 0.22),
          borderRadius: const BorderRadius.horizontal(
            right: Radius.circular(10),
            left: Radius.circular(4),
          ),
          border: Border(
            left: BorderSide(
              color: cs.primary.withValues(alpha: 0.78),
              width: 3,
            ),
          ),
        ),
        child: _MarkdownInlineText(
          text: block.text,
          baseStyle: baseBodyStyle.copyWith(
            color: cs.onSurfaceVariant,
          ),
          onOpenUrl: onOpenUrl,
        ),
      );
    }

    if (block is _MdListItem) {
      final indentPad = (block.indentLevel.clamp(0, 4)) * 16.0;
      Widget marker;
      if (block.checked != null) {
        marker = Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            block.checked!
                ? Icons.check_box_rounded
                : Icons.check_box_outline_blank_rounded,
            size: 16,
            color: block.checked! ? cs.primary : cs.onSurfaceVariant,
          ),
        );
      } else if (block.orderedMarker != null) {
        marker = SizedBox(
          width: 22,
          child: Text(
            '${block.orderedMarker}.',
            style: baseBodyStyle.copyWith(
              fontWeight: FontWeight.w600,
              color: cs.primary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        );
      } else {
        final isSub = block.indentLevel > 0;
        marker = Padding(
          padding: const EdgeInsets.only(top: 7.5, left: 3, right: 2),
          child: Container(
            width: isSub ? 5 : 5.5,
            height: isSub ? 5 : 5.5,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isSub ? Colors.transparent : cs.primary.withValues(alpha: 0.85),
              border: isSub
                  ? Border.all(
                      color: cs.primary.withValues(alpha: 0.75),
                      width: 1.2,
                    )
                  : null,
            ),
          ),
        );
      }

      return Padding(
        padding: EdgeInsets.only(left: indentPad),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            marker,
            const SizedBox(width: 8),
            Expanded(
              child: _MarkdownInlineText(
                text: block.text,
                baseStyle: baseBodyStyle,
                onOpenUrl: onOpenUrl,
              ),
            ),
          ],
        ),
      );
    }

    if (block is _MdTable) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder.all(
              color: cs.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.55),
              width: 0.7,
            ),
            children: [
              TableRow(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(
                    alpha: isDark ? 0.48 : 0.65,
                  ),
                ),
                children: [
                  for (final cell in block.headers)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      child: _MarkdownInlineText(
                        text: cell,
                        baseStyle: baseBodyStyle.copyWith(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                        onOpenUrl: onOpenUrl,
                      ),
                    ),
                ],
              ),
              for (final row in block.rows)
                TableRow(
                  children: [
                    for (var c = 0; c < block.headers.length; c++)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: _MarkdownInlineText(
                          text: c < row.length ? row[c] : '',
                          baseStyle: baseBodyStyle.copyWith(fontSize: 12.5),
                          onOpenUrl: onOpenUrl,
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      );
    }

    final para = block as _MdParagraph;
    return _MarkdownInlineText(
      text: para.text,
      baseStyle: baseBodyStyle,
      onOpenUrl: onOpenUrl,
    );
  }
}

sealed class _MdBlock {}

class _MdHeading extends _MdBlock {
  final int level;
  final String text;
  _MdHeading(this.level, this.text);
}

class _MdParagraph extends _MdBlock {
  final String text;
  _MdParagraph(this.text);
}

class _MdListItem extends _MdBlock {
  final int indentLevel;
  final String? orderedMarker;
  final bool? checked;
  final String text;
  _MdListItem({
    required this.indentLevel,
    this.orderedMarker,
    this.checked,
    required this.text,
  });
}

class _MdQuote extends _MdBlock {
  final String text;
  _MdQuote(this.text);
}

class _MdCodeBlock extends _MdBlock {
  final String language;
  final String code;
  _MdCodeBlock(this.language, this.code);
}

class _MdDivider extends _MdBlock {}

class _MdTable extends _MdBlock {
  final List<String> headers;
  final List<List<String>> rows;
  _MdTable(this.headers, this.rows);
}

final _reHtmlComment = RegExp(r'<!--[\s\S]*?-->');
final _reBrTag = RegExp(r'<br\s*/?>', caseSensitive: false);
final _reHeading = RegExp(r'^(#{1,6})\s+(.+?)\s*#*$');
final _reDivider = RegExp(r'^\s*([-*_])(?:\s*\1){2,}\s*$');
final _reTaskItem = RegExp(r'^(\s*)[-*+]\s+\[([ xX])\]\s+(.*)$');
final _reUnorderedItem = RegExp(r'^(\s*)[-*+]\s+(.*)$');
final _reOrderedItem = RegExp(r'^(\s*)(\d+)[.)]\s+(.*)$');
final _reTableSep = RegExp(r'^\s*\|?(?:\s*:?-{2,}:?\s*\|)+\s*:?-{2,}:?\s*\|?\s*$');

List<String> _splitTableRow(String line) {
  var s = line.trim();
  if (s.startsWith('|')) s = s.substring(1);
  if (s.endsWith('|')) s = s.substring(0, s.length - 1);
  return s.split('|').map((e) => e.trim()).toList();
}

int _calcIndentLevel(String leadingSpaces) {
  var spaces = 0;
  for (final code in leadingSpaces.codeUnits) {
    spaces += (code == 9) ? 2 : 1;
  }
  return spaces ~/ 2;
}

List<_MdBlock> _parseMarkdownBlocks(String raw) {
  final normalized = raw
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll(_reHtmlComment, '')
      .replaceAll(_reBrTag, '\n');

  final lines = normalized.split('\n');
  final blocks = <_MdBlock>[];
  var i = 0;

  while (i < lines.length) {
    final line = lines[i];
    final trimmed = line.trim();

    if (trimmed.isEmpty) {
      i++;
      continue;
    }

    // 围栏代码块
    if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
      final fence = trimmed.substring(0, 3);
      final lang = trimmed.substring(3).trim();
      final codeLines = <String>[];
      i++;
      while (i < lines.length && !lines[i].trim().startsWith(fence)) {
        codeLines.add(lines[i]);
        i++;
      }
      if (i < lines.length) i++;
      blocks.add(_MdCodeBlock(lang, codeLines.join('\n')));
      continue;
    }

    // 分割线
    if (_reDivider.hasMatch(line)) {
      blocks.add(_MdDivider());
      i++;
      continue;
    }

    // 标题
    final headingMatch = _reHeading.firstMatch(trimmed);
    if (headingMatch != null) {
      blocks.add(_MdHeading(
        headingMatch.group(1)!.length,
        headingMatch.group(2)!.trim(),
      ));
      i++;
      continue;
    }

    // 表格（当前行含 | 且下一行是分隔符行）
    if (line.contains('|') &&
        i + 1 < lines.length &&
        _reTableSep.hasMatch(lines[i + 1])) {
      final headers = _splitTableRow(line);
      i += 2;
      final rows = <List<String>>[];
      while (i < lines.length) {
        final rLine = lines[i].trim();
        if (rLine.isEmpty || !rLine.contains('|')) break;
        rows.add(_splitTableRow(rLine));
        i++;
      }
      blocks.add(_MdTable(headers, rows));
      continue;
    }

    // 引用块
    if (trimmed.startsWith('>')) {
      final quoteLines = <String>[];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        var q = lines[i].trim().substring(1);
        if (q.startsWith(' ')) q = q.substring(1);
        quoteLines.add(q);
        i++;
      }
      blocks.add(_MdQuote(quoteLines.join('\n')));
      continue;
    }

    // 任务清单项
    final taskMatch = _reTaskItem.firstMatch(line);
    if (taskMatch != null) {
      blocks.add(_MdListItem(
        indentLevel: _calcIndentLevel(taskMatch.group(1)!),
        checked: taskMatch.group(2)!.toLowerCase() == 'x',
        text: taskMatch.group(3)!.trim(),
      ));
      i++;
      continue;
    }

    // 无序列表项
    final ulMatch = _reUnorderedItem.firstMatch(line);
    if (ulMatch != null) {
      blocks.add(_MdListItem(
        indentLevel: _calcIndentLevel(ulMatch.group(1)!),
        text: ulMatch.group(2)!.trim(),
      ));
      i++;
      continue;
    }

    // 有序列表项
    final olMatch = _reOrderedItem.firstMatch(line);
    if (olMatch != null) {
      blocks.add(_MdListItem(
        indentLevel: _calcIndentLevel(olMatch.group(1)!),
        orderedMarker: olMatch.group(2)!,
        text: olMatch.group(3)!.trim(),
      ));
      i++;
      continue;
    }

    // 普通段落（合并相邻普通行）
    final paraLines = <String>[trimmed];
    i++;
    while (i < lines.length) {
      final next = lines[i];
      final nextTrim = next.trim();
      if (nextTrim.isEmpty ||
          nextTrim.startsWith('```') ||
          nextTrim.startsWith('~~~') ||
          nextTrim.startsWith('>') ||
          _reDivider.hasMatch(next) ||
          _reHeading.hasMatch(nextTrim) ||
          _reTaskItem.hasMatch(next) ||
          _reUnorderedItem.hasMatch(next) ||
          _reOrderedItem.hasMatch(next)) {
        break;
      }
      if (next.contains('|') &&
          i + 1 < lines.length &&
          _reTableSep.hasMatch(lines[i + 1])) {
        break;
      }
      paraLines.add(nextTrim);
      i++;
    }
    blocks.add(_MdParagraph(paraLines.join('\n')));
  }

  return blocks;
}

class _MarkdownInlineText extends StatefulWidget {
  final String text;
  final TextStyle baseStyle;
  final void Function(String url)? onOpenUrl;

  const _MarkdownInlineText({
    required this.text,
    required this.baseStyle,
    this.onOpenUrl,
  });

  @override
  State<_MarkdownInlineText> createState() => _MarkdownInlineTextState();
}

class _MarkdownInlineTextState extends State<_MarkdownInlineText> {
  final List<TapGestureRecognizer> _recognizers = [];

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  TapGestureRecognizer _createLinkTap(String url) {
    final rec = TapGestureRecognizer()
      ..onTap = () => widget.onOpenUrl?.call(url);
    _recognizers.add(rec);
    return rec;
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final spans = _parseInlineSpans(
      widget.text,
      widget.baseStyle,
      cs,
      isDark,
    );
    return Text.rich(TextSpan(style: widget.baseStyle, children: spans));
  }

  // 行内正则：按优先级匹配转义、行内代码、图片、链接、粗斜体、粗体、删除线、斜体、裸 URL
  static final _inlinePattern = RegExp(
    r'\\([\\`*_{}\[\]()#+\-.!~])'
    r'|`([^`\n]+)`'
    r'|!\[([^\]]*)\]\(([^)\s]+)\)'
    r'|\[([^\]]+)\]\(([^)\s]+)\)'
    r'|\*\*\*([^\n*]+?)\*\*\*'
    r'|\*\*([^\n]+?)\*\*'
    r'|__([^\n]+?)__'
    r'|~~([^\n~]+?)~~'
    r'|\*([^\s*\n](?:[^\n*]*?[^\s*\n])?)\*'
    r'|(https?://[^\s<>\)\]]+)',
  );

  List<InlineSpan> _parseInlineSpans(
    String input,
    TextStyle style,
    ColorScheme cs,
    bool isDark,
  ) {
    final spans = <InlineSpan>[];
    var cursor = 0;

    for (final m in _inlinePattern.allMatches(input)) {
      if (m.start > cursor) {
        spans.add(TextSpan(text: input.substring(cursor, m.start)));
      }

      if (m.group(1) != null) {
        // 转义字符
        spans.add(TextSpan(text: m.group(1)));
      } else if (m.group(2) != null) {
        // 行内代码
        final code = m.group(2)!;
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1),
              decoration: BoxDecoration(
                color: isDark
                    ? cs.surfaceContainerHighest.withValues(alpha: 0.72)
                    : cs.primaryContainer.withValues(alpha: 0.42),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                code,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: (style.fontSize ?? 13.5) - 1.2,
                  color: cs.primary,
                  height: 1.3,
                ),
              ),
            ),
          ),
        );
      } else if (m.group(3) != null || m.group(4) != null) {
        // 图片 ![alt](url) -> 点击跳转查看
        final alt = (m.group(3) ?? '').trim();
        final url = m.group(4) ?? '';
        spans.add(
          TextSpan(
            text: alt.isEmpty ? '[查看图片]' : '[图片: $alt]',
            style: style.copyWith(
              color: cs.primary,
              decoration: TextDecoration.underline,
              decorationColor: cs.primary.withValues(alpha: 0.6),
            ),
            recognizer: url.isNotEmpty ? _createLinkTap(url) : null,
          ),
        );
      } else if (m.group(5) != null && m.group(6) != null) {
        // Markdown 链接 [text](url)
        final label = m.group(5)!;
        final url = m.group(6)!;
        spans.add(
          TextSpan(
            text: label,
            style: style.copyWith(
              color: cs.primary,
              fontWeight: FontWeight.w500,
              decoration: TextDecoration.underline,
              decorationColor: cs.primary.withValues(alpha: 0.55),
            ),
            recognizer: _createLinkTap(url),
          ),
        );
      } else if (m.group(7) != null) {
        // 粗斜体 ***text***
        final boldItalicStyle = style.copyWith(
          fontWeight: FontWeight.w700,
          fontStyle: FontStyle.italic,
        );
        spans.add(
          TextSpan(
            style: boldItalicStyle,
            children: _parseInlineSpans(m.group(7)!, boldItalicStyle, cs, isDark),
          ),
        );
      } else if (m.group(8) != null || m.group(9) != null) {
        // 粗体 **text** 或 __text__
        final inner = m.group(8) ?? m.group(9)!;
        final boldStyle = style.copyWith(fontWeight: FontWeight.w700);
        spans.add(
          TextSpan(
            style: boldStyle,
            children: _parseInlineSpans(inner, boldStyle, cs, isDark),
          ),
        );
      } else if (m.group(10) != null) {
        // 删除线 ~~text~~
        final strikeStyle = style.copyWith(
          decoration: TextDecoration.lineThrough,
          color: cs.onSurfaceVariant,
        );
        spans.add(
          TextSpan(
            style: strikeStyle,
            children: _parseInlineSpans(m.group(10)!, strikeStyle, cs, isDark),
          ),
        );
      } else if (m.group(11) != null) {
        // 斜体 *text*
        final italicStyle = style.copyWith(fontStyle: FontStyle.italic);
        spans.add(
          TextSpan(
            style: italicStyle,
            children: _parseInlineSpans(m.group(11)!, italicStyle, cs, isDark),
          ),
        );
      } else if (m.group(12) != null) {
        // 裸 URL
        var url = m.group(12)!;
        var trailing = '';
        while (url.isNotEmpty &&
            const ['.', ',', ';', ':', '!', '?', '。', '，', '；', '）'].contains(
              url[url.length - 1],
            )) {
          trailing = url[url.length - 1] + trailing;
          url = url.substring(0, url.length - 1);
        }
        if (url.isNotEmpty) {
          spans.add(
            TextSpan(
              text: url,
              style: style.copyWith(
                color: cs.primary,
                decoration: TextDecoration.underline,
                decorationColor: cs.primary.withValues(alpha: 0.55),
              ),
              recognizer: _createLinkTap(url),
            ),
          );
        }
        if (trailing.isNotEmpty) {
          spans.add(TextSpan(text: trailing));
        }
      }

      cursor = m.end;
    }

    if (cursor < input.length) {
      spans.add(TextSpan(text: input.substring(cursor)));
    }

    return spans;
  }
}
