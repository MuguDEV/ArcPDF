/// LibreOffice quotes fields containing separators, quotes, or line breaks.
List<List<String>> parseOfficeCsv(String csv) {
  const maxCells = 200000;
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var quoted = false;
  var cells = 0;
  void endField() {
    if (++cells > maxCells) throw const FormatException('sheet_size');
    row.add(field.toString());
    field.clear();
  }

  for (var i = csv.startsWith('\ufeff') ? 1 : 0; i < csv.length; i++) {
    final char = csv[i];
    if (char == '"') {
      if (quoted && i + 1 < csv.length && csv[i + 1] == '"') {
        field.write('"');
        i++;
      } else if (quoted || field.isEmpty) {
        quoted = !quoted;
      } else {
        field.write('"');
      }
    } else if (!quoted && char == ',') {
      endField();
    } else if (!quoted && (char == '\n' || char == '\r')) {
      if (char == '\r' && i + 1 < csv.length && csv[i + 1] == '\n') i++;
      endField();
      rows.add(row);
      row = [];
    } else {
      field.write(char);
    }
  }
  if (quoted) throw const FormatException('sheet_format');
  if (field.isNotEmpty || row.isNotEmpty) {
    endField();
    rows.add(row);
  }
  return rows;
}

String officeColumnName(int oneBased) {
  var column = oneBased;
  var label = '';
  while (column > 0) {
    column--;
    label = String.fromCharCode(65 + column % 26) + label;
    column ~/= 26;
  }
  return label;
}

({int row, int column})? parseOfficeCell(String input) {
  final match =
      RegExp(r'^([A-Za-z]{1,3})([1-9][0-9]{0,6})$').firstMatch(input.trim());
  if (match == null) return null;
  var column = 0;
  for (final unit in match[1]!.toUpperCase().codeUnits) {
    column = column * 26 + unit - 64;
  }
  return (row: int.parse(match[2]!), column: column);
}
