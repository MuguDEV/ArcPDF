import 'dart:io';

import 'package:syncfusion_flutter_pdf/pdf.dart' show PdfDocument;
// The public API edits selected fields but cannot clear the Info dictionary
// or detach the catalog XMP stream. Keep those parser accesses in this file.
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/io/pdf_cross_table.dart'
    show PdfCrossTable;
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/pdf_document/pdf_document.dart'
    show PdfDocumentHelper;
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/pdf_document/pdf_document_information.dart'
    show PdfDocumentInformationHelper;
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/primitives/pdf_dictionary.dart'
    show PdfDictionary;
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/primitives/pdf_stream.dart'
    show PdfStream;

List<int> pdfWithoutDocumentProperties(String path) {
  final document = PdfDocument(inputBytes: File(path).readAsBytesSync());
  try {
    final info =
        PdfDocumentInformationHelper.getHelper(document.documentInformation);
    (info.element! as PdfDictionary).clear();
    final catalog = PdfDocumentHelper.getHelper(document).catalog;
    final metadata = PdfCrossTable.dereference(catalog['Metadata']);
    if (metadata is PdfStream) {
      // The writer can keep an unreferenced object in a full rewrite.
      metadata.data = <int>[];
      metadata.clear();
    }
    catalog.remove('Metadata');
    document.fileStructure.incrementalUpdate = false;
    return document.saveSync();
  } finally {
    document.dispose();
  }
}
