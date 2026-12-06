import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../shared/widgets/dynamic_island_notification.dart';

class OfficeViewerScreen extends StatelessWidget {
  const OfficeViewerScreen({
    super.key,
    required this.path,
    required this.name,
  });

  static const _formats = ['doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt'];

  final String path;
  final String name;

  static Future<void> pick(BuildContext context) async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: _formats,
      );
      if (!context.mounted || result == null) return;
      final file = result.files.single;
      final path = file.path;
      if (path == null) {
        DynamicIslandNotification.show(
            context, 'The document could not be read.');
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => OfficeViewerScreen(path: path, name: file.name),
        ),
      );
    } on PlatformException {
      if (context.mounted) {
        DynamicIslandNotification.show(
            context, 'The document picker could not open.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: Text(name, overflow: TextOverflow.ellipsis),
      ),
      body: SafeArea(
        top: false,
        child: AndroidView(
          key: ValueKey((path, dark)),
          viewType: 'com.arcpdf.app/office_document',
          creationParams: {'path': path, 'dark': dark},
          creationParamsCodec: const StandardMessageCodec(),
        ),
      ),
    );
  }
}
