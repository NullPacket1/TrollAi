import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;

/// Fenced code with a language label, copy button and light highlighting.
class CodeBlockBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfter(md.Element element, TextStyle? preferredStyle) {
    var language = '';
    final first = element.children?.firstOrNull;
    if (first is md.Element) {
      language = (first.attributes['class'] ?? '').replaceFirst('language-', '');
    }
    return _CodeBlock(code: element.textContent.trimRight(), language: language);
  }
}

class _CodeBlock extends StatelessWidget {
  const _CodeBlock({required this.code, required this.language});
  final String code;
  final String language;

  static const _hashLanguages = {'python', 'py', 'bash', 'sh', 'shell', 'yaml', 'yml', 'ruby', 'toml'};

  List<TextSpan> _highlight() {
    final comment = _hashLanguages.contains(language.toLowerCase()) ? r'#.*' : r'//.*|/\*[\s\S]*?\*/';
    final pattern = RegExp(
      '($comment)'
      r'''|("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')'''
      r'|\b(abstract|async|await|bool|break|case|catch|class|const|continue|def|default|elif|else|enum|export|extends|false|final|finally|for|from|fun|func|function|if|import|in|int|interface|let|new|null|None|private|public|return|static|String|super|switch|this|throw|True|False|true|try|val|var|void|while|with|yield)\b'
      r'|\b(\d+(?:\.\d+)?)\b',
    );
    const colors = [Color(0xFF7F8C98), Color(0xFFFC6A5D), Color(0xFFFF7AB2), Color(0xFFD0BF69)];
    final spans = <TextSpan>[];
    var end = 0;
    for (final match in pattern.allMatches(code)) {
      if (match.start > end) spans.add(TextSpan(text: code.substring(end, match.start)));
      final group = [1, 2, 3, 4].firstWhere((g) => match.group(g) != null);
      spans.add(TextSpan(text: match.group(0), style: TextStyle(color: colors[group - 1])));
      end = match.end;
    }
    spans.add(TextSpan(text: code.substring(end)));
    return spans;
  }

  @override
  Widget build(BuildContext context) => Directionality(
        // Code stays left-to-right inside Persian or Arabic chats.
        textDirection: TextDirection.ltr,
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: const Color(0xFF1C1C1E),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF3A3A3C)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.only(left: 12, right: 4),
              child: Row(children: [
                Expanded(child: Text(language.isEmpty ? 'code' : language, style: const TextStyle(color: Color(0xFF98989D), fontSize: 11))),
                IconButton(
                  tooltip: 'Copy code',
                  icon: const Icon(Icons.copy_rounded, size: 15, color: Color(0xFF98989D)),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    await Clipboard.setData(ClipboardData(text: code));
                    messenger.showSnackBar(const SnackBar(content: Text('Code copied')));
                  },
                ),
              ]),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: SelectableText.rich(TextSpan(
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.5, color: Color(0xFFE5E5EA)),
                children: _highlight(),
              )),
            ),
          ]),
        ),
      );
}
