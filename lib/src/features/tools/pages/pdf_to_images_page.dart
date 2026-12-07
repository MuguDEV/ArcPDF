import 'package:arcpdf/src/shared/theme/arc_icons.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:file_picker/file_picker.dart';

import '../utils/run_tool_action.dart';
import '../utils/page_selection.dart';
import '../tools_service.dart';
import '../widgets/in_app_pdf_selector.dart';
import '../utils/tools_directory_util.dart';
import '../../pdf/home/widgets/pdf_thumbnail.dart';
import '../job_queue.dart';

class PdfToImagesPage extends StatefulWidget {
  const PdfToImagesPage({super.key});

  @override
  State<PdfToImagesPage> createState() => _PdfToImagesPageState();
}

class _PdfToImagesPageState extends State<PdfToImagesPage> {
  String? _selectedFile;
  final _pages = TextEditingController();
  int _dpi = 144;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  PdfImageFormat _format = PdfImageFormat.jpeg;
  int _quality = 90;
  String? _destination;
  String? _estimate;
  bool _estimating = false;

  Future<void> _chooseDestination() async {
    final directory = await FilePicker.getDirectoryPath(
        dialogTitle: 'Choose an output folder');
    if (mounted && directory != null) setState(() => _destination = directory);
  }

  Future<void> _estimateSize() async {
    final input = _selectedFile;
    if (input == null || _estimating) return;
    final range = _pages.text.trim();
    final dpi = _dpi;
    final format = _format;
    final quality = _quality;
    setState(() => _estimating = true);
    Directory? scratch;
    try {
      final pageCount = await ToolsService.readPageCount(input);
      final pages = range.isEmpty
          ? List.generate(pageCount, (index) => index + 1)
          : parsePageSelection(range, pageCount: pageCount);
      if (pages.isEmpty) {
        throw const FormatException('The PDF contains no pages.');
      }
      scratch = await (await getTemporaryDirectory())
          .createTemp('arcpdf_image_sample_');
      final samples = {pages.first, pages[pages.length ~/ 2], pages.last};
      final folder = await ToolsService.pdfToImages(input, scratch.path,
          dpi: dpi,
          format: format,
          quality: quality,
          pageSelection: samples.join(','));
      if (folder == null) {
        throw const FormatException('The sample could not be rendered.');
      }
      var bytes = 0;
      await for (final item in Directory(folder).list()) {
        if (item is File) bytes += await item.length();
      }
      if (mounted &&
          input == _selectedFile &&
          range == _pages.text.trim() &&
          dpi == _dpi &&
          format == _format &&
          quality == _quality) {
        final totalMb = bytes / samples.length * pages.length / 1000000;
        setState(() => _estimate =
            'Estimated: ${totalMb.toStringAsFixed(2)} MB across ${pages.length} images');
      }
    } catch (_) {
      if (mounted) {
        setState(() =>
            _estimate = 'Could not estimate. Check the PDF and page range.');
      }
    } finally {
      await scratch?.delete(recursive: true);
      if (mounted) setState(() => _estimating = false);
    }
  }

  Future<void> _pickFile() async {
    final paths = await InAppPdfSelector.show(context, allowMultiple: false);
    if (!mounted) return;
    if (paths != null && paths.isNotEmpty) {
      setState(() {
        _selectedFile = paths.first;
        _pages.clear();
        _estimate = null;
      });
    }
  }

  Future<void> _extractImages() async {
    final input = _selectedFile;
    if (input == null) return;
    final pageSelection = _pages.text;
    final progress =
        ValueNotifier(const JobProgress(percentage: 0, stage: 'Preparing…'));
    VoidCallback? cancel;
    await runToolAction(context,
        title: 'Extracting Images',
        progress: progress,
        onCancel: () => cancel?.call(),
        action: () async {
          final dir = _destination ??
              await ToolsDirectoryUtil.getDefaultOutputDirectory();
          return ToolsService.pdfToImages(input, dir,
              dpi: _dpi,
              pageSelection: pageSelection,
              format: _format,
              quality: _quality,
              onProgress: (value) => progress.value = value,
              onHandle: (handle) => cancel = handle.cancel);
        });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('PDF to Images')),
      body: Column(
        children: [
          Expanded(
            child: _selectedFile == null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(ArcIcons.images,
                            size: 64,
                            color: theme.colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.5)),
                        const SizedBox(height: 16),
                        Text(
                          'No PDF selected yet.\nTap "Select PDF" to begin.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.7),
                          ),
                        ),
                      ],
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: theme.colorScheme.outlineVariant,
                            ),
                          ),
                          child: Column(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(16),
                                child: SizedBox(
                                  width: 120,
                                  height: 160,
                                  child: PdfThumbnail(
                                      path: _selectedFile!,
                                      isEncrypted: false,
                                      isCorrupted: false),
                                ),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                p.basename(_selectedFile!),
                                maxLines: 2,
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '${(File(_selectedFile!).statSync().size.clamp(0, 0x7fffffffffffffff) / (1024 * 1024)).toStringAsFixed(1)} MB',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),
                        Text('Image format', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 8),
                        SegmentedButton<PdfImageFormat>(
                          segments: const [
                            ButtonSegment(
                                value: PdfImageFormat.jpeg,
                                label: Text('JPEG')),
                            ButtonSegment(
                                value: PdfImageFormat.png, label: Text('PNG')),
                          ],
                          selected: {_format},
                          onSelectionChanged: (value) => setState(() {
                            _format = value.first;
                            _estimate = null;
                          }),
                        ),
                        const SizedBox(height: 20),
                        OutlinedButton(
                          onPressed: _chooseDestination,
                          child: Text(_destination == null
                              ? 'Choose output folder'
                              : p.basename(_destination!)),
                        ),
                        TextButton(
                          onPressed: _estimating ? null : _estimateSize,
                          child: Text(_estimating
                              ? 'Estimating…'
                              : 'Estimate image size'),
                        ),
                        if (_estimate != null) Text(_estimate!),
                        Text('Resolution', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _pages,
                          onChanged: (_) => setState(() => _estimate = null),
                          decoration: const InputDecoration(
                            labelText: 'Pages',
                            hintText: 'All pages, or enter 1-3, 5',
                          ),
                        ),
                        const SizedBox(height: 16),
                        DropdownButtonFormField<int>(
                          initialValue: _dpi,
                          decoration: const InputDecoration(
                            prefixIcon: Icon(ArcIcons.image),
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: 72, child: Text('72 DPI · Small')),
                            DropdownMenuItem(
                                value: 144,
                                child: Text('144 DPI · Recommended')),
                            DropdownMenuItem(
                                value: 216, child: Text('216 DPI · Detailed')),
                            DropdownMenuItem(
                                value: 300, child: Text('300 DPI · Print')),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              setState(() {
                                _dpi = value;
                                _estimate = null;
                              });
                            }
                          },
                        ),
                        if (_format == PdfImageFormat.jpeg) ...[
                          const SizedBox(height: 20),
                          Text('JPEG quality · $_quality%',
                              style: theme.textTheme.titleSmall),
                          Slider(
                            value: _quality.toDouble(),
                            min: 50,
                            max: 100,
                            divisions: 10,
                            label: '$_quality%',
                            onChanged: (value) => setState(() {
                              _quality = value.round();
                              _estimate = null;
                            }),
                          ),
                        ],
                        const SizedBox(height: 20),
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerHighest
                                .withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Row(
                            children: [
                              Icon(ArcIcons.info,
                                  color: theme.colorScheme.primary),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  _format == PdfImageFormat.png
                                      ? 'PNG preserves transparency and sharp graphics but uses more storage.'
                                      : 'JPEG is smaller and works well for scanned or photographic pages.',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _pickFile,
                      child: Text(
                          _selectedFile == null ? 'Select PDF' : 'Change PDF'),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: FilledButton(
                      onPressed: _selectedFile != null ? _extractImages : null,
                      child: const Text('Extract Images'),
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
