import 'dart:io' show Platform;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../core/models.dart';

/// 设计常量：统一的强调色与中性色。
class AppPalette {
  AppPalette._();

  static const accent = Color(0xFF3B5BFF);
  static const accentSoft = Color(0xFF6B85FF);
  static const darkBg = Color(0xFF0B0C0F);
  static const lightBg = Color(0xFFF6F7FB);
  static const mutedLight = Color(0xFF8A8F98);
  static const mutedDark = Color(0xFF9AA0AA);
}

/// 全局预加载与缓存液态玻璃 GLSL FragmentProgram（参考 FlClash / iOS 26 光学折射实现）。
class LiquidGlassShaders {
  LiquidGlassShaders._();

  static final ValueNotifier<FragmentProgram?> programNotifier =
      ValueNotifier<FragmentProgram?>(null);
  static bool _loading = false;

  static bool get supported => ImageFilter.isShaderFilterSupported;

  static Future<void> ensureLoaded() async {
    if (!supported || programNotifier.value != null || _loading) return;
    _loading = true;
    try {
      programNotifier.value = await FragmentProgram.fromAsset(
        'shaders/liquid_glass.frag',
      );
    } catch (_) {
      // 运行环境不支持 FragmentProgram 时自动回退到光学 BackdropFilter 渲染
    } finally {
      _loading = false;
    }
  }
}

/// 参考 FlClash 的 LiquidGlassScope：向下传递当前液态玻璃档位（关闭 / 标准 / 通透）。
class LiquidGlassScope extends InheritedWidget {
  final LiquidGlassMode mode;

  const LiquidGlassScope({
    super.key,
    required this.mode,
    required super.child,
  });

  static LiquidGlassMode of(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<LiquidGlassScope>();
    return scope?.mode ?? LiquidGlassMode.standard;
  }

  @override
  bool updateShouldNotify(LiquidGlassScope oldWidget) => mode != oldWidget.mode;
}

ImageFilter _buildLiquidGlassFilter({
  required FragmentProgram? program,
  required double dpr,
  required double radiusDp,
  required double blurSigma,
  required bool isDark,
  required bool isUltra,
  required bool isFloatingBar,
  required Color tintColor,
  required double tintAlpha,
}) {
  if (program != null && LiquidGlassShaders.supported) {
    final shader = program.fragmentShader();
    // 0, 1: u_size (由 Flutter Impeller 自动注入实际背景纹理像素尺寸)
    shader.setFloat(0, 0.0);
    shader.setFloat(1, 0.0);
    // 2: u_radius (物理像素圆角)
    shader.setFloat(2, radiusDp * dpr);
    // 3: u_bevel (边缘曲率折射带宽度)
    final bevelDp = isFloatingBar
        ? (isUltra ? 20.0 : 15.0)
        : (isUltra ? 15.0 : 11.0);
    shader.setFloat(3, bevelDp * dpr);
    // 4: u_refract (光学折射位移强度)
    final refractDp = isFloatingBar
        ? (isUltra ? 18.0 : 11.5)
        : (isUltra ? 12.5 : 8.0);
    shader.setFloat(4, refractDp * dpr);
    // 5: u_dispersion (RGB 色散强度)
    final dispersion = isFloatingBar
        ? (isUltra ? 0.26 : 0.15)
        : (isUltra ? 0.20 : 0.10);
    shader.setFloat(5, dispersion);
    // 6: u_saturation (色彩饱和度增益)
    shader.setFloat(6, isUltra ? 1.45 : 1.25);
    // 7: u_is_dark
    shader.setFloat(7, isDark ? 1.0 : 0.0);
    // 8: u_ultra
    shader.setFloat(8, isUltra ? 1.0 : 0.0);
    // 9..12: u_tint (vec4 RGBA)
    shader.setFloat(9, tintColor.r);
    shader.setFloat(10, tintColor.g);
    shader.setFloat(11, tintColor.b);
    shader.setFloat(12, tintAlpha);

    final shaderFilter = ImageFilter.shader(shader);
    if (blurSigma <= 0.4) {
      return shaderFilter;
    }
    return ImageFilter.compose(
      outer: shaderFilter,
      inner: ImageFilter.blur(
        sigmaX: blurSigma,
        sigmaY: blurSigma,
        tileMode: TileMode.clamp,
      ),
    );
  }

  // 非 Shader 平台：使用 TileMode.clamp 的纯净高斯模糊（避免 TileMode.mirror 边缘伪影）
  final sigma = isUltra
      ? (blurSigma * 1.15).clamp(4.0, 18.0)
      : blurSigma.clamp(10.0, 22.0);
  return ImageFilter.blur(
    sigmaX: sigma,
    sigmaY: sigma,
    tileMode: TileMode.clamp,
  );
}

class LiquidBackground extends StatelessWidget {
  final Widget child;

  const LiquidBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glassMode = LiquidGlassScope.of(context);

    if (!glassMode.enabled) {
      return ColoredBox(
        color: isDark ? AppPalette.darkBg : AppPalette.lightBg,
        child: child,
      );
    }

    final isUltra = glassMode == LiquidGlassMode.ultra;
    final orbBoost = isUltra ? 1.32 : 1.10;

    return Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? const [
                        Color(0xFF0A1120),
                        Color(0xFF101C36),
                        Color(0xFF091628),
                      ]
                    : const [
                        Color(0xFFE5F0FF),
                        Color(0xFFF3F7FF),
                        Color(0xFFDEF3FA),
                      ],
              ),
            ),
          ),
        ),
        // 右上方主蓝光球（透射右侧设备卡片，体现真实磨砂透光）
        Positioned(
          top: -90,
          right: -40,
          child: IgnorePointer(
            child: Container(
              width: 420,
              height: 420,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    (isDark ? const Color(0xFF3474FF) : const Color(0xFF4B84FF))
                        .withValues(
                      alpha: ((isDark ? 0.30 : 0.24) * orbBoost).clamp(0, 0.45),
                    ),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
        // 中部柔紫光晕（让卡片居中区域也能折射丰富色彩层次）
        Positioned(
          top: 180,
          left: 120,
          child: IgnorePointer(
            child: Container(
              width: 340,
              height: 340,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    (isDark ? const Color(0xFF6B5BFF) : const Color(0xFF8C72FF))
                        .withValues(
                      alpha: ((isDark ? 0.20 : 0.14) * orbBoost).clamp(0, 0.32),
                    ),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
        // 左下青蓝光球（透射导航栏与左栏底部卡片）
        Positioned(
          bottom: -80,
          left: -50,
          child: IgnorePointer(
            child: Container(
              width: 380,
              height: 380,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    (isDark ? const Color(0xFF00C8E0) : const Color(0xFF0EC4DA))
                        .withValues(
                      alpha: ((isDark ? 0.25 : 0.20) * orbBoost).clamp(0, 0.38),
                    ),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(child: child),
      ],
    );
  }
}

/// 单层光学镜面高光边框（严禁叠加第二道内圈描边，彻底杜绝双框伪影）。
class _SpecularRimPainter extends CustomPainter {
  final double radius;
  final bool isDark;
  final bool ultra;
  final bool shaderActive;

  const _SpecularRimPainter({
    required this.radius,
    required this.isDark,
    required this.ultra,
    required this.shaderActive,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (rect.isEmpty) return;

    final scale = shaderActive ? 0.65 : 1.0;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular(radius),
    );
    final hi = (isDark ? (ultra ? 0.36 : 0.26) : (ultra ? 0.92 : 0.80)) * scale;
    final mid = (isDark ? 0.08 : 0.24) * scale;
    final tail = (isDark ? (ultra ? 0.20 : 0.14) : (ultra ? 0.58 : 0.44)) * scale;

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = shaderActive ? 0.9 : 1.05
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: hi.clamp(0.0, 1.0)),
          Colors.white.withValues(alpha: mid.clamp(0.0, 1.0)),
          Colors.white.withValues(alpha: (mid * 0.6).clamp(0.0, 1.0)),
          Colors.white.withValues(alpha: tail.clamp(0.0, 1.0)),
        ],
        stops: const [0.0, 0.32, 0.68, 1.0],
      ).createShader(rect);

    canvas.drawRRect(rrect, rimPaint);
  }

  @override
  bool shouldRepaint(covariant _SpecularRimPainter old) =>
      old.radius != radius ||
      old.isDark != isDark ||
      old.ultra != ultra ||
      old.shaderActive != shaderActive;
}

/// 严格裁去内部区域的纯外阴影绘制器，保证半透明 BackdropFilter 下方绝无黑色实心底垫！
class _OuterShadowPainter extends CustomPainter {
  final double radius;
  final Color color;
  final double blurRadius;
  final Offset offset;

  const _OuterShadowPainter({
    required this.radius,
    required this.color,
    required this.blurRadius,
    required this.offset,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (rect.isEmpty) return;
    final cardRRect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final shadowRRect = cardRRect.shift(offset);

    canvas.save();
    // Clip out the card interior so BackdropFilter samples the clean background, never the dark shadow!
    final clipPath = Path()
      ..addRect(rect.inflate(blurRadius * 2.5 + offset.distance))
      ..addRRect(cardRRect)
      ..fillType = PathFillType.evenOdd;
    canvas.clipPath(clipPath);

    final paint = Paint()
      ..color = color
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, blurRadius * 0.55);
    canvas.drawRRect(shadowRRect, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _OuterShadowPainter old) =>
      old.radius != radius ||
      old.color != color ||
      old.blurRadius != blurRadius ||
      old.offset != offset;
}

/// A single clipped blur for floating menus, separate from scrolling cards.
class GlassMenuSurface extends StatelessWidget {
  const GlassMenuSurface({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    const radius = 26.0;
    final cs = Theme.of(context).colorScheme;
    final mode = LiquidGlassScope.of(context);
    final dark = cs.brightness == Brightness.dark;
    final clear = mode == LiquidGlassMode.ultra;
    final top = Color.alphaBlend(cs.primary.withValues(alpha: dark ? .14 : .08), cs.surface);
    final opacity = clear ? .66 : .82;
    final content = Material(type: MaterialType.transparency, child: child);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: !mode.enabled
          ? ColoredBox(color: cs.surface, child: content)
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: clear ? 12 : 20, sigmaY: clear ? 12 : 20),
              child: CustomPaint(
                foregroundPainter: _SpecularRimPainter(
                  radius: radius, isDark: dark, ultra: clear, shaderActive: false,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        top.withValues(alpha: opacity),
                        cs.surface.withValues(alpha: opacity + .08),
                      ],
                    ),
                  ),
                  child: content,
                ),
              ),
            ),
    );
  }
}

class LiquidGlassCard extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blurSigma;
  final Color? tint;
  /// 是否启用实时 BackdropFilter 背景折射。
  /// 列表中滚动的卡片默认关闭（避免 Android StretchingOverscrollIndicator / FadeSlideIn saveLayer
  /// 隔断背景采样导致滑动后卡片变黑，并避免 Windows ANGLE 局部重绘断层）；
  /// 仅在悬浮弹窗（如接收确认面板）等脱离滚动容器的浮层按需开启。
  final bool enableBackdrop;

  const LiquidGlassCard({
    super.key,
    required this.child,
    this.borderRadius = 20,
    this.padding,
    this.blurSigma = 14,
    this.tint,
    this.enableBackdrop = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glassMode = LiquidGlassScope.of(context);

    // 关闭液态玻璃：简洁高级的纯色实心卡片，无模糊开销
    if (!glassMode.enabled) {
      final solid = tint ?? (isDark ? const Color(0xFF161A24) : Colors.white);
      final content = padding != null
          ? Padding(padding: padding!, child: child)
          : child;
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(borderRadius),
          color: solid,
          border: Border.all(
            width: 1,
            color: (isDark ? Colors.white : Colors.black)
                .withValues(alpha: isDark ? 0.09 : 0.06),
          ),
          boxShadow: isDark
              ? null
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(borderRadius),
          child: Material(
            type: MaterialType.transparency,
            child: content,
          ),
        ),
      );
    }

    LiquidGlassShaders.ensureLoaded();
    final isUltra = glassMode == LiquidGlassMode.ultra;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // 暗色模式下采用清透冰蓝白釉面，避免卡片发黑以及间隙出现阴影色带；自定义 tint 时保留强调色调
    final glazeColor =
        tint ?? (isDark ? const Color(0xFFEAF2FF) : Colors.white);
    final hasCustomTint = tint != null;

    final effectiveBlur = isUltra
        ? (blurSigma * 0.45).clamp(4.0, 8.0)
        : (blurSigma * 0.95).clamp(11.0, 16.0);
    final shaderTintAlpha = isDark
        ? (hasCustomTint ? (isUltra ? 0.18 : 0.26) : (isUltra ? 0.08 : 0.13))
        : (isUltra ? 0.16 : 0.34);

    final paddedChild = padding != null
        ? Padding(padding: padding!, child: child)
        : child;

    // 列表中滚动的玻璃卡片（或 Windows 端）直接使用 GPU 原生多层通透光学玻璃渐变 + 单线镜面高光描边：
    // 1. 彻底消除 Android 滑动 / 过卷拉伸 (StretchingOverscrollIndicator) / FadeSlideIn 导致 BackdropFilter 采样空黑层变黑；
    // 2. 彻底消除 Windows ANGLE 多卡片 BackdropFilter 局部重绘 10px 灰黑断层；
    // 3. 保持 120fps 顺滑滚动，同时让 LiquidBackground 渐变光斑自然透射。
    if (!enableBackdrop || Platform.isWindows) {
      final glassColors = hasCustomTint
          ? [
              glazeColor.withValues(alpha: isDark ? 0.24 : 0.42),
              glazeColor.withValues(alpha: isDark ? 0.12 : 0.24),
            ]
          : (isDark
                ? (isUltra
                      ? [
                          const Color(0xFF9BB8FF).withValues(alpha: 0.12),
                          const Color(0xFF5A7AC0).withValues(alpha: 0.06),
                          const Color(0xFFEAF2FF).withValues(alpha: 0.045),
                        ]
                      : [
                          const Color(0xFF9BB8FF).withValues(alpha: 0.17),
                          const Color(0xFF4B68A8).withValues(alpha: 0.10),
                          const Color(0xFFEAF2FF).withValues(alpha: 0.065),
                        ])
                : (isUltra
                      ? [
                          Colors.white.withValues(alpha: 0.62),
                          const Color(0xFFEAF3FF).withValues(alpha: 0.36),
                        ]
                      : [
                          Colors.white.withValues(alpha: 0.78),
                          const Color(0xFFEAF3FF).withValues(alpha: 0.56),
                        ]));

      return ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: CustomPaint(
          foregroundPainter: _SpecularRimPainter(
            radius: borderRadius,
            isDark: isDark,
            ultra: isUltra,
            shaderActive: false,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(borderRadius),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: glassColors,
              ),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: paddedChild,
            ),
          ),
        ),
      );
    }

    return ValueListenableBuilder<FragmentProgram?>(
      valueListenable: LiquidGlassShaders.programNotifier,
      builder: (context, program, innerChild) {
        final shaderActive = program != null && LiquidGlassShaders.supported;
        final topAlpha = shaderActive
            ? (isDark
                  ? (hasCustomTint ? 0.14 : (isUltra ? 0.08 : 0.12))
                  : (isUltra ? 0.16 : 0.28))
            : (isDark
                  ? (hasCustomTint ? 0.22 : (isUltra ? 0.10 : 0.15))
                  : (isUltra ? 0.38 : 0.62));
        final bottomAlpha = shaderActive
            ? (isDark
                  ? (hasCustomTint ? 0.06 : (isUltra ? 0.03 : 0.05))
                  : (isUltra ? 0.06 : 0.14))
            : (isDark
                  ? (hasCustomTint ? 0.10 : (isUltra ? 0.04 : 0.07))
                  : (isUltra ? 0.20 : 0.40));

        final bodyChild = padding != null
            ? Padding(padding: padding!, child: innerChild)
            : innerChild;

        // 玻璃卡片绝不在 BackdropFilter 外侧叠加黑色外阴影（否则卡片间隙会出现发黑的阴影条，并被模糊回渗进卡片底边）
        return ClipRRect(
          borderRadius: BorderRadius.circular(borderRadius),
          child: BackdropFilter(
            filter: _buildLiquidGlassFilter(
              program: program,
              dpr: dpr,
              radiusDp: borderRadius,
              blurSigma: effectiveBlur,
              isDark: isDark,
              isUltra: isUltra,
              isFloatingBar: false,
              tintColor: glazeColor,
              tintAlpha: shaderTintAlpha,
            ),
            child: CustomPaint(
              foregroundPainter: _SpecularRimPainter(
                radius: borderRadius,
                isDark: isDark,
                ultra: isUltra,
                shaderActive: shaderActive,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(borderRadius),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      glazeColor.withValues(alpha: topAlpha),
                      glazeColor.withValues(alpha: bottomAlpha),
                    ],
                  ),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: bodyChild,
                ),
              ),
            ),
          ),
        );
      },
      child: child,
    );
  }
}

/// 按下缩放反馈（0.97）。
class PressScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;

  const PressScale({super.key, required this.child, this.onTap});

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => setState(() => _down = true),
      onPointerUp: (_) => setState(() => _down = false),
      onPointerCancel: (_) => setState(() => _down = false),
      child: AnimatedScale(
        scale: _down && widget.onTap != null ? 0.97 : 1,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// 入场：淡入 + 轻微上移，可按 index 错开。
class FadeSlideIn extends StatelessWidget {
  final Widget child;
  final int index;

  const FadeSlideIn({super.key, required this.child, this.index = 0});

  @override
  Widget build(BuildContext context) {
    final delay = (index.clamp(0, 8)) * 40;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 240 + delay),
      curve: Curves.easeOutCubic,
      builder: (_, v, c) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, (1 - v) * 8), child: c),
      ),
      child: child,
    );
  }
}

class GlassNavItem {
  final IconData icon;
  final IconData activeIcon;
  final String label;

  const GlassNavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
  });
}

Widget _buildNavShell({
  required BuildContext context,
  required double radius,
  required Widget child,
  double? width,
  double? height,
  EdgeInsetsGeometry? padding,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final glassMode = LiquidGlassScope.of(context);

  if (!glassMode.enabled) {
    return Container(
      width: width,
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        color: isDark ? const Color(0xFF171A22) : Colors.white,
        border: Border.all(
          width: 1,
          color: (isDark ? Colors.white : Colors.black)
              .withValues(alpha: isDark ? 0.10 : 0.07),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.07),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: child,
    );
  }

  LiquidGlassShaders.ensureLoaded();
  final isUltra = glassMode == LiquidGlassMode.ultra;
  final dpr = MediaQuery.devicePixelRatioOf(context);
  final glazeColor = Colors.white;
  final blurSigma = isUltra ? 4.5 : 13.0;
  final shaderTintAlpha = isDark
      ? (isUltra ? 0.08 : 0.13)
      : (isUltra ? 0.16 : 0.34);

  if (Platform.isWindows) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CustomPaint(
        foregroundPainter: _SpecularRimPainter(
          radius: radius,
          isDark: isDark,
          ultra: isUltra,
          shaderActive: false,
        ),
        child: Container(
          width: width,
          height: height,
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isDark
                  ? [
                      const Color(0xFF9BB8FF).withValues(
                        alpha: isUltra ? 0.14 : 0.20,
                      ),
                      const Color(0xFF28395E).withValues(
                        alpha: isUltra ? 0.36 : 0.50,
                      ),
                    ]
                  : [
                      Colors.white.withValues(alpha: isUltra ? 0.72 : 0.86),
                      const Color(0xFFEAF3FF).withValues(
                        alpha: isUltra ? 0.56 : 0.72,
                      ),
                    ],
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: child,
          ),
        ),
      ),
    );
  }

  return ValueListenableBuilder<FragmentProgram?>(
    valueListenable: LiquidGlassShaders.programNotifier,
    builder: (context, program, innerChild) {
      final shaderActive = program != null && LiquidGlassShaders.supported;
      final glassBody = ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: _buildLiquidGlassFilter(
            program: program,
            dpr: dpr,
            radiusDp: radius,
            blurSigma: blurSigma,
            isDark: isDark,
            isUltra: isUltra,
            isFloatingBar: true,
            tintColor: glazeColor,
            tintAlpha: shaderTintAlpha,
          ),
          child: CustomPaint(
            foregroundPainter: _SpecularRimPainter(
              radius: radius,
              isDark: isDark,
              ultra: isUltra,
              shaderActive: shaderActive,
            ),
            child: Container(
              width: width,
              height: height,
              padding: padding,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: shaderActive
                      ? (isDark
                            ? [
                                const Color(0xFFEAF2FF).withValues(
                                  alpha: isUltra ? 0.09 : 0.13,
                                ),
                                const Color(0xFFEAF2FF).withValues(alpha: 0.04),
                              ]
                            : [
                                Colors.white.withValues(
                                  alpha: isUltra ? 0.18 : 0.30,
                                ),
                                Colors.white.withValues(
                                  alpha: isUltra ? 0.05 : 0.12,
                                ),
                              ])
                      : (isDark
                            ? [
                                const Color(0xFFEAF2FF).withValues(
                                  alpha: isUltra ? 0.12 : 0.17,
                                ),
                                const Color(0xFFEAF2FF).withValues(
                                  alpha: isUltra ? 0.05 : 0.08,
                                ),
                              ]
                            : [
                                Colors.white.withValues(
                                  alpha: isUltra ? 0.42 : 0.64,
                                ),
                                const Color(0xFFEAF3FF).withValues(
                                  alpha: isUltra ? 0.24 : 0.46,
                                ),
                              ]),
                ),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: innerChild,
              ),
            ),
          ),
        ),
      );
      if (isDark) {
        return glassBody;
      }
      return CustomPaint(
        painter: _OuterShadowPainter(
          radius: radius,
          color: const Color(0xFF1B45B0)
              .withValues(alpha: isUltra ? 0.10 : 0.07),
          blurRadius: isUltra ? 20 : 14,
          offset: const Offset(0, 6),
        ),
        child: glassBody,
      );
    },
    child: child,
  );
}

/// 竖屏悬浮液态玻璃导航栏（带丝滑滑动的液态胶囊指示器，参考 FlClash / iOS 26）。
class LiquidFloatingBottomBar extends StatelessWidget {
  final int currentIndex;
  final List<GlassNavItem> items;
  final ValueChanged<int> onTap;

  const LiquidFloatingBottomBar({
    super.key,
    required this.currentIndex,
    required this.items,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glassMode = LiquidGlassScope.of(context);
    final compact = MediaQuery.sizeOf(context).width < 360;
    final count = items.length.clamp(1, 8);
    final alignmentX = count <= 1
        ? 0.0
        : -1.0 + (2.0 * currentIndex.clamp(0, count - 1) / (count - 1));

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(compact ? 12 : 22, 0, compact ? 12 : 22, 14),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: _buildNavShell(
              context: context,
              radius: 30,
              height: compact ? 54 : 58,
              padding: const EdgeInsets.all(5),
              child: Stack(
                children: [
                  AnimatedAlign(
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutBack,
                    alignment: Alignment(alignmentX, 0),
                    child: FractionallySizedBox(
                      widthFactor: 1 / count,
                      heightFactor: 1,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          gradient: glassMode.enabled
                              ? LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: isDark
                                      ? [
                                          Colors.white.withValues(alpha: 0.22),
                                          AppPalette.accent.withValues(alpha: 0.26),
                                        ]
                                      : [
                                          Colors.white.withValues(alpha: 0.78),
                                          AppPalette.accent.withValues(alpha: 0.14),
                                        ],
                                )
                              : null,
                          color: glassMode.enabled
                              ? null
                              : _navActive(isDark).withValues(
                                  alpha: isDark ? 0.16 : 0.10,
                                ),
                          border: glassMode.enabled
                              ? Border.all(
                                  width: 0.9,
                                  color: Colors.white.withValues(
                                    alpha: isDark ? 0.30 : 0.88,
                                  ),
                                )
                              : null,
                          boxShadow: glassMode.enabled
                              ? [
                                  BoxShadow(
                                    color: (isDark
                                            ? Colors.black
                                            : AppPalette.accent)
                                        .withValues(alpha: isDark ? 0.20 : 0.10),
                                    blurRadius: 10,
                                    offset: const Offset(0, 2),
                                  ),
                                ]
                              : null,
                        ),
                      ),
                    ),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < items.length; i++)
                        Expanded(
                          child: _FloatingPillTab(
                            item: items[i],
                            selected: i == currentIndex,
                            isDark: isDark,
                            onTap: () => onTap(i),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Color _navActive(bool isDark) =>
    isDark ? const Color(0xFF93A8FF) : AppPalette.accent;
Color _navInactive(bool isDark) =>
    isDark ? Colors.white.withValues(alpha: 0.65) : const Color(0xFF5A6578);

class _FloatingPillTab extends StatelessWidget {
  final GlassNavItem item;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  const _FloatingPillTab({
    required this.item,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final active = _navActive(isDark);
    final inactive = _navInactive(isDark);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              selected ? item.activeIcon : item.icon,
              size: 20,
              color: selected ? active : inactive,
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: selected
                  ? Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Text(
                        item.label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: active,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}

/// 横屏/桌面侧边导航：带液态玻璃与纯色两种质感。
class LiquidFloatingSideRail extends StatelessWidget {
  final int currentIndex;
  final List<GlassNavItem> items;
  final ValueChanged<int> onTap;
  final bool compact;

  const LiquidFloatingSideRail({
    super.key,
    required this.currentIndex,
    required this.items,
    required this.onTap,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glassMode = LiquidGlassScope.of(context);

    return SafeArea(
      right: false,
      child: Center(
        widthFactor: 1,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
          child: _buildNavShell(
            context: context,
            radius: 26,
            width: 60,
            padding: EdgeInsets.symmetric(vertical: compact ? 8 : 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!compact) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: Image.asset(
                      isDark ? 'assets/icon_dark.png' : 'assets/icon_light.png',
                      width: 34,
                      height: 34,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                for (var i = 0; i < items.length; i++) ...[
                  _SideRailTab(
                    item: items[i],
                    selected: i == currentIndex,
                    isDark: isDark,
                    glassEnabled: glassMode.enabled,
                    onTap: () => onTap(i),
                  ),
                  if (i + 1 < items.length) const SizedBox(height: 6),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SideRailTab extends StatelessWidget {
  final GlassNavItem item;
  final bool selected;
  final bool isDark;
  final bool glassEnabled;
  final VoidCallback onTap;

  const _SideRailTab({
    required this.item,
    required this.selected,
    required this.isDark,
    required this.glassEnabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final active = _navActive(isDark);
    final inactive = _navInactive(isDark);

    return Tooltip(
      message: item.label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        hoverColor: (isDark ? const Color(0xFF93A8FF) : AppPalette.accent)
            .withValues(alpha: isDark ? 0.14 : 0.09),
        splashColor: (isDark ? const Color(0xFF93A8FF) : AppPalette.accent)
            .withValues(alpha: isDark ? 0.22 : 0.15),
        highlightColor: (isDark ? const Color(0xFF93A8FF) : AppPalette.accent)
            .withValues(alpha: isDark ? 0.16 : 0.10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: selected && glassEnabled
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isDark
                        ? [
                            Colors.white.withValues(alpha: 0.20),
                            AppPalette.accent.withValues(alpha: 0.28),
                          ]
                        : [
                            Colors.white.withValues(alpha: 0.80),
                            AppPalette.accent.withValues(alpha: 0.15),
                          ],
                  )
                : null,
            color: selected && !glassEnabled
                ? active.withValues(alpha: isDark ? 0.18 : 0.10)
                : null,
            border: selected && glassEnabled
                ? Border.all(
                    width: 0.9,
                    color: Colors.white.withValues(alpha: isDark ? 0.30 : 0.88),
                  )
                : null,
          ),
          child: Icon(
            selected ? item.activeIcon : item.icon,
            size: 22,
            color: selected ? active : inactive,
          ),
        ),
      ),
    );
  }
}
