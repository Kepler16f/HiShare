import 'dart:io';
import 'dart:ui' show DisplayFeatureType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/app_controller.dart';
import 'core/models.dart';
import 'core/native_bridge.dart';
import 'ui/desktop_tabs.dart';
import 'ui/history_page.dart';
import 'ui/liquid_glass.dart';
import 'ui/settings_page.dart';
import 'ui/transfer_page.dart';
import 'ui/update_dialog.dart';

String? _bundledDesktopFontFamily;

Future<void> _loadWindowsBundledFont() async {
  if (!Platform.isWindows) return;
  try {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = [
      '$exeDir\\data\\fonts\\NotoSansSC-UI.ttf',
      'windows\\fonts\\NotoSansSC-UI.ttf',
    ];
    for (final path in candidates) {
      final file = File(path);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        final loader = FontLoader('hAshareSans')
          ..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
        _bundledDesktopFontFamily = 'hAshareSans';
        return;
      }
    }
  } catch (_) {}
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LiquidGlassShaders.ensureLoaded();
  await _loadWindowsBundledFont();
  final controller = AppController();
  runApp(HaShareApp(controller: controller));
  await controller.initialize();
}

class HaShareApp extends StatefulWidget {
  final AppController controller;

  const HaShareApp({super.key, required this.controller});

  @override
  State<HaShareApp> createState() => _HaShareAppState();

  static ThemeData _buildTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final base = ColorScheme.fromSeed(
      seedColor: AppPalette.accent,
      brightness: brightness,
    );
    final cs = base.copyWith(
      primary: isDark ? const Color(0xFF8FA2FF) : AppPalette.accent,
      secondaryContainer: isDark
          ? const Color(0xFF24355E)
          : const Color(0xFFE6EEFF),
      onSecondaryContainer: isDark
          ? const Color(0xFFC7D5FF)
          : const Color(0xFF2745C8),
      surface: isDark ? const Color(0xFF14161B) : Colors.white,
      onSurface: isDark ? const Color(0xFFE8EAED) : const Color(0xFF15171C),
      onSurfaceVariant: isDark ? AppPalette.mutedDark : AppPalette.mutedLight,
      outlineVariant: isDark
          ? const Color(0xFF2A2D35)
          : const Color(0xFFE4E6EB),
    );
    final shape20 = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
    );
    final fontFamily = _bundledDesktopFontFamily;
    final fontFallback = Platform.isWindows
        ? const <String>['Microsoft YaHei UI', 'Segoe UI', 'sans-serif']
        : null;
    TextStyle? tune(TextStyle? s, double size, FontWeight w) => s?.copyWith(
      fontSize: size,
      fontWeight: w,
      letterSpacing: -0.1,
      fontFamily: fontFamily ?? s.fontFamily,
      fontFamilyFallback: fontFallback,
    );
    final rawBaseText = ThemeData(brightness: brightness).textTheme;
    final baseText = fontFamily != null
        ? rawBaseText.apply(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallback,
          )
        : rawBaseText;
    final interactionTint = isDark
        ? const Color(0xFF9BB0FF)
        : AppPalette.accent;
    return ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
      scaffoldBackgroundColor: Colors.transparent,
      splashFactory: InkRipple.splashFactory,
      hoverColor: interactionTint.withValues(alpha: isDark ? 0.08 : 0.05),
      focusColor: interactionTint.withValues(alpha: isDark ? 0.11 : 0.07),
      highlightColor: interactionTint.withValues(alpha: isDark ? 0.12 : 0.08),
      splashColor: interactionTint.withValues(alpha: isDark ? 0.18 : 0.13),
      textTheme: baseText.copyWith(
        headlineSmall: tune(baseText.headlineSmall, 28, FontWeight.w600),
        titleLarge: tune(baseText.titleLarge, 20, FontWeight.w600),
        titleMedium: tune(baseText.titleMedium, 16, FontWeight.w600),
        titleSmall: tune(baseText.titleSmall, 14, FontWeight.w600),
        bodyMedium: tune(baseText.bodyMedium, 14, FontWeight.w400),
        bodySmall: tune(baseText.bodySmall, 13, FontWeight.w400),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        },
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        backgroundColor: isDark ? const Color(0xFF181A20) : Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: shape20,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style:
            FilledButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ).copyWith(
              overlayColor: WidgetStateProperty<Color?>.fromMap({
                WidgetState.pressed: interactionTint.withValues(
                  alpha: isDark ? 0.24 : 0.16,
                ),
                WidgetState.hovered: interactionTint.withValues(
                  alpha: isDark ? 0.14 : 0.09,
                ),
              }),
            ),
      ),
      textButtonTheme: TextButtonThemeData(
        style:
            TextButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ).copyWith(
              overlayColor: WidgetStateProperty<Color?>.fromMap({
                WidgetState.pressed: interactionTint.withValues(
                  alpha: isDark ? 0.18 : 0.12,
                ),
                WidgetState.hovered: interactionTint.withValues(
                  alpha: isDark ? 0.10 : 0.07,
                ),
              }),
            ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          overlayColor: WidgetStateProperty<Color?>.fromMap({
            WidgetState.pressed: interactionTint.withValues(
              alpha: isDark ? 0.20 : 0.13,
            ),
            WidgetState.hovered: interactionTint.withValues(
              alpha: isDark ? 0.11 : 0.07,
            ),
          }),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
      dividerTheme: DividerThemeData(
        color: cs.outlineVariant.withValues(alpha: 0.6),
        thickness: 1,
      ),
      listTileTheme: const ListTileThemeData(
        contentPadding: EdgeInsets.symmetric(horizontal: 16),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        linearMinHeight: 4,
        linearTrackColor: cs.primary.withValues(alpha: 0.12),
      ),
    );
  }
}

class _HaShareAppState extends State<HaShareApp> {
  AppController get _controller => widget.controller;
  late final ThemeData _lightTheme = HaShareApp._buildTheme(Brightness.light);
  late final ThemeData _darkTheme = HaShareApp._buildTheme(Brightness.dark);
  late ThemeMode _themeMode = _controller.themeMode;
  late LiquidGlassMode _glassMode = _controller.liquidGlassMode;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncVisualPrefs);
  }

  void _syncVisualPrefs() {
    if (_themeMode != _controller.themeMode ||
        _glassMode != _controller.liquidGlassMode) {
      setState(() {
        _themeMode = _controller.themeMode;
        _glassMode = _controller.liquidGlassMode;
      });
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_syncVisualPrefs);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LiquidGlassScope(
      mode: _glassMode,
      child: MaterialApp(
        title: 'hAshare',
        debugShowCheckedModeBanner: false,
        themeMode: _themeMode,
        theme: _lightTheme,
        darkTheme: _darkTheme,
        home: HomeShell(controller: _controller),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  final AppController controller;

  const HomeShell({super.key, required this.controller});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  AppController get _controller => widget.controller;
  int _tabIndex = 0;
  int? _shownConfirmId;
  bool _confirmSheetOpen = false;
  ModalBottomSheetRoute<void>? _confirmRoute;
  bool? _lastWindowDark;
  DesktopTabs? _desktopTabs;
  ({bool rail, bool twoColumns, double gap, bool compact})? _desktopLayout;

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
    _controller.onSharedFileImport = () {
      if (mounted && _tabIndex != 0) setState(() => _tabIndex = 0);
    };
    WidgetsBinding.instance.addPostFrameCallback((_) => _onStateChanged());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _onStateChanged();
      _controller.refreshReceiveOverlayPermission();
      _controller.refreshLanInterfaces();
      if (_controller.snapshot.running) {
        _controller.triggerRefresh();
      }
    }
  }

  void _showBanner(String msg, bool isError, {SnackBarAction? action}) {
    if (!mounted) return;
    final cs = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        action: action,
        backgroundColor: isError ? cs.errorContainer : null,
        content: Text(
          msg,
          style: TextStyle(color: isError ? cs.onErrorContainer : null),
        ),
      ),
    );
  }

  void _onEventToast(CoreEvent ev, String? receiveFolderUri) {
    if (Platform.isAndroid &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    if (ev.kind == 'send_ok' || ev.kind == 'recv_ok') {
      HapticFeedback.lightImpact();
    }
    final clip = ev.clipText;
    if (ev.kind == 'clip' && clip != null) {
      final uri = Uri.tryParse(clip.trim());
      final link =
          uri != null &&
          ['https', 'http'].contains(uri.scheme) &&
          uri.host.isNotEmpty;
      _showBanner(
        link ? '已复制来自 ${uri.host} 的链接' : '已收到剪贴板文本',
        false,
        action: SnackBarAction(
          label: link ? '打开链接' : '复制',
          onPressed: () {
            if (link) {
              _controller.openUrl(clip.trim());
            } else {
              Clipboard.setData(ClipboardData(text: clip));
            }
          },
        ),
      );
      return;
    }
    final isErr = ev.kind.endsWith('_err');
    _showBanner(
      '${ev.title}：${ev.body}',
      isErr,
      action: receiveFolderUri == null
          ? null
          : SnackBarAction(
              label: '打开保存位置',
              onPressed: () =>
                  _controller.openAndroidReceiveLocation(receiveFolderUri),
            ),
    );
  }

  Future<void> _showUpdateDialog(UpdateCheckResult update) async {
    if (!mounted) return;
    await showUpdateDialog(
      context: context,
      currentVersion: _controller.appVersion,
      update: update,
      onUpdateNow: () => _controller.startBackgroundUpdate(update),
      onOpenUrl: (url) => _controller.openUrl(url),
    );
  }

  void _onStateChanged() {
    if (!mounted) return;
    _desktopTabs = null;
    final canShowUi =
        !Platform.isAndroid ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (canShowUi) _controller.scheduleAutomaticUpdateCheck();
    final pending = _controller.snapshot.pendingConfirm;
    if (pending != null &&
        canShowUi &&
        _shownConfirmId != pending.id &&
        !_confirmSheetOpen) {
      _shownConfirmId = pending.id;
      _confirmSheetOpen = true;
      if (Platform.isWindows) {
        NativeBridge.bringToFront();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _controller.snapshot.pendingConfirm?.id != pending.id) {
          return;
        }
        if (Platform.isAndroid &&
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed) {
          _confirmSheetOpen = false;
          _shownConfirmId = null;
          return;
        }
        _openConfirmSheet(pending.id);
      });
    } else if (pending == null && _confirmSheetOpen) {
      _confirmSheetOpen = false;
      final route = _confirmRoute;
      if (route != null && route.isActive) {
        route.navigator?.removeRoute(route);
      }
    }
    setState(() {});
  }

  Future<void> _openConfirmSheet(int confirmId) async {
    final navigator = Navigator.of(context);
    final localizations = MaterialLocalizations.of(context);
    final route = ModalBottomSheetRoute<void>(
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: navigator.context,
      ),
      barrierLabel: localizations.scrimLabel,
      modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor,
      isScrollControlled: false,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return AnimatedBuilder(
          animation: _controller,
          builder: (_, _) {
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
                  enableBackdrop: !Platform.isWindows,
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
                                  style: Theme.of(ctx).textTheme.titleMedium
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
                          color: cs.surfaceContainerHighest.withValues(
                            alpha: 0.6,
                          ),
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
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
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
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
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
    _confirmRoute = route;
    await navigator.push(route);
    if (identical(_confirmRoute, route)) {
      _confirmRoute = null;
      _confirmSheetOpen = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onStateChanged);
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
    // 窗口尺寸类：
    //  < 600 → 底部胶囊栏 + 单栏
    //  横屏且宽 >= 560，或宽 >= 840 → 侧边窄栏 + 双栏（手机横屏也适用）
    // 竖屏 600–840 的平板仍保持底部栏，避免内容被挤压。
    final useSideRail = size.width >= 840 || (isLandscape && size.width >= 560);
    final contentWidth = size.width - (useSideRail ? 74.0 : 0.0);
    final useTwoColumn =
        contentWidth >= 680 ||
        (isLandscape && contentWidth >= 500) ||
        (hasVerticalHinge && contentWidth >= 620);
    // 横屏矮屏：压缩 AppBar / 间距，把纵向空间还给内容
    final compact = isLandscape && size.height < 480;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (Platform.isWindows && _lastWindowDark != isDark) {
      _lastWindowDark = isDark;
      NativeBridge.setWindowDarkMode(isDark);
    }
    final titles = ['hAshare', '传输记录', '设置'];

    final desktop = Platform.isWindows || Platform.isLinux;
    List<Widget> pages() => [
      TransferPage(
        active: _tabIndex == 0,
        controller: _controller,
        useTwoColumn: useTwoColumn,
        hasBottomBar: !useSideRail,
        hingeGap: hingeGap,
        compact: compact,
      ),
      HistoryPage(
        controller: _controller,
        useTwoColumn: useTwoColumn,
        hasBottomBar: !useSideRail,
        hingeGap: hingeGap,
        compact: compact,
      ),
      SettingsPage(
        controller: _controller,
        useTwoColumn: useTwoColumn,
        hasBottomBar: !useSideRail,
        hingeGap: hingeGap,
        compact: compact,
      ),
    ];
    // Flutter still lays out the active page with the new constraints. Avoid
    // rebuilding its entire widget tree for every pixel inside one layout mode.
    if (desktop) {
      final layout = (
        rail: useSideRail,
        twoColumns: useTwoColumn,
        gap: hingeGap,
        compact: compact,
      );
      if (_desktopTabs?.index != _tabIndex || _desktopLayout != layout) {
        _desktopLayout = layout;
        _desktopTabs = DesktopTabs(index: _tabIndex, children: pages());
      }
    }
    final content = !_controller.initialized
        ? const Center(child: CircularProgressIndicator())
        : _controller.initError != null
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('核心初始化失败：${_controller.initError}'),
            ),
          )
        : _desktopTabs ?? IndexedStack(index: _tabIndex, children: pages());

    return LiquidBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          toolbarHeight: compact ? 44 : 56,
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
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: compact ? 18 : 22,
                  letterSpacing: -0.3,
                ),
              ),
            ],
          ),
          centerTitle: false,
          actions: [
            if (Platform.isWindows && _tabIndex == 0)
              IconButton(
                onPressed: _controller.openReceiveFolder,
                icon: const Icon(Icons.folder_open_rounded),
                tooltip: '打开接收文件夹',
              ),
            if (_tabIndex == 0)
              IconButton(
                onPressed: _controller.triggerRefresh,
                icon: const Icon(Icons.refresh_rounded),
                tooltip: '刷新设备列表',
              ),
          ],
        ),
        // Keep the desktop viewport mounted when the rail moves to the bottom.
        body: desktop || useSideRail
            ? Row(
                children: [
                  if (useSideRail)
                    LiquidFloatingSideRail(
                      currentIndex: _tabIndex,
                      items: _navItems,
                      compact: compact,
                      onTap: (i) {
                        setState(() => _tabIndex = i);
                        if (i == 1) _controller.refreshHistory();
                      },
                    ),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1100),
                        child: content,
                      ),
                    ),
                  ),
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
