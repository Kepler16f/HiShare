import 'dart:io';

import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'liquid_glass.dart';

class SettingsPage extends StatelessWidget {
  final AppController controller;
  final bool useTwoColumn;
  final bool hasBottomBar;
  final double hingeGap;
  final bool compact;

  const SettingsPage({
    super.key,
    required this.controller,
    required this.useTwoColumn,
    required this.hasBottomBar,
    this.hingeGap = 16,
    this.compact = false,
  });

  Future<void> _editPorts(BuildContext context) async {
    final tcpCtrl = TextEditingController(
      text: controller.configuredTcpPort.toString(),
    );
    final udpCtrl = TextEditingController(
      text: controller.configuredUdpPort.toString(),
    );
    final res = await showDialog<(int, int)>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('自定义协议端口'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '• TCP 传输端口可自由修改（1024–65535），不影响与华为分享 / 鸿蒙 / HiShare 互通。\n'
                '• UDP 发现端口默认 5684（华为分享协议固定使用 5684）；若被荣耀/华为系统分享占用，HiShare 会自动复用或切入兼容模式，仅在私有 HiShare 互通避冲突时建议更改。',
                style: Theme.of(ctx).textTheme.bodySmall
                    ?.copyWith(height: 1.45),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: tcpCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'TCP 传输监听端口（默认 5684）',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: udpCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'UDP 设备发现端口（默认 5684）',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, (5684, 5684)),
            child: const Text('恢复默认'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final tcp = int.tryParse(tcpCtrl.text.trim()) ?? 5684;
              final udp = int.tryParse(udpCtrl.text.trim()) ?? 5684;
              Navigator.pop(ctx, (tcp, udp));
            },
            child: const Text('保存并重启监听'),
          ),
        ],
      ),
    );
    if (res != null) {
      await controller.updatePorts(tcpPort: res.$1, udpPort: res.$2);
    }
  }

  Future<void> _editName(BuildContext context) async {
    final ctrl = TextEditingController(text: controller.snapshot.deviceName);
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('设备显示名称'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 32,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText: '输入对端设备看到的名称',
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
      await controller.updateDeviceName(res.trim());
    }
  }

  String _idleShutdownLabel(int minutes) => minutes == 0 ? '禁用' : '$minutes 分钟';

  Future<void> _editIdleShutdown(BuildContext context) async {
    final minutes = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('闲置自动关闭'),
        children: [
          for (final minutes in AppController.idleShutdownOptions)
            ListTile(
              title: Text(_idleShutdownLabel(minutes)),
              selected: controller.idleShutdownMinutes == minutes,
              trailing: controller.idleShutdownMinutes == minutes
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.pop(ctx, minutes),
            ),
        ],
      ),
    );
    if (minutes != null) await controller.setIdleShutdownMinutes(minutes);
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = hasBottomBar ? 104.0 : (compact ? 12.0 : 24.0);

    if (useTwoColumn) {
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
              child: ListView(
                padding: EdgeInsets.only(bottom: bottomPad),
                children: [
                  _buildAppearanceSection(context),
                  const SizedBox(height: 14),
                  _buildGeneralSection(context),
                  const SizedBox(height: 14),
                  _buildAdvancedSection(context),
                ],
              ),
            ),
            SizedBox(width: hingeGap),
            Expanded(
              child: ListView(
                padding: EdgeInsets.only(bottom: bottomPad),
                children: [_buildAboutSection(context)],
              ),
            ),
          ],
        ),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: ListView(
          padding: EdgeInsets.fromLTRB(20, 8, 20, bottomPad),
          children: [
            _buildAppearanceSection(context),
            const SizedBox(height: 14),
            _buildGeneralSection(context),
            const SizedBox(height: 14),
            _buildAdvancedSection(context),
            const SizedBox(height: 14),
            _buildAboutSection(context),
          ],
        ),
      ),
    );
  }

  Widget _buildAppearanceSection(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final glassMode = controller.liquidGlassMode;
    final glassOn = glassMode.enabled;

    return _sectionCard(
      context,
      title: '外观与显示',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.dark_mode_outlined,
                    size: 22,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Text(
                      '深色模式',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<ThemeMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment<ThemeMode>(
                      value: ThemeMode.system,
                      icon: Icon(Icons.brightness_auto_rounded, size: 16),
                      label: Text('跟随系统'),
                    ),
                    ButtonSegment<ThemeMode>(
                      value: ThemeMode.light,
                      icon: Icon(Icons.light_mode_rounded, size: 16),
                      label: Text('浅色'),
                    ),
                    ButtonSegment<ThemeMode>(
                      value: ThemeMode.dark,
                      icon: Icon(Icons.dark_mode_rounded, size: 16),
                      label: Text('深色'),
                    ),
                  ],
                  selected: {controller.themeMode},
                  onSelectionChanged: (set) {
                    if (set.isNotEmpty) {
                      controller.setThemeMode(set.first);
                    }
                  },
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        SwitchListTile(
          secondary: const Icon(Icons.blur_on_rounded),
          title: const Text('液态玻璃效果'),
          subtitle: const Text('参考 FlClash 折射高光玻璃卡片与悬浮导航栏；关闭可切换为纯色极简'),
          value: glassOn,
          onChanged: controller.setLiquidGlassEnabled,
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: glassOn
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: Row(
                    children: [
                      const SizedBox(width: 36),
                      Text(
                        '玻璃质感',
                        style: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: SegmentedButton<LiquidGlassMode>(
                          showSelectedIcon: false,
                          style: SegmentedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          segments: const [
                            ButtonSegment<LiquidGlassMode>(
                              value: LiquidGlassMode.standard,
                              label: Text('标准'),
                            ),
                            ButtonSegment<LiquidGlassMode>(
                              value: LiquidGlassMode.ultra,
                              label: Text('通透'),
                            ),
                          ],
                          selected: {
                            glassMode == LiquidGlassMode.ultra
                                ? LiquidGlassMode.ultra
                                : LiquidGlassMode.standard,
                          },
                          onSelectionChanged: (set) {
                            if (set.isNotEmpty) {
                              controller.setLiquidGlassMode(set.first);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  Widget _buildGeneralSection(BuildContext context) {
    final snap = controller.snapshot;
    return _sectionCard(
      context,
      title: '常规设置',
      children: [
        ListTile(
          leading: const Icon(Icons.badge_outlined),
          title: const Text('本机名称'),
          subtitle: Text(snap.deviceName),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _editName(context),
        ),
        const Divider(height: 1),
        SwitchListTile(
          secondary: const Icon(Icons.bolt_rounded),
          title: const Text('自动接收文件'),
          subtitle: const Text('开启后跳过 30 秒确认弹窗直接保存来件'),
          value: snap.autoAccept,
          onChanged: controller.setAutoAccept,
        ),
        if (Platform.isAndroid) ...[
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.picture_in_picture_alt_outlined),
            title: const Text('接收确认悬浮窗'),
            subtitle: Text(
              controller.receiveOverlayAllowed
                  ? '已允许在桌面和其他应用上方显示接收确认和进度'
                  : '授予权限后可全局显示接收确认、进度和保存位置入口',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: controller.openReceiveOverlaySettings,
          ),
        ],
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.folder_outlined),
          title: const Text('文件保存位置'),
          subtitle: Platform.isAndroid
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(controller.publicDirLabel),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: controller.pickSaveDirectory,
                          child: const Text('更改目录'),
                        ),
                        TextButton(
                          onPressed: controller.openReceiveFolder,
                          child: const Text('打开位置'),
                        ),
                        if (controller.hasCustomSaveDir)
                          TextButton(
                            onPressed: controller.resetSaveDirectory,
                            child: const Text('恢复默认'),
                          ),
                      ],
                    ),
                  ],
                )
              : Text(
                  controller.hasCustomSaveDir
                      ? '${controller.publicDirLabel}（点击更换）'
                      : '${controller.publicDirLabel}（默认 · 点击自定义目录）',
                ),
          trailing: Platform.isAndroid
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (Platform.isWindows)
                      IconButton(
                        tooltip: '打开保存位置',
                        onPressed: controller.openReceiveFolder,
                        icon: const Icon(Icons.folder_open_rounded, size: 20),
                      ),
                    if (controller.hasCustomSaveDir)
                      TextButton(
                        onPressed: controller.resetSaveDirectory,
                        child: const Text('恢复默认'),
                      ),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
          onTap: controller.pickSaveDirectory,
        ),
        if (Platform.isAndroid) ...[
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.timer_outlined),
            title: const Text('闲置自动关闭'),
            subtitle: Text(_idleShutdownLabel(controller.idleShutdownMinutes)),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _editIdleShutdown(context),
          ),
          const Divider(height: 1),
          SwitchListTile(
            secondary: const Icon(Icons.folder_open_outlined),
            title: const Text('接收后显示保存位置入口'),
            subtitle: const Text('在全局接收面板和系统通知中提供打开保存位置的按钮'),
            value: controller.showReceiveLocation,
            onChanged: controller.setShowReceiveLocation,
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.dashboard_customize_outlined),
            title: const Text('下拉快捷开关'),
            subtitle: const Text('添加到系统下拉控制中心，随时一键开启或关闭互传'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: controller.requestAddQuickTile,
          ),
        ],
        if (Platform.isWindows) ...[
          const Divider(height: 1),
          SwitchListTile(
            secondary: const Icon(Icons.power_settings_new_rounded),
            title: const Text('开机自动启动'),
            subtitle: const Text('登录 Windows 时静默启动并驻留系统托盘'),
            value: controller.autostart,
            onChanged: controller.setAutostart,
          ),
          const Divider(height: 1),
          SwitchListTile(
            secondary: const Icon(Icons.picture_in_picture_alt_outlined),
            title: const Text('关闭窗口时最小化到托盘'),
            subtitle: const Text('保持后台监听，随时接收手机和平板发来的文件'),
            value: controller.minimizeToTray,
            onChanged: controller.setMinimizeToTray,
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(
              Icons.exit_to_app_rounded,
              color: Theme.of(context).colorScheme.error,
            ),
            title: Text(
              '退出 HiShare',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            subtitle: const Text('停止后台监听并彻底关闭程序'),
            onTap: controller.exitDesktopApp,
          ),
        ],
      ],
    );
  }

  Widget _buildAdvancedSection(BuildContext context) {
    final snap = controller.snapshot;
    final nics = controller.lanInterfaces;
    final cs = Theme.of(context).colorScheme;

    return LiquidGlassCard(
      borderRadius: 22,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: false,
          leading: Icon(Icons.tune_rounded, color: cs.primary),
          title: const Text(
            '高级设置',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          ),
          subtitle: Text(
            '网卡诊断、协议端口与设备指纹',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          children: [
            const Divider(height: 1),
            SwitchListTile(
              secondary: const Icon(Icons.school_outlined),
              title: const Text('校园网跨网段支持'),
              subtitle: const Text('默认关闭。开启后支持跨网段搜索、IP 单播探测及跨子网传输协商'),
              value: snap.campusMode,
              onChanged: controller.setCampusMode,
            ),
            if (snap.campusMode && snap.probeSubnets.isNotEmpty) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '已记忆的跨段 /24 网段（刷新自动单播）',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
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
                            onDeleted: () => controller.removeProbeSubnet(sub),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            if (snap.campusMode && snap.probeIps.isNotEmpty) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '已保存的校园网单播探测 IP',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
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
                            onDeleted: () => controller.removeProbeIp(ip),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.fingerprint_rounded),
              title: const Text('设备身份指纹'),
              subtitle: Text(
                snap.identityShort.isEmpty ? '初始化中...' : snap.identityShort,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.router_outlined),
              title: const Text('协议端口（点击自定义）'),
              subtitle: Text(
                snap.udpFallback
                    ? 'TCP ${snap.port} · UDP ${snap.udpPort}（兼容绑定 ${snap.udpBoundPort}）'
                    : 'TCP ${snap.port}（传文件） · UDP ${snap.udpPort}（发现）',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _editPorts(context),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.wifi_rounded),
              title: const Text('已检测到的局域网网卡'),
              subtitle: Text(
                nics.isEmpty
                    ? '未检测到活动 Wi-Fi / 局域网 IPv4'
                    : nics
                          .map((n) => '${n['name']}: ${n['ip']} / ${n['mask']}')
                          .join('\n'),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
              trailing: IconButton(
                icon: const Icon(Icons.refresh_rounded),
                onPressed: controller.triggerRefresh,
                tooltip: '刷新网卡',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAboutSection(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return _sectionCard(
      context,
      title: '关于 HiShare',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.asset(
                  isDark ? 'assets/icon_dark.png' : 'assets/icon_light.png',
                  width: 50,
                  height: 50,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'HiShare',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '跨生态局域网快传 · 鸿蒙 / iPad / HiShare 互通',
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
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.new_releases_outlined),
          title: const Text('版本号'),
          subtitle: Text(
            controller.downloadingUpdate
                ? 'v${controller.appVersion} · 正在后台下载新版本...'
                : 'v${controller.appVersion}（点击检查应用内更新）',
          ),
          trailing: controller.checkingUpdate
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                )
              : FilledButton.tonal(
                  onPressed: () => controller.checkForUpdates(silent: false),
                  child: const Text('检查更新'),
                ),
          onTap: controller.checkingUpdate
              ? null
              : () => controller.checkForUpdates(silent: false),
        ),
        const Divider(height: 1),
        SwitchListTile(
          secondary: const Icon(Icons.system_update_outlined),
          title: const Text('启动时检查更新'),
          subtitle: const Text('打开应用时自动检查 GitHub 新版本并支持后台下载'),
          value: controller.autoCheckUpdate,
          onChanged: controller.setAutoCheckUpdate,
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.person_outline_rounded),
          title: const Text('开发者'),
          subtitle: const Text(AppController.developerName),
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.code_rounded),
          title: const Text('本项目仓库'),
          subtitle: const Text(AppController.projectRepoUrl),
          trailing: const Icon(Icons.open_in_new_rounded, size: 18),
          onTap: () => controller.openUrl(AppController.projectRepoUrl),
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.account_tree_outlined),
          title: const Text('上游项目仓库（HiShare）'),
          subtitle: const Text(AppController.upstreamRepoUrl),
          trailing: const Icon(Icons.open_in_new_rounded, size: 18),
          onTap: () => controller.openUrl(AppController.upstreamRepoUrl),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(14),
          child: Text(
            Platform.isWindows
                ? '核心协议移植自上游开源项目 HiShare（Copyright (c) 2026 LCH · github.com/SoulLinkIly/HiShare），遵循 PolyForm Noncommercial 1.0.0 许可协议；桌面端内置开源字体 Noto Sans SC（SIL OFL 1.1），仅供个人及非商业用途。'
                : '核心协议移植自上游开源项目 HiShare（Copyright (c) 2026 LCH · github.com/SoulLinkIly/HiShare），遵循 PolyForm Noncommercial 1.0.0 许可协议，仅供个人及非商业用途。',
            style: TextStyle(
              fontSize: 11.5,
              color: cs.onSurfaceVariant,
              height: 1.45,
            ),
          ),
        ),
      ],
    );
  }

  Widget _sectionCard(
    BuildContext context, {
    required String title,
    required List<Widget> children,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 8),
          child: Text(
            title,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: cs.onSurfaceVariant,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
          ),
        ),
        LiquidGlassCard(borderRadius: 22, child: Column(children: children)),
      ],
    );
  }
}
