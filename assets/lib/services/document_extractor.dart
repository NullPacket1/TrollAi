import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:xml/xml.dart';

/// Extracts supported document formats locally before they are sent to a model.
/// No document bytes are uploaded to a third-party parser service.
class DocumentExtractor {
  static const int maxInputBytes = 10 * 1024 * 1024;
  static const int maxExpandedBytes = 64 * 1024 * 1024;
  static const int maxOutputCharacters = 1500000;
  static const int maxPdfPages = 300;
  static Future<void>? _pdfInitialization;

  /// Initialize PDFium before the first direct PdfDocument API call.
  /// A failed attempt is not cached permanently, so the first PDF selection
  /// can retry after a transient native initialization failure.
  static Future<void> initializePdfEngine() async {
    final initialized = _pdfInitialization ??= pdfrxFlutterInitialize();
    try {
      await initialized;
    } catch (_) {
      if (identical(_pdfInitialization, initialized)) _pdfInitialization = null;
      rethrow;
    }
  }

  Future<String> extract({required String fileName, required Uint8List bytes}) async {
    if (bytes.isEmpty) throw const FormatException('The selected file is empty.');
    if (bytes.length > maxInputBytes) {
      throw const FormatException('Documents must be 10 MB or smaller.');
    }
    final extension = fileName.split('.').last.toLowerCase();
    final text = switch (extension) {
      'pdf' => await _pdf(fileName, bytes),
      'docx' => _word(bytes),
      'xlsx' || 'xlsm' => _spreadsheet(bytes),
      'pptx' => _presentation(bytes),
      _ => throw FormatException('Unsupported document format: .$extension'),
    };
    final cleaned = text.replaceAll('\u0000', '').trim();
    if (cleaned.isEmpty) {
      throw const FormatException('No readable text was found. Scanned PDFs may require OCR before attaching.');
    }
    if (cleaned.length > maxOutputCharacters) {
      return '${cleaned.substring(0, maxOutputCharacters)}\n\n[Document text truncated at the TroLAí safety limit.]';
    }
    return cleaned;
  }

  Future<String> _pdf(String fileName, Uint8List bytes) async {
    // PDFium is initialized during app startup. Retry here if the startup
    // initialization failed transiently. The native PDFium asset is packaged
    // at build time; TroLAí never downloads it from an arbitrary runtime URL.
    try {
      await initializePdfEngine();
    } catch (_) {
      throw const FormatException('PDF support could not initialize on this device. Try restarting TroLAí or attach a text-based DOCX/TXT file instead.');
    }

    final PdfDocument document;
    try {
      document = await PdfDocument.openData(bytes, sourceName: fileName);
    } catch (_) {
      throw const FormatException('This PDF could not be opened. It may be damaged, encrypted, or unsupported.');
    }

    try {
      if (document.isEncrypted) {
        throw const FormatException('Password-protected PDF files are not supported.');
      }
      if (document.pages.isEmpty) {
        throw const FormatException('This PDF does not contain any readable pages.');
      }
      if (document.pages.length > maxPdfPages) {
        throw FormatException('PDF files are limited to $maxPdfPages pages per attachment.');
      }

      final output = StringBuffer();
      for (final page in document.pages) {
        final rawText = await page.loadText();
        final pageText = rawText?.fullText.trim() ?? '';
        if (pageText.isEmpty) continue;
        output.writeln('## Page ${page.pageNumber}');
        output.writeln(pageText);
        output.writeln();
        if (output.length >= maxOutputCharacters) break;
      }
      return output.toString();
    } finally {
      await document.dispose();
    }
  }

  String _word(Uint8List bytes) {
    final archive = _decodeOfficeArchive(bytes);
    final document = _xmlPart(archive, 'word/document.xml');
    final paragraphs = document.findAllElements('p', namespaceUri: '*').map((paragraph) =>
        paragraph.findAllElements('t', namespaceUri: '*').map((node) => node.innerText).join('').trim())
      .where((text) => text.isNotEmpty);
    return paragraphs.join('\n');
  }

  String _spreadsheet(Uint8List bytes) {
    final archive = _decodeOfficeArchive(bytes);
    final sharedStrings = <String>[];
    final sharedPart = archive.findFile('xl/sharedStrings.xml');
    if (sharedPart != null) {
      final sharedDocument = XmlDocument.parse(utf8.decode(sharedPart.content, allowMalformed: false));
      for (final item in sharedDocument.findAllElements('si', namespaceUri: '*')) {
        sharedStrings.add(item.findAllElements('t', namespaceUri: '*').map((node) => node.innerText).join(''));
      }
    }

    final sheets = archive.files.where((entry) => entry.isFile &&
        RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(entry.name)).toList()
      ..sort((a, b) => _sheetNumber(a.name).compareTo(_sheetNumber(b.name)));
    if (sheets.isEmpty) throw const FormatException('This workbook does not contain a readable worksheet.');
    final output = StringBuffer();
    for (var index = 0; index < sheets.length; index++) {
      output.writeln('## Sheet ${index + 1}');
      final document = XmlDocument.parse(utf8.decode(sheets[index].content, allowMalformed: false));
      for (final row in document.findAllElements('row', namespaceUri: '*')) {
        final values = <String>[];
        for (final cell in row.findAllElements('c', namespaceUri: '*')) {
          final kind = cell.getAttribute('t');
          String value = '';
          if (kind == 'inlineStr') {
            value = cell.findAllElements('t', namespaceUri: '*').map((node) => node.innerText).join('');
          } else {
            final raw = cell.findAllElements('v', namespaceUri: '*').firstOrNull?.innerText ?? '';
            if (kind == 's') {
              final sharedIndex = int.tryParse(raw);
              if (sharedIndex != null && sharedIndex >= 0 && sharedIndex < sharedStrings.length) {
                value = sharedStrings[sharedIndex];
              }
            } else {
              value = raw;
            }
          }
          values.add(value);
        }
        if (values.any((value) => value.isNotEmpty)) output.writeln(values.join(' | '));
      }
      output.writeln();
    }
    return output.toString();
  }

  String _presentation(Uint8List bytes) {
    final archive = _decodeOfficeArchive(bytes);
    final slides = archive.files.where((entry) => entry.isFile &&
        RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(entry.name)).toList()
      ..sort((a, b) => _sheetNumber(a.name).compareTo(_sheetNumber(b.name)));
    if (slides.isEmpty) throw const FormatException('This presentation does not contain readable slides.');
    final output = StringBuffer();
    for (var index = 0; index < slides.length; index++) {
      final document = XmlDocument.parse(utf8.decode(slides[index].content, allowMalformed: false));
      final lines = document.findAllElements('t', namespaceUri: '*').map((node) => node.innerText.trim()).where((text) => text.isNotEmpty);
      output.writeln('## Slide ${index + 1}');
      output.writeln(lines.join(' '));
      output.writeln();
    }
    return output.toString();
  }

  Archive _decodeOfficeArchive(Uint8List bytes) {
    _preflightZip(bytes);
    try {
      final archive = ZipDecoder().decodeBytes(bytes, verify: true);
      final expandedSize = archive.files.fold<int>(0, (total, entry) => total + entry.size);
      if (expandedSize > maxExpandedBytes || archive.files.any((entry) => entry.size > maxExpandedBytes)) {
        throw const FormatException('The expanded Office document exceeds the 64 MB safety limit.');
      }
      return archive;
    } on FormatException {
      rethrow;
    } on ArchiveException {
      throw const FormatException('The Office file is damaged, encrypted, or invalid.');
    }
  }

  void _preflightZip(Uint8List bytes) {
    // Read the ZIP central directory first. This rejects oversized Office
    // packages before the decoder expands their compressed members.
    final view = ByteData.sublistView(bytes);
    final searchStart = bytes.length > 65557 ? bytes.length - 65557 : 0;
    var endRecord = -1;
    for (var offset = bytes.length - 22; offset >= searchStart; offset--) {
      if (view.getUint32(offset, Endian.little) == 0x06054b50) {
        endRecord = offset;
        break;
      }
    }
    if (endRecord < 0 || endRecord + 22 > bytes.length) {
      throw const FormatException('The Office file is not a valid ZIP package.');
    }
    final diskNumber = view.getUint16(endRecord + 4, Endian.little);
    final centralDisk = view.getUint16(endRecord + 6, Endian.little);
    final entriesOnDisk = view.getUint16(endRecord + 8, Endian.little);
    final entries = view.getUint16(endRecord + 10, Endian.little);
    final centralSize = view.getUint32(endRecord + 12, Endian.little);
    final centralOffset = view.getUint32(endRecord + 16, Endian.little);
    final commentLength = view.getUint16(endRecord + 20, Endian.little);
    if (diskNumber != 0 || centralDisk != 0 || entriesOnDisk != entries ||
        endRecord + 22 + commentLength > bytes.length ||
        centralOffset == 0xffffffff || centralSize == 0xffffffff ||
        centralOffset + centralSize > endRecord || entries > 4000) {
      throw const FormatException('The Office ZIP directory is invalid or too large.');
    }
    var cursor = centralOffset;
    var totalExpanded = 0;
    for (var index = 0; index < entries; index++) {
      if (cursor + 46 > centralOffset + centralSize ||
          view.getUint32(cursor, Endian.little) != 0x02014b50) {
        throw const FormatException('The Office ZIP directory is damaged.');
      }
      final flags = view.getUint16(cursor + 8, Endian.little);
      final compressedSize = view.getUint32(cursor + 20, Endian.little);
      final expandedSize = view.getUint32(cursor + 24, Endian.little);
      final nameLength = view.getUint16(cursor + 28, Endian.little);
      final extraLength = view.getUint16(cursor + 30, Endian.little);
      final entryCommentLength = view.getUint16(cursor + 32, Endian.little);
      if ((flags & 0x0001) != 0 || compressedSize == 0xffffffff || expandedSize == 0xffffffff) {
        throw const FormatException('Encrypted or ZIP64 Office documents are not supported.');
      }
      if (expandedSize > maxExpandedBytes) {
        throw const FormatException('An Office document component exceeds the 64 MB safety limit.');
      }
      totalExpanded += expandedSize;
      if (totalExpanded > maxExpandedBytes) {
        throw const FormatException('The expanded Office document exceeds the 64 MB safety limit.');
      }
      cursor += 46 + nameLength + extraLength + entryCommentLength;
      if (cursor > centralOffset + centralSize) {
        throw const FormatException('The Office ZIP directory is damaged.');
      }
    }
  }

  XmlDocument _xmlPart(Archive archive, String name) {
    final file = archive.findFile(name);
    if (file == null || !file.isFile) throw FormatException('Required document part is missing: $name');
    try {
      return XmlDocument.parse(utf8.decode(file.content, allowMalformed: false));
    } catch (_) {
      throw const FormatException('The Office document contains invalid XML.');
    }
  }

  int _sheetNumber(String path) {
    final match = RegExp(r'(\d+)\.xml$').firstMatch(path);
    return int.tryParse(match?.group(1) ?? '') ?? 0;
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
