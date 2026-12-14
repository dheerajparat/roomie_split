import 'package:flutter/material.dart';

class FloatingNavItem {
  final IconData icon;
  final IconData activeIcon;
  final String label;

  const FloatingNavItem({
    required this.icon,
    IconData? activeIcon,
    required this.label,
  }) : activeIcon = activeIcon ?? icon;
}

/// Floating pill bottom navigation bar where every item stays visible,
/// only the active item displays its label beside its icon, and horizontal
/// sliding across the bar navigates smoothly between tabs.
class FloatingRoomNav extends StatefulWidget {
  final TabController controller;
  final List<FloatingNavItem> items;

  const FloatingRoomNav({
    super.key,
    required this.controller,
    required this.items,
  });

  @override
  State<FloatingRoomNav> createState() => _FloatingRoomNavState();
}

class _FloatingRoomNavState extends State<FloatingRoomNav> {
  double? _dragFraction;

  void _updateDragAt(double localX, double width) {
    if (width <= 0 || widget.items.isEmpty) return;
    final clamped = (localX / width).clamp(0.0, 0.9999);
    final targetIndex = (clamped * widget.items.length).floor();
    setState(() => _dragFraction = clamped);
    if (targetIndex != widget.controller.index) {
      widget.controller.animateTo(
        targetIndex,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _handleDragEnd(DragEndDetails details) {
    final v = details.primaryVelocity ?? 0;
    if (_dragFraction == null && v.abs() > 220) {
      final delta = v < 0 ? 1 : -1;
      final next = (widget.controller.index + delta).clamp(
        0,
        widget.items.length - 1,
      );
      widget.controller.animateTo(next);
    }
    if (mounted) {
      setState(() => _dragFraction = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final barWidth = constraints.maxWidth;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (d) =>
                  _updateDragAt(d.localPosition.dx, barWidth),
              onHorizontalDragUpdate: (d) =>
                  _updateDragAt(d.localPosition.dx, barWidth),
              onHorizontalDragEnd: _handleDragEnd,
              onHorizontalDragCancel: () =>
                  setState(() => _dragFraction = null),
              child: Material(
                elevation: 10,
                shadowColor: scheme.shadow.withAlpha(70),
                color: scheme.surfaceContainerHigh,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30),
                  side: BorderSide(
                    color: scheme.outlineVariant.withAlpha(140),
                    width: 1,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 7,
                  ),
                  child: AnimatedBuilder(
                    animation: widget.controller.animation ?? widget.controller,
                    builder: (context, _) {
                      final animVal =
                          widget.controller.animation?.value ??
                          widget.controller.index.toDouble();
                      final activeIndex = animVal.round().clamp(
                        0,
                        widget.items.length - 1,
                      );

                      return Row(
                        children: [
                          for (var i = 0; i < widget.items.length; i++)
                            _buildItem(
                              item: widget.items[i],
                              index: i,
                              isActive: i == activeIndex,
                              scheme: scheme,
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildItem({
    required FloatingNavItem item,
    required int index,
    required bool isActive,
    required ColorScheme scheme,
  }) {
    return Expanded(
      flex: isActive ? 3 : 1,
      child: Semantics(
        button: true,
        selected: isActive,
        label: item.label,
        child: Tooltip(
          message: item.label,
          child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: () => widget.controller.animateTo(
              index,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
            ),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              height: 44,
              padding: EdgeInsets.symmetric(horizontal: isActive ? 12 : 4),
              decoration: BoxDecoration(
                color: isActive ? scheme.primaryContainer : Colors.transparent,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.max,
                children: [
                  Icon(
                    isActive ? item.activeIcon : item.icon,
                    size: 21,
                    color: isActive
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                  if (isActive) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          item.label,
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
