import 'package:flutter/material.dart';
import '../../../shared/widgets/arc_content_width.dart';

/// Tool inputs and final actions share the same readable column.
class ToolScaffold extends StatelessWidget {
  const ToolScaffold({
    super.key,
    this.appBar,
    this.backgroundColor,
    this.maxWidth = 720,
    required this.body,
  });

  final PreferredSizeWidget? appBar;
  final Color? backgroundColor;
  final double maxWidth;
  final Widget body;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: appBar,
        backgroundColor: backgroundColor,
        body: ArcContentWidth(maxWidth: maxWidth, child: body),
      );
}
