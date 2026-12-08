import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/theme/arc_icons.dart';
import '../settings/haptic_service.dart';
import '../settings/settings_controller.dart';
import 'navigation_controller.dart';

/// A compact floating dock over an otherwise transparent navigation area.
class ArcNavBar extends ConsumerWidget {
  const ArcNavBar({super.key, required this.selectedIndex});
  final int selectedIndex;
  static const _icons = [
    ArcIcons.home,
    ArcIcons.favorite,
    ArcIcons.history,
    ArcIcons.tools,
    ArcIcons.settings
  ];
  static const _labels = ['Home', 'Favorites', 'Recent', 'Tools', 'Settings'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final settings = ref.watch(settingsControllerProvider);
    final reduced =
        settings.lowPowerMode || MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : Duration(milliseconds: (200 * settings.animationSpeed).round());
    const itemRadius = BorderRadius.all(Radius.circular(16));
    const dockRadius = BorderRadius.all(Radius.circular(28));
    final media = MediaQuery.of(context);
    final availableWidth = media.size.width - media.padding.horizontal;
    final shortDock = media.size.height <= 480 &&
        availableWidth >= 600 &&
        media.textScaler.scale(16) <= 23;
    return SafeArea(
      top: false,
      minimum: shortDock
          ? const EdgeInsets.fromLTRB(16, 2, 16, 4)
          : const EdgeInsets.fromLTRB(22, 6, 22, 12),
      child: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: shortDock ? 640 : (availableWidth >= 840 ? 480 : 420),
          ),
          child: Material(
            key: const ValueKey('floating-navigation-dock'),
            // Keep the region around the dock completely transparent while a
            // restrained translucent surface protects icon/text contrast over
            // scrolling documents.
            color: colors.surfaceContainerHigh.withValues(alpha: 0.90),
            elevation: 2,
            shadowColor: colors.shadow.withValues(alpha: 0.12),
            shape: RoundedRectangleBorder(
              borderRadius: dockRadius,
              side: BorderSide(
                color: colors.outlineVariant.withValues(alpha: 0.55),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: LayoutBuilder(builder: (context, constraints) {
                final itemWidth = constraints.maxWidth / _labels.length;
                final indicatorWidth = shortDock ? itemWidth - 4 : 46.0;
                var labelHeight = 0.0;
                for (final label in _labels) {
                  final painter = TextPainter(
                    text: TextSpan(
                        text: label, style: theme.textTheme.labelSmall),
                    textDirection: Directionality.of(context),
                    textScaler: MediaQuery.textScalerOf(context),
                  )..layout(maxWidth: itemWidth - 4);
                  if (painter.height > labelHeight) {
                    labelHeight = painter.height;
                  }
                  painter.dispose();
                }
                final visualIndex =
                    Directionality.of(context) == TextDirection.rtl
                        ? _labels.length - 1 - selectedIndex
                        : selectedIndex;
                return SizedBox(
                  height: shortDock ? 48 : 42 + labelHeight,
                  child: Stack(children: [
                    AnimatedPositioned(
                        duration: duration,
                        curve: Curves.easeOutCubic,
                        left: itemWidth * visualIndex +
                            (itemWidth - indicatorWidth) / 2,
                        top: shortDock ? 2 : 0,
                        width: indicatorWidth,
                        height: shortDock ? 44 : 40,
                        child: DecoratedBox(
                            decoration: BoxDecoration(
                                color: colors.onSurface.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(18)))),
                    Row(
                        children: List.generate(_labels.length, (index) {
                      final selected = index == selectedIndex;
                      void activate() {
                        if (!selected) {
                          ref.read(hapticServiceProvider).selectionClick();
                          ref
                              .read(navigationControllerProvider.notifier)
                              .setIndex(index);
                        }
                      }

                      final foreground =
                          selected ? colors.onSurface : colors.onSurfaceVariant;
                      final icon =
                          Icon(_icons[index], size: 22, color: foreground);
                      final label = Text(
                        _labels[index],
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelSmall
                            ?.copyWith(color: foreground),
                      );

                      return Expanded(
                          child: Semantics(
                        label: _labels[index],
                        button: true,
                        selected: selected,
                        onTap: activate,
                        child: Tooltip(
                          message: _labels[index],
                          excludeFromSemantics: true,
                          child: Material(
                            color: Colors.transparent,
                            borderRadius: itemRadius,
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              borderRadius: itemRadius,
                              excludeFromSemantics: true,
                              onTap: activate,
                              child: ExcludeSemantics(
                                child: shortDock
                                    ? Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          icon,
                                          const SizedBox(width: 4),
                                          Flexible(child: label),
                                        ],
                                      )
                                    : Column(children: [
                                        SizedBox(
                                            height: 40,
                                            child: Center(child: icon)),
                                        const SizedBox(height: 2),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 2),
                                          child: label,
                                        ),
                                      ]),
                              ),
                            ),
                          ),
                        ),
                      ));
                    })),
                  ]),
                );
              }),
            ),
          ),
        ),
      ),
    );
  }
}
