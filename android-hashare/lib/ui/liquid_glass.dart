import 'dart:ui';

import 'package:flutter/material.dart';

class LiquidBackground extends StatelessWidget {
  final Widget child;

  const LiquidBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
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
                        Color(0xFF0A101D),
                        Color(0xFF0E1729),
                        Color(0xFF0A1424),
                      ]
                    : const [
                        Color(0xFFEEF4FF),
                        Color(0xFFF6F9FF),
                        Color(0xFFEAF7FA),
                      ],
              ),
            ),
          ),
        ),
        Positioned(
          top: -90,
          right: -60,
          child: Container(
            width: 260,
            height: 260,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  (isDark ? const Color(0xFF0A66FF) : const Color(0xFF3A8BFF))
                      .withValues(alpha: isDark ? 0.24 : 0.18),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
        Positioned(
          bottom: -70,
          left: -70,
          child: Container(
            width: 280,
            height: 280,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  (isDark ? const Color(0xFF00C2D4) : const Color(0xFF00C8D7))
                      .withValues(alpha: isDark ? 0.20 : 0.16),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
        Positioned.fill(child: child),
      ],
    );
  }
}

class LiquidGlassCard extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blurSigma;
  final Color? tint;

  const LiquidGlassCard({
    super.key,
    required this.child,
    this.borderRadius = 22,
    this.padding,
    this.blurSigma = 18,
    this.tint,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseTint = tint ??
        (isDark
            ? const Color(0xFF1A253A)
            : Colors.white);

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(borderRadius),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                baseTint.withValues(alpha: isDark ? 0.56 : 0.72),
                baseTint.withValues(alpha: isDark ? 0.34 : 0.48),
              ],
            ),
            border: Border.all(
              width: 1.1,
              color: (isDark ? Colors.white : Colors.white)
                  .withValues(alpha: isDark ? 0.14 : 0.78),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.06),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: child,
        ),
      ),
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
    final cs = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 360;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(compact ? 12 : 22, 0, compact ? 12 : 22, 14),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(32),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: Container(
                  height: compact ? 58 : 64,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(32),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: isDark
                          ? [
                              const Color(0xFF1D2940).withValues(alpha: 0.76),
                              const Color(0xFF101829).withValues(alpha: 0.68),
                            ]
                          : [
                              Colors.white.withValues(alpha: 0.80),
                              const Color(0xFFEAF3FF).withValues(alpha: 0.64),
                            ],
                    ),
                    border: Border.all(
                      width: 1.2,
                      color: Colors.white.withValues(alpha: isDark ? 0.18 : 0.88),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: (isDark ? Colors.black : const Color(0xFF0A58FF))
                            .withValues(alpha: isDark ? 0.45 : 0.14),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < items.length; i++)
                        Expanded(
                          child: _FloatingPillTab(
                            item: items[i],
                            selected: i == currentIndex,
                            isDark: isDark,
                            colorScheme: cs,
                            onTap: () => onTap(i),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FloatingPillTab extends StatelessWidget {
  final GlassNavItem item;
  final bool selected;
  final bool isDark;
  final ColorScheme colorScheme;
  final VoidCallback onTap;

  const _FloatingPillTab({
    required this.item,
    required this.selected,
    required this.isDark,
    required this.colorScheme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final activeColor = isDark ? const Color(0xFF66B7FF) : colorScheme.primary;
    final inactiveColor = isDark
        ? Colors.white.withValues(alpha: 0.66)
        : const Color(0xFF475569);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        height: double.infinity,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          gradient: selected
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? [
                          const Color(0xFF1B76FF).withValues(alpha: 0.34),
                          const Color(0xFF00C2D4).withValues(alpha: 0.22),
                        ]
                      : [
                          const Color(0xFF0A58FF).withValues(alpha: 0.14),
                          const Color(0xFF00B8D4).withValues(alpha: 0.12),
                        ],
                )
              : null,
          border: selected
              ? Border.all(
                  width: 1,
                  color: Colors.white.withValues(alpha: isDark ? 0.22 : 0.75),
                )
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              selected ? item.activeIcon : item.icon,
              size: 21,
              color: selected ? activeColor : inactiveColor,
            ),
            const SizedBox(width: 6),
            Text(
              item.label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? activeColor : inactiveColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class LiquidFloatingSideRail extends StatelessWidget {
  final int currentIndex;
  final List<GlassNavItem> items;
  final ValueChanged<int> onTap;

  const LiquidFloatingSideRail({
    super.key,
    required this.currentIndex,
    required this.items,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;

    return SafeArea(
      right: false,
      child: Center(
        widthFactor: 1,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 6, 12),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: Container(
                width: 78,
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: isDark
                        ? [
                            const Color(0xFF1D2940).withValues(alpha: 0.76),
                            const Color(0xFF101829).withValues(alpha: 0.66),
                          ]
                        : [
                            Colors.white.withValues(alpha: 0.80),
                            const Color(0xFFEAF3FF).withValues(alpha: 0.64),
                          ],
                  ),
                  border: Border.all(
                    width: 1.2,
                    color: Colors.white.withValues(alpha: isDark ? 0.18 : 0.88),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: (isDark ? Colors.black : const Color(0xFF0A58FF))
                          .withValues(alpha: isDark ? 0.35 : 0.10),
                      blurRadius: 20,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.asset(
                        isDark ? 'assets/icon_dark.png' : 'assets/icon_light.png',
                        width: 40,
                        height: 40,
                      ),
                    ),
                    const SizedBox(height: 16),
                    for (var i = 0; i < items.length; i++) ...[
                      _SideRailTab(
                        item: items[i],
                        selected: i == currentIndex,
                        isDark: isDark,
                        colorScheme: cs,
                        onTap: () => onTap(i),
                      ),
                      if (i + 1 < items.length) const SizedBox(height: 8),
                    ],
                  ],
                ),
              ),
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
  final ColorScheme colorScheme;
  final VoidCallback onTap;

  const _SideRailTab({
    required this.item,
    required this.selected,
    required this.isDark,
    required this.colorScheme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final activeColor = isDark ? const Color(0xFF66B7FF) : colorScheme.primary;
    final inactiveColor = isDark
        ? Colors.white.withValues(alpha: 0.66)
        : const Color(0xFF475569);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: selected
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? [
                          const Color(0xFF1B76FF).withValues(alpha: 0.34),
                          const Color(0xFF00C2D4).withValues(alpha: 0.22),
                        ]
                      : [
                          const Color(0xFF0A58FF).withValues(alpha: 0.14),
                          const Color(0xFF00B8D4).withValues(alpha: 0.12),
                        ],
                )
              : null,
          border: selected
              ? Border.all(
                  width: 1,
                  color: Colors.white.withValues(alpha: isDark ? 0.22 : 0.78),
                )
              : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? item.activeIcon : item.icon,
              size: 22,
              color: selected ? activeColor : inactiveColor,
            ),
            const SizedBox(height: 4),
            Text(
              item.label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? activeColor : inactiveColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
