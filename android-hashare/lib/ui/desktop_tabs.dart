import 'package:flutter/material.dart';

/// Retain visited pages and their scroll positions without laying them all out
/// on every window resize. Navigation remains controlled by the shell.
class DesktopTabs extends StatefulWidget {
  const DesktopTabs({super.key, required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  State<DesktopTabs> createState() => _DesktopTabsState();
}

class _DesktopTabsState extends State<DesktopTabs> {
  late final PageController _controller = PageController(
    initialPage: widget.index,
    keepPage: false,
  );

  @override
  void didUpdateWidget(DesktopTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      _controller.jumpToPage(widget.index);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageView.builder(
    controller: _controller,
    physics: const NeverScrollableScrollPhysics(),
    itemCount: widget.children.length,
    itemBuilder: (context, index) => _RetainedPage(
      active: index == widget.index,
      child: widget.children[index],
    ),
  );
}

class _RetainedPage extends StatefulWidget {
  const _RetainedPage({required this.active, required this.child});
  final bool active;
  final Widget child;

  @override
  State<_RetainedPage> createState() => _RetainedPageState();
}

class _RetainedPageState extends State<_RetainedPage>
    with AutomaticKeepAliveClientMixin {
  // PageView also updates cached elements when its builder changes. Reuse
  // the inactive subtree so its LayoutBuilders are not dirtied on every tick.
  // Apply the initial deactivation once (e.g. disable transfer shortcuts).
  late Widget _page = widget.child;

  @override
  void didUpdateWidget(_RetainedPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active || oldWidget.active) _page = widget.child;
  }

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return TickerMode(
      enabled: widget.active,
      child: ExcludeFocus(excluding: !widget.active, child: _page),
    );
  }
}
