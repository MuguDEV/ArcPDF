import 'package:arcpdf/src/shared/theme/arc_icons.dart';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:open_file/open_file.dart';
import 'package:path_provider/path_provider.dart';

import '../tools_service.dart';
import '../utils/run_tool_action.dart';
import '../utils/tools_directory_util.dart';
import '../job_queue.dart';

class ImagesToPdfPage extends StatefulWidget {
  const ImagesToPdfPage({super.key});

  @override
  State<ImagesToPdfPage> createState() => _ImagesToPdfPageState();
}

class _ImagesToPdfPageState extends State<ImagesToPdfPage> {
  final List<String> _selectedFiles = [];
  double _margin = 24;
  ImagePdfPageSize _pageSize = ImagePdfPageSize.a4;

  Future<void> _pickFiles() async {
    FilePickerResult? result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'heic', 'heif'],
      allowMultiple: true,
    );

    if (mounted && result != null) {
      setState(() {
        _selectedFiles.addAll(result.paths
            .whereType<String>()
            .where((path) => !_selectedFiles.contains(path)));
      });
    }
  }

  Future<void> _convert() async {
    if (_selectedFiles.isEmpty) return;
    final progress =
        ValueNotifier(const JobProgress(percentage: 0, stage: 'Preparing…'));
    VoidCallback? cancel;
    await runToolAction(context,
        title: 'Converting',
        progress: progress,
        onCancel: () => cancel?.call(),
        action: () async {
          final dir = await ToolsDirectoryUtil.getDefaultOutputDirectory();
          Directory? staging;
          try {
            final paths = <String>[];
            for (final path in _selectedFiles) {
              if (!const ['.heic', '.heif']
                  .contains(p.extension(path).toLowerCase())) {
                paths.add(path);
                continue;
              }
              staging ??= await (await getTemporaryDirectory())
                  .createTemp('arcpdf_heic_');
              final codec = await instantiateImageCodec(
                  await File(path).readAsBytes(),
                  targetWidth: 2800,
                  allowUpscaling: false);
              try {
                final frame = await codec.getNextFrame();
                try {
                  final bytes =
                      await frame.image.toByteData(format: ImageByteFormat.png);
                  if (bytes == null) {
                    throw const FormatException(
                        'The HEIC image could not be decoded.');
                  }
                  final file =
                      File(p.join(staging.path, '${paths.length}.png'));
                  await file.writeAsBytes(bytes.buffer
                      .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
                  paths.add(file.path);
                } finally {
                  frame.image.dispose();
                }
              } finally {
                codec.dispose();
              }
            }
            return await ToolsService.imagesToPdf(
                paths,
                p.join(dir,
                    'ImagesToPDF_${DateTime.now().microsecondsSinceEpoch}.pdf'),
                pageSize: _pageSize,
                margin: _margin,
                onProgress: (value) => progress.value = value,
                onHandle: (handle) => cancel = handle.cancel);
          } finally {
            await staging?.delete(recursive: true);
          }
        });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Images to PDF')),
      body: Column(
        children: [
          Expanded(
            child: _selectedFiles.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(ArcIcons.image,
                            size: 64,
                            color: theme.colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.5)),
                        const SizedBox(height: 16),
                        Text(
                          'No images selected yet.\nTap "Add Images" to begin.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.7),
                          ),
                        ),
                      ],
                    ),
                  )
                : ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    padding: const EdgeInsets.symmetric(
                        vertical: 16, horizontal: 16),
                    itemCount: _selectedFiles.length,
                    onReorderItem: (oldIndex, newIndex) {
                      setState(() {
                        final item = _selectedFiles.removeAt(oldIndex);
                        _selectedFiles.insert(newIndex, item);
                      });
                    },
                    proxyDecorator: (child, index, animation) {
                      return AnimatedBuilder(
                        animation: animation,
                        builder: (BuildContext context, Widget? child) {
                          final double animValue =
                              Curves.easeInOut.transform(animation.value);
                          final double elevation = lerpDouble(0, 8, animValue)!;
                          return Material(
                            elevation: elevation,
                            color: Colors.transparent,
                            shadowColor: Colors.black26,
                            borderRadius: BorderRadius.circular(24),
                            child: child,
                          );
                        },
                        child: child,
                      );
                    },
                    itemBuilder: (context, index) {
                      final path = _selectedFiles[index];
                      final file = File(path);
                      final sizeBytes =
                          file.existsSync() ? file.lengthSync() : 0;
                      final sizeStr = sizeBytes < 1024 * 1024
                          ? '${(sizeBytes / 1024).toStringAsFixed(0)} KB'
                          : '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';

                      return Container(
                        key: ValueKey(path),
                        margin: const EdgeInsets.only(bottom: 12.0),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: theme.colorScheme.outlineVariant
                                .withValues(alpha: 0.5),
                            width: 1.0,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(16),
                                child: Image.file(file,
                                    width: 56, height: 72, fit: BoxFit.cover),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.basename(path),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          theme.textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        height: 1.2,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme
                                            .surfaceContainerHighest,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(ArcIcons.storage,
                                              size: 12,
                                              color: theme.colorScheme
                                                  .onSurfaceVariant),
                                          const SizedBox(width: 4),
                                          Text(
                                            sizeStr,
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                              color: theme
                                                  .colorScheme.onSurfaceVariant,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: Icon(ArcIcons.view,
                                            color: theme.colorScheme.primary,
                                            size: 22),
                                        onPressed: () => OpenFile.open(path),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      IconButton(
                                        icon: Icon(ArcIcons.remove,
                                            color: theme.colorScheme.error,
                                            size: 22),
                                        onPressed: () => setState(() =>
                                            _selectedFiles.removeAt(index)),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  ReorderableDragStartListener(
                                    index: index,
                                    child: MouseRegion(
                                      cursor: SystemMouseCursors.grab,
                                      child: Icon(ArcIcons.drag,
                                          color: theme
                                              .colorScheme.onSurfaceVariant
                                              .withValues(alpha: 0.5)),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (_selectedFiles.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: DropdownButtonFormField<double>(
                initialValue: _margin,
                decoration: const InputDecoration(labelText: 'Margins'),
                items: const [
                  DropdownMenuItem(value: 0, child: Text('None')),
                  DropdownMenuItem(value: 24, child: Text('Standard')),
                  DropdownMenuItem(value: 48, child: Text('Wide')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _margin = value);
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: DropdownButtonFormField<ImagePdfPageSize>(
              initialValue: _pageSize,
              decoration: const InputDecoration(
                labelText: 'PDF page size',
                prefixIcon: Icon(ArcIcons.document),
              ),
              items: const [
                DropdownMenuItem(
                  value: ImagePdfPageSize.a4,
                  child: Text('A4 · Recommended'),
                ),
                DropdownMenuItem(
                  value: ImagePdfPageSize.letter,
                  child: Text('US Letter'),
                ),
                DropdownMenuItem(
                  value: ImagePdfPageSize.fitImage,
                  child: Text('Fit image · 144 DPI'),
                ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _pageSize = value);
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _pickFiles,
                      child: const Text('Add Images'),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: FilledButton(
                      onPressed: _selectedFiles.isNotEmpty ? _convert : null,
                      child: const Text('Convert to PDF'),
                    ),
                  ),
                ],
              ),
            ),
          )
        ],
      ),
    );
  }
}
