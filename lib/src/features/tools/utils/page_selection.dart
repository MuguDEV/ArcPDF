/// Parse the complete selection or reject it; never silently drop bad tokens.
/// [pageCount] bounds expansion before allocating ranges.
List<int> parsePageSelection(String input, {required int pageCount}) {
  final pages = <int>{};
  for (final token in input.split(',')) {
    final match = RegExp(r'^\s*(\d+)\s*(?:-\s*(\d+)\s*)?$').firstMatch(token);
    if (match == null) throw const FormatException('Invalid page selection');
    final start = int.tryParse(match[1]!);
    final end = int.tryParse(match[2] ?? match[1]!);
    if (start == null ||
        end == null ||
        start < 1 ||
        end < start ||
        end > pageCount) {
      throw const FormatException('Page selection is outside the document');
    }
    for (var page = start; page <= end; page++) {
      pages.add(page);
    }
  }
  return pages.toList();
}

typedef PageSelectionGroup = ({int start, int end, List<int> pages});

enum PdfSplitMode { ranges, interval, oddAndEven }

typedef PdfSplitGroup = ({String filename, PageSelectionGroup selection});

List<PdfSplitGroup> planPdfSplit(String input,
    {required int pageCount, required PdfSplitMode mode}) {
  if (pageCount < 1) throw const FormatException('The PDF has no pages.');
  if (mode == PdfSplitMode.oddAndEven) {
    return [
      for (final (first, name) in [(1, 'odd'), (2, 'even')])
        if (first <= pageCount)
          (
            filename: '${name}_pages.pdf',
            selection: (
              start: first,
              end: pageCount - (pageCount - first) % 2,
              pages: [
                for (var page = first; page <= pageCount; page += 2) page
              ],
            ),
          ),
    ];
  }
  final groups = mode == PdfSplitMode.ranges
      ? parsePageSelectionGroups(input, pageCount: pageCount)
      : _intervalGroups(input, pageCount);
  return [
    for (final group in groups)
      (
        filename: group.start == group.end
            ? 'page_${group.start}.pdf'
            : 'pages_${group.start}-${group.end}.pdf',
        selection: group,
      ),
  ];
}

List<PageSelectionGroup> _intervalGroups(String input, int pageCount) {
  final interval = int.tryParse(input.trim());
  if (interval == null || interval < 1) {
    throw const FormatException('Enter at least one page per file.');
  }
  final size = interval.clamp(1, pageCount);
  return [
    for (var start = 1; start <= pageCount; start += size)
      (
        start: start,
        end: (start + size - 1).clamp(start, pageCount),
        pages: [
          for (var page = start;
              page < start + size && page <= pageCount;
              page++)
            page,
        ],
      ),
  ];
}

/// Parses each comma-separated token as an independent output file.
List<PageSelectionGroup> parsePageSelectionGroups(String input,
    {required int pageCount}) {
  final groups = <PageSelectionGroup>[];
  final claimedPages = <int>{};
  for (final token in input.split(',')) {
    final match = RegExp(r'^\s*(\d+)\s*(?:-\s*(\d+)\s*)?$').firstMatch(token);
    if (match == null) throw const FormatException('Invalid page selection');
    final start = int.tryParse(match[1]!);
    final end = int.tryParse(match[2] ?? match[1]!);
    if (start == null ||
        end == null ||
        start < 1 ||
        end < start ||
        end > pageCount) {
      throw const FormatException('Page selection is outside the document');
    }
    final pages = <int>[];
    for (var page = start; page <= end; page++) {
      if (claimedPages.add(page)) pages.add(page);
    }
    if (pages.isNotEmpty) groups.add((start: start, end: end, pages: pages));
  }
  if (groups.isEmpty) throw const FormatException('No pages selected');
  return groups;
}
