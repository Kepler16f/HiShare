import 'dart:ui' show DisplayFeatureType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/app_controller.dart';
import 'core/models.dart';
import 'core/native_bridge.dart';
import 'ui/history_page.dart';
import 'ui/liquid_glass.dart';
import 'ui/settings_page.dart';
import 'ui/transfer_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const HaShareApp());
}

class HaShareApp extends StatelessWidget {
  const HaShareApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF0A58FF);
    return MaterialApp(
      title: 'hAshare',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: Colors.transparent,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: Colors.transparent,
      ),
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  final AppController _controller = AppController();
  int _tabIndex = 0;
  int? _shownConfirmId;
  bool _confirmSheetOpen = false;

  static const _navItems = [
    GlassNavItem(
      icon: Icons.wifi_tethering_outlined,
      activeIcon: Icons.wifi_tethering_rounded,
      label: '快传',
    ),
    GlassNavItem(
      icon: Icons.history_outlined,
      activeIcon: Icons.history_rounded,
      label: '记录',
    ),
    GlassNavItem(
      icon: Icons.tune_outlined,
      activeIcon: Icons.tune_rounded,
      label: '设置',
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onStateChanged);
    _controller.onEventToast = _onEventToast;
    _controller.onUpdateAvailable = _showUpdateDialog;
    _controller.onBannerMessage = _showBanner;
    _controller.initialize();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _controller.refreshLanInterfaces();
      if (_controller.snapshot.running) {
        _controller.triggerRefresh();
      }
    }
  }

  void _showBanner(String msg, bool isError) {
    if (!mounted) return;
    final cs = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isError ? cs.errorContainer : null,
        content: Text(
          msg,
          style: TextStyle(color: isError ? cs.onErrorContainer : null),
        ),
      ),
    );
  }

  void _onEventToast(CoreEvent ev) {
    final isErr = ev.kind.endsWith('_err');
    _showBanner('${ev.title}：${ev.body}', isErr);
  }

  Future<void> _showUpdateDialog(UpdateCheckResult update) async {
    if (!mounted) return;
    final sizeText =
        update.apkSize > 0 ? ' · ${formatBytes(update.apkSize)}' : '';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('发现新版本 v${update.latestVersion}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '当前版本：v${_controller.appVersion} → 最新版本：v${update.latestVersion}$sizeText',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (update.notes.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  update.notes,
                  style: const TextStyle(fontSize: 13, height: 1.45),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('稍后再说'),
          ),
          if (update.htmlUrl.isNotEmpty)
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                _controller.openUrl(update.htmlUrl);
              },
              child: const Text('浏览器查看'),
            ),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              _controller.startBackgroundUpdate(update);
            },
            icon: const Icon(Icons.download_rounded, size: 18),
            label: const Text('后台下载更新'),
          ),
        ],
      ),
    );
  }

  void _onStateChanged() {
    if (!mounted) return;
    final pending = _controller.snapshot.pendingConfirm;
    if (pending != null && _shownConfirmId != pending.id && !_confirmSheetOpen) {
      _shownConfirmId = pending.id;
      _confirmSheetOpen = true;
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _openConfirmSheet(pending.id));
    } else if (pending == null && _confirmSheetOpen) {
      _confirmSheetOpen = false;
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    }
    setState(() {});
  }

  Future<void> _openConfirmSheet(int confirmId) async {
    await showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return AnimatedBuilder(
          animation: _controller,
          builder: (_, __) {
            final p = _controller.snapshot.pendingConfirm;
            if (p == null || p.id != confirmId) {
              return const SizedBox(height: 120);
            }
            final cs = Theme.of(ctx).colorScheme;
            final summary = p.folders > 0
                ? '${p.fileCount} 个文件（含 ${p.folders} 个文件夹）'
                : '${p.fileCount} 个文件';

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                child: LiquidGlassCard(
                  borderRadius: 28,
                  blurSigma: 26,
                  padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: cs.primaryContainer,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(
                              Icons.download_for_offline_rounded,
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '收到来自 ${p.peerName} 的分享',
                                  style: Theme.of(ctx)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                                Text(
                                  '${p.peerIp} · 剩余 ${p.remainingSecs} 秒自动拒绝',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              summary,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                            Text(
                              formatBytes(p.totalBytes),
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: cs.primary,
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: (p.remainingSecs / 30.0).clamp(0.0, 1.0),
                          minHeight: 5,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () {
                                _controller.respondConfirm(p.id, false);
                              },
                              style: OutlinedButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              child: const Text('拒绝'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton(
                              onPressed: () {
                                _controller.respondConfirm(p.id, true);
                              },
                              style: FilledButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              child: const Text('接收'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    _confirmSheetOpen = false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onStateChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final features = MediaQuery.displayFeaturesOf(context);
    bool hasVerticalHinge = false;
    double hingeGap = 16;
    for (final f in features) {
      if ((f.type == DisplayFeatureType.hinge ||
              f.type == DisplayFeatureType.fold) &&
          f.bounds.height > f.bounds.width) {
        hasVerticalHinge = true;
        hingeGap = f.bounds.width.clamp(18.0, 48.0);
        break;
      }
    }

    final isLandscape = size.width > size.height;
    // Use floating side rail ONLY on wide landscape or large tablets (>= 840dp).
    // Portrait 8-9" tablets (e.g. Legion Y700 ~600-720dp) and square foldables keep
    // the floating bottom bar so full horizontal width stays spacious and unsquished.
    final useSideRail = size.width >= 840 || (isLandscape && size.width >= 680);
    final contentWidth = size.width - (useSideRail ? 96.0 : 0.0);
    // Split into 2 columns ONLY when each column gets comfortable room (>= 330dp),
    // or on an unfolded foldable with a physical vertical hinge (>= 620dp content width).
    final useTwoColumn =
        contentWidth >= 680 || (hasVerticalHinge && contentWidth >= 620);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titles = ['hAshare', '传输记录', '设置'];

    final content = !_controller.initialized
        ? const Center(child: CircularProgressIndicator())
        : _controller.initError != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('核心初始化失败：${_controller.initError}'),
                ),
              )
            : IndexedStack(
                index: _tabIndex,
                children: [
                  TransferPage(
                    controller: _controller,
                    useTwoColumn: useTwoColumn,
                    hasBottomBar: !useSideRail,
                    hingeGap: hingeGap,
                  ),
                  HistoryPage(
                    controller: _controller,
                    useTwoColumn: useTwoColumn,
                    hasBottomBar: !useSideRail,
                    hingeGap: hingeGap,
                  ),
                  SettingsPage(
                    controller: _controller,
                    useTwoColumn: useTwoColumn,
                    hasBottomBar: !useSideRail,
                    hingeGap: hingeGap,
                  ),
                ],
              );

    return LiquidBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          systemOverlayStyle: isDark
              ? SystemUiOverlayStyle.light.copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent,
                )
              : SystemUiOverlayStyle.dark.copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent,
                ),
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!useSideRail) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    isDark ? 'assets/icon_dark.png' : 'assets/icon_light.png',
                    width: 28,
                    height: 28,
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Text(
                titles[_tabIndex],
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ],
          ),
          centerTitle: false,
          actions: [
            if (_tabIndex == 0)
              IconButton(
                onPressed: _controller.triggerRefresh,
                icon: const Icon(Icons.refresh_rounded),
                tooltip: '刷新设备列表',
              ),
          ],
        ),
        body: useSideRail
            ? Row(
                children: [
                  LiquidFloatingSideRail(
                    currentIndex: _tabIndex,
                    items: _navItems,
                    onTap: (i) {
                      setState(() => _tabIndex = i);
                      if (i == 1) _controller.refreshHistory();
                    },
                  ),
                  Expanded(child: content),
                ],
              )
            : content,
        bottomNavigationBar: useSideRail
            ? null
            : LiquidFloatingBottomBar(
                currentIndex: _tabIndex,
                items: _navItems,
                onTap: (i) {
                  setState(() => _tabIndex = i);
                  if (i == 1) _controller.refreshHistory();
                },
              ),
      ),
    );
  }
}
