import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../shared/theme/arc_icons.dart';
import '../job_queue.dart';
import '../pdf_page_tools.dart';
import '../utils/run_tool_action.dart';
import '../utils/tools_directory_util.dart';
import '../widgets/tool_scaffold.dart';
import '../widgets/in_app_pdf_selector.dart';

enum PageUtility {
  numbers('Add page numbers', 'Choose a position and starting number',
      ArcIcons.listNumbers),
  watermark('Add watermark', 'Stamp text or a logo on selected pages',
      ArcIcons.stamp),
  images('Extract embedded images', 'Save the images inside a PDF',
      ArcIcons.images),
  flatten(
      'Flatten PDF', 'Make form fields and annotations static', ArcIcons.merge),
  contactSheet('Create contact sheet', 'Print several pages on one sheet',
      ArcIcons.grid);

  const PageUtility(this.title, this.subtitle, this.icon);
  final String title;
  final String subtitle;
  final IconData icon;
}

class PdfPageUtilityPage extends StatefulWidget {
  const PdfPageUtilityPage({super.key, required this.tool});

  final PageUtility tool;

  @override
  State<PdfPageUtilityPage> createState() => _PdfPageUtilityPageState();
}

class _PdfPageUtilityPageState extends State<PdfPageUtilityPage> {
  final _selection = TextEditingController();
  final _start = TextEditingController(text: '1');
  final _text = TextEditingController();
  StampPosition _position = StampPosition.bottomCenter;
  String? _source;
  String? _logo;
  double _opacity = .3;
  bool _running = false;
  bool _flattenForms = true;
  bool _flattenAnnotations = true;
  int _pagesPerSheet = 4;
  bool _landscape = false;
  bool _labels = true;

  @override
  void dispose() {
    _selection.dispose();
    _start.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _selectPdf() async {
    final paths = await InAppPdfSelector.show(context, allowMultiple: false);
    if (!mounted || paths == null || paths.isEmpty) return;
    setState(() {
      _source = paths.first;
      _selection.clear();
    });
  }

  Future<void> _pickLogo() async {
    try {
      final result = await FilePicker.pickFiles(
          type: FileType.custom, allowedExtensions: ['jpg', 'jpeg', 'png']);
      final logo = result?.files.single.path;
      if (mounted && logo != null) setState(() => _logo = logo);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('The image picker could not open.')));
      }
    }
  }

  Future<void> _run() async {
    final input = _source;
    if (input == null || _running) return;
    final tool = widget.tool;
    final selection = _selection.text;
    final start = int.tryParse(_start.text) ?? -1;
    final watermark = _text.text;
    final logo = _logo;
    final position = _position;
    final opacity = _opacity;
    final forms = _flattenForms;
    final annotations = _flattenAnnotations;
    final pagesPerSheet = _pagesPerSheet;
    final landscape = _landscape;
    final labels = _labels;
    final progress =
        ValueNotifier(const JobProgress(percentage: 0, stage: 'Opening PDF…'));
    List<String> outputs = [];
    setState(() => _running = true);
    try {
      await runToolAction(
        context,
        title: tool.title,
        inputPaths: [input],
        progress: tool == PageUtility.images || tool == PageUtility.contactSheet
            ? progress
            : null,
        outputFiles: tool == PageUtility.images ? () => outputs : null,
        successMessage: tool == PageUtility.images
            ? (_) =>
                'Saved ${outputs.length} embedded ${outputs.length == 1 ? 'image' : 'images'}.'
            : null,
        action: () async {
          final folder = await ToolsDirectoryUtil.getDefaultOutputDirectory();
          if (tool == PageUtility.images) {
            outputs = await PdfPageTools.extractImages(input, folder, selection,
                onProgress: (value) => progress.value = value);
            return outputs.first;
          }
          final label = switch (tool) {
            PageUtility.numbers => 'Numbered',
            PageUtility.watermark => 'Watermarked',
            PageUtility.flatten => 'Flattened',
            PageUtility.contactSheet => 'ContactSheet',
            PageUtility.images => 'Images',
          };
          final path = p.join(
              folder, '${label}_${DateTime.now().microsecondsSinceEpoch}.pdf');
          if (tool == PageUtility.flatten) {
            return PdfPageTools.flatten(input, path,
                forms: forms, annotations: annotations);
          }
          if (tool == PageUtility.contactSheet) {
            return PdfPageTools.contactSheet(input, path, selection,
                pagesPerSheet: pagesPerSheet,
                landscape: landscape,
                labels: labels,
                onProgress: (value) => progress.value = value);
          }
          return PdfPageTools.stamp(
            input,
            path,
            kind: tool == PageUtility.numbers
                ? PageStamp.numbers
                : PageStamp.watermark,
            selection: selection,
            position: position,
            start: start,
            text: watermark,
            imagePath: logo,
            opacity: opacity,
          );
        },
      );
    } finally {
      progress.dispose();
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tool = widget.tool;
    return ToolScaffold(
      appBar: AppBar(title: Text(tool.title)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            OutlinedButton.icon(
              onPressed: _running ? null : _selectPdf,
              icon: const Icon(ArcIcons.folderOpen),
              label:
                  Text(_source == null ? 'Select PDF' : p.basename(_source!)),
            ),
            const SizedBox(height: 12),
            if (tool != PageUtility.flatten)
              TextField(
                controller: _selection,
                enabled: !_running,
                decoration: const InputDecoration(
                  labelText: 'Pages',
                  hintText: 'All pages',
                  helperText: 'Use commas and ranges, such as 1, 3-5.',
                  helperMaxLines: 3,
                ),
              ),
            const SizedBox(height: 12),
            if (tool == PageUtility.numbers) ...[
              TextField(
                controller: _start,
                enabled: !_running,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(labelText: 'Start at'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<StampPosition>(
                isExpanded: true,
                initialValue: _position,
                decoration: const InputDecoration(labelText: 'Position'),
                items: [
                  for (final (position, label) in [
                    (StampPosition.topLeft, 'Top left'),
                    (StampPosition.topCenter, 'Top center'),
                    (StampPosition.topRight, 'Top right'),
                    (StampPosition.bottomLeft, 'Bottom left'),
                    (StampPosition.bottomCenter, 'Bottom center'),
                    (StampPosition.bottomRight, 'Bottom right'),
                  ])
                    DropdownMenuItem(value: position, child: Text(label)),
                ],
                onChanged: _running
                    ? null
                    : (position) => setState(() => _position = position!),
              ),
            ],
            if (tool == PageUtility.watermark) ...[
              if (_logo == null)
                TextField(
                  controller: _text,
                  enabled: !_running,
                  maxLength: 160,
                  decoration:
                      const InputDecoration(labelText: 'Watermark text'),
                ),
              if (_logo != null)
                ListTile(
                  title: Text(p.basename(_logo!)),
                  trailing: IconButton(
                    tooltip: 'Remove image watermark',
                    onPressed:
                        _running ? null : () => setState(() => _logo = null),
                    icon: const Icon(ArcIcons.close),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: _running ? null : _pickLogo,
                icon: const Icon(ArcIcons.image),
                label: Text(_logo == null ? 'Use an image' : 'Change image'),
              ),
              const SizedBox(height: 12),
              Text('Opacity · ${(_opacity * 100).round()}%'),
              Slider(
                value: _opacity,
                min: .1,
                divisions: 18,
                label: '${(_opacity * 100).round()}%',
                semanticFormatterCallback: (value) =>
                    'Watermark opacity, ${(value * 100).round()} percent',
                onChanged: _running
                    ? null
                    : (value) => setState(() => _opacity = value),
              ),
            ],
            if (tool == PageUtility.images)
              const Text(
                  'Saves each embedded photo at its original pixel size.'),
            if (tool == PageUtility.flatten) ...[
              SwitchListTile(
                title: const Text('Form fields'),
                value: _flattenForms,
                onChanged: _running
                    ? null
                    : (value) => setState(() => _flattenForms = value),
              ),
              SwitchListTile(
                title: const Text('Annotations'),
                value: _flattenAnnotations,
                onChanged: _running
                    ? null
                    : (value) => setState(() => _flattenAnnotations = value),
              ),
            ],
            if (tool == PageUtility.contactSheet) ...[
              DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: _pagesPerSheet,
                decoration:
                    const InputDecoration(labelText: 'Pages per A4 sheet'),
                items: [
                  for (final count in [2, 4, 6, 9])
                    DropdownMenuItem(value: count, child: Text('$count')),
                ],
                onChanged: _running
                    ? null
                    : (value) => setState(() => _pagesPerSheet = value!),
              ),
              SwitchListTile(
                title: const Text('Landscape'),
                value: _landscape,
                onChanged: _running
                    ? null
                    : (value) => setState(() => _landscape = value),
              ),
              SwitchListTile(
                title: const Text('Show page labels'),
                value: _labels,
                onChanged: _running
                    ? null
                    : (value) => setState(() => _labels = value),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _source != null &&
                      !_running &&
                      (tool != PageUtility.flatten ||
                          _flattenForms ||
                          _flattenAnnotations)
                  ? _run
                  : null,
              child: Text(
                  tool == PageUtility.images ? 'Extract images' : 'Save copy'),
            ),
          ],
        ),
      ),
    );
  }
}
