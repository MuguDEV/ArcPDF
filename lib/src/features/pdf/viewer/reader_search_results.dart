import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

class ReaderSearchResults extends StatelessWidget {
  const ReaderSearchResults({
    super.key,
    required this.searcher,
    required this.query,
    this.onSelected,
  });

  final PdfTextSearchSession searcher;
  final String query;
  final ValueChanged<PdfTextSearchResult>? onSelected;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SizedBox(
          height: onSelected == null
              ? MediaQuery.sizeOf(context).height * .70
              : null,
          child: ListenableBuilder(
            listenable: searcher,
            builder: (context, _) {
              final matches = searcher.pattern == query
                  ? searcher.matches
                  : const <PdfTextSearchResult>[];
              return Column(
                children: [
                  ListTile(
                    title: onSelected == null
                        ? const Text('Search results')
                        : null,
                    subtitle: Text(
                        '${matches.length} ${matches.length == 1 ? 'match' : 'matches'}'),
                  ),
                  if (searcher.isSearching)
                    const LinearProgressIndicator(minHeight: 2),
                  Expanded(
                    child: ListView.separated(
                      itemCount: matches.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final match = matches[index];
                        final snippet = _snippet(match);
                        return ListTile(
                          key: ValueKey((match.pageNumber, match.start)),
                          selected: index == searcher.currentIndex,
                          title: Text('Page ${match.pageNumber}'),
                          subtitle: Text.rich(
                              TextSpan(children: [
                                TextSpan(text: snippet.before),
                                TextSpan(
                                    text: snippet.match,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700)),
                                TextSpan(text: snippet.after),
                              ]),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis),
                          onTap: () {
                            final select = onSelected;
                            if (select == null) {
                              Navigator.of(context).pop(match);
                            } else {
                              select(match);
                            }
                          },
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
}

({String before, String match, String after}) _snippet(
    PdfTextSearchResult range) {
  final text = range.contextText;
  final start = range.start - range.contextStart;
  final end = range.end - range.contextStart;
  var before = text.substring(0, start);
  var after = text.substring(end);
  // The search worker clips UTF-16 context. Keep any boundary surrogate
  // paired when displaying snippets around emoji and supplementary scripts.
  if (before.isNotEmpty && before.codeUnitAt(0) & 0xfc00 == 0xdc00) {
    before = before.substring(1);
  }
  if (after.isNotEmpty &&
      after.codeUnitAt(after.length - 1) & 0xfc00 == 0xd800) {
    after = after.substring(0, after.length - 1);
  }
  String normalize(String value) => value.replaceAll(RegExp(r'\s+'), ' ');
  return (
    before: '${range.contextStart > 0 ? '…' : ''}${normalize(before)}',
    match: normalize(range.text),
    after:
        '${normalize(after)}${range.contextStart + text.length < range.pageTextLength ? '…' : ''}',
  );
}
