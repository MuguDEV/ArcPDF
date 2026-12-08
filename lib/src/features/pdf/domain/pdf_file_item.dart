import 'dart:io';

class PdfFileItem {
  PdfFileItem({
    required this.path,
    required this.name,
    required this.sizeBytes,
    required this.lastModified,
    required this.locationLabel,
    this.isEncrypted = false,
    this.isCorrupted = false,
    this.pageCount,
    this.openedAt,
    this.contentRevision,
  });

  final String path;
  final String name;
  final int sizeBytes;
  final DateTime lastModified;
  final String locationLabel;
  final bool isEncrypted;
  final bool isCorrupted;
  final int? pageCount;
  final DateTime? openedAt;
  final String? contentRevision;

  String get cacheKey => path.toLowerCase();

  String get thumbnailVersion => contentRevision == null
      ? '$sizeBytes-${lastModified.microsecondsSinceEpoch}'
      : '$sizeBytes-$contentRevision';

  bool sameScannedValues(PdfFileItem other) =>
      path == other.path &&
      name == other.name &&
      sizeBytes == other.sizeBytes &&
      lastModified == other.lastModified &&
      locationLabel == other.locationLabel &&
      isEncrypted == other.isEncrypted &&
      isCorrupted == other.isCorrupted &&
      pageCount == other.pageCount &&
      openedAt == other.openedAt &&
      contentRevision == other.contentRevision;

  PdfFileItem copyWith({DateTime? openedAt}) {
    return PdfFileItem(
      path: path,
      name: name,
      sizeBytes: sizeBytes,
      lastModified: lastModified,
      locationLabel: locationLabel,
      isEncrypted: isEncrypted,
      isCorrupted: isCorrupted,
      pageCount: pageCount,
      openedAt: openedAt ?? this.openedAt,
      contentRevision: contentRevision,
    );
  }

  static PdfFileItem fromFile(File file,
      {bool isEncrypted = false, bool isCorrupted = false}) {
    final stat = file.statSync();
    final p = file.path;
    final parts = p.split(Platform.pathSeparator);
    return PdfFileItem(
      path: p,
      name: parts.isEmpty ? p : parts.last,
      sizeBytes: stat.size,
      lastModified: stat.modified,
      locationLabel: parts.length > 1 ? parts[parts.length - 2] : 'Storage',
      isEncrypted: isEncrypted,
      isCorrupted: isCorrupted,
    );
  }
}
