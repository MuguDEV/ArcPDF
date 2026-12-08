import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../../domain/pdf_file_item.dart';
import 'pdf_thumbnail.dart';

class PeekOverlay extends StatefulWidget {
  final PdfFileItem item;
  final VoidCallback onDismiss;

  const PeekOverlay({super.key, required this.item, required this.onDismiss});

  @override
  State<PeekOverlay> createState() => _PeekOverlayState();
}

class _PeekOverlayState extends State<PeekOverlay>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 200));
    _controller.forward();
  }

  void _dismiss() {
    // Multiple gesture callbacks (tap/pan/long-press end) can fire for a
    // single release; guard so we only trigger the dismissal once.
    if (_dismissing) return;
    _dismissing = true;
    _controller.reverse().then((_) => widget.onDismiss());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return GestureDetector(
      onTapUp: (_) => _dismiss(),
      onPanEnd: (_) => _dismiss(),
      onLongPressEnd: (_) => _dismiss(),
      behavior: HitTestBehavior.opaque,
      child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            final val = Curves.easeOutCubic.transform(_controller.value);
            return Stack(
              fit: StackFit.expand,
              children: [
                // Blurred background
                BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16 * val, sigmaY: 16 * val),
                  child: Container(
                      color: Colors.black.withValues(alpha: 0.3 * val)),
                ),

                // Center Peek Card
                Center(
                  child: Transform.scale(
                    scale: 0.85 + (0.15 * val),
                    child: Opacity(
                      opacity: val,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32.0),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(16),
                                  boxShadow: [
                                    BoxShadow(
                                      color:
                                          Colors.black.withValues(alpha: 0.2),
                                      blurRadius: 30,
                                      spreadRadius: 10,
                                    )
                                  ]),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(16),
                                child: AspectRatio(
                                  aspectRatio: 1 / 1.4,
                                  child: PdfThumbnail(
                                    path: widget.item.path,
                                    cacheVersion: widget.item.thumbnailVersion,
                                    isEncrypted: widget.item.isEncrypted,
                                    isCorrupted: widget.item.isCorrupted,
                                  ),
                                ),
                              ),
                            )
                                .animate(onPlay: (c) => c.repeat(reverse: true))
                                .scaleXY(
                                  begin: 1.0,
                                  end: 1.03,
                                  duration: 3.seconds,
                                  curve: Curves.easeInOutSine,
                                ),
                            const SizedBox(height: 24),
                            Text(
                              widget.item.name,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }),
    );
  }
}
