import 'package:flutter/material.dart';

/// Typing "/" in the chat box offers ready prompts.
class PromptBar extends StatelessWidget {
  const PromptBar({super.key, required this.controller});
  final TextEditingController controller;

  static const _prompts = {
    '🌐 Translate': 'Translate this text naturally:\n',
    '📝 Summarize': 'Summarize this briefly and accurately:\n',
    '✍️ Polish': 'Fix the mistakes and flow without changing the meaning:\n',
    '💡 Simplify': 'Explain this very simply, with an example:\n',
    '📧 Email': 'Write a short, polite email about:\n',
    '🚀 Ideas': 'Give me ten creative ideas for:\n',
    '⚖️ Compare': 'Compare the pros and cons of:\n',
  };

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) {
          if (value.text != '/') return const SizedBox.shrink();
          return SizedBox(
            height: 42,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final entry in _prompts.entries)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ActionChip(
                      label: Text(entry.key, style: const TextStyle(fontSize: 12)),
                      onPressed: () => controller.value = TextEditingValue(
                        text: entry.value,
                        selection: TextSelection.collapsed(offset: entry.value.length),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      );
}
