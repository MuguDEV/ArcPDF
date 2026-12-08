import 'package:flutter/material.dart';
import '../../../shared/theme/arc_icons.dart';
import '../../../shared/theme/arc_theme.dart';

/// Lays out only the tool rows near the viewport, with natural text heights.
class SliverToolCollection extends StatelessWidget {
  const SliverToolCollection({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      SliverLayoutBuilder(builder: (context, constraints) {
        final largeText = MediaQuery.textScalerOf(context).scale(16) > 22;
        final columns = children.length == 1
            ? 1
            : switch (constraints.crossAxisExtent) {
                >= 1040 when !largeText => 4,
                >= 700 when !largeText => 3,
                >= 760 when largeText => 2,
                >= 330 when !largeText => 2,
                _ => 1,
              };
        return SliverList.builder(
          itemCount: (children.length + columns - 1) ~/ columns,
          itemBuilder: (context, index) {
            final row = index * columns;
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: columns == 1
                  ? children[row]
                  : IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var col = 0; col < columns; col++) ...[
                            if (col > 0) const SizedBox(width: 12),
                            Expanded(
                              child: row + col < children.length
                                  ? children[row + col]
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ],
                      ),
                    ),
            );
          },
        );
      });
}

class ToolCard extends StatelessWidget {
  const ToolCard(
      {super.key,
      required this.title,
      required this.subtitle,
      required this.icon,
      required this.onTap});
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 22;
    final badge = Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(12)),
        child: Icon(icon, size: 22, color: colors.onSurface));
    final content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(subtitle,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: colors.onSurfaceVariant)),
        ]);
    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: ArcContrast.isHigh(context)
              ? BorderSide(color: colors.outline, width: 2)
              : BorderSide.none),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: largeText
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [badge, const SizedBox(height: 12), content])
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                      Row(children: [
                        badge,
                        const Spacer(),
                        Icon(ArcIcons.forward,
                            size: 18, color: colors.onSurfaceVariant)
                      ]),
                      const SizedBox(height: 16),
                      content
                    ]),
        ),
      ),
    );
  }
}
