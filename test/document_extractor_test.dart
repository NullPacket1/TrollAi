import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trolai/services/document_extractor.dart';

Uint8List _zip(Map<String, String> parts) {
  final archive = Archive();
  for (final entry in parts.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  final extractor = DocumentExtractor();

  test('extracts paragraphs from DOCX locally', () async {
    final bytes = _zip({
      'word/document.xml': '''<?xml version="1.0" encoding="UTF-8"?>
        <document xmlns="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
          <body><p><r><t>TroLAi</t></r></p>
          <p><r><t>Document extraction works</t></r></p></body>
        </document>''',
    });
    final text = await extractor.extract(fileName: 'notes.docx', bytes: bytes);
    expect(text, contains('TroLAi'));
    expect(text, contains('Document extraction works'));
  });

  test('extracts prefixed WordprocessingML elements by namespace-independent local name', () async {
    final bytes = _zip({
      'word/document.xml': '''<?xml version="1.0" encoding="UTF-8"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
          <w:body>
            <w:p><w:r><w:t>Prefixed Word paragraph</w:t></w:r></w:p>
            <w:p><w:r><w:t>Second Word line</w:t></w:r></w:p>
          </w:body>
        </w:document>''',
    });
    final text = await extractor.extract(fileName: 'prefixed.docx', bytes: bytes);
    expect(text, contains('Prefixed Word paragraph'));
    expect(text, contains('Second Word line'));
  });

  test('extracts prefixed PowerPoint slide text', () async {
    final bytes = _zip({
      'ppt/slides/slide1.xml': '''<?xml version="1.0" encoding="UTF-8"?>
        <p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"
               xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
          <p:cSld><p:spTree><p:sp><p:txBody><a:p>
            <a:r><a:t>TroLAi presentation title</a:t></a:r>
            <a:r><a:t>Slide body content</a:t></a:r>
          </a:p></p:txBody></p:sp></p:spTree></p:cSld>
        </p:sld>''',
    });
    final text = await extractor.extract(fileName: 'slides.pptx', bytes: bytes);
    expect(text, contains('TroLAi presentation title'));
    expect(text, contains('Slide body content'));
    expect(text, contains('Slide 1'));
  });

  test('extracts shared-string and inline cells from XLSX', () async {
    final bytes = _zip({
      'xl/sharedStrings.xml': '''<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
        <si><t>Model</t></si><si><t>Cost</t></si></sst>''',
      'xl/worksheets/sheet1.xml': '''<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>
        <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>
        <row r="2"><c r="A2" t="inlineStr"><is><t>example-model</t></is></c><c r="B2"><v>0.25</v></c></row>
      </sheetData></worksheet>''',
    });
    final text = await extractor.extract(fileName: 'prices.xlsx', bytes: bytes);
    expect(text, contains('Model | Cost'));
    expect(text, contains('example-model | 0.25'));
  });

  test('rejects unknown formats, corrupt Office archives, and oversized documents', () async {
    await expectLater(
      extractor.extract(fileName: 'archive.bin', bytes: Uint8List.fromList([1, 2, 3])),
      throwsA(isA<FormatException>()),
    );
    await expectLater(
      extractor.extract(fileName: 'broken.docx', bytes: Uint8List.fromList([1, 2, 3])),
      throwsA(isA<FormatException>()),
    );
    await expectLater(
      extractor.extract(fileName: 'large.pdf', bytes: Uint8List(DocumentExtractor.maxInputBytes + 1)),
      throwsA(isA<FormatException>()),
    );
  });
}
