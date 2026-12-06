import 'package:arcpdf/src/features/office/office_csv.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses quoted and empty cells without discarding row positions', () {
    expect(
        parseOfficeCsv('\ufeff"one,two","a""b","first\r\nsecond"\r\n,,\r\n42,'),
        [
          ['one,two', 'a"b', 'first\r\nsecond'],
          ['', '', ''],
          ['42', ''],
        ]);
  });

  test('reads and writes spreadsheet cell addresses', () {
    expect(officeColumnName(27), 'AA');
    expect(parseOfficeCell(' az123 '), (row: 123, column: 52));
    expect(parseOfficeCell('0A'), isNull);
  });
}
