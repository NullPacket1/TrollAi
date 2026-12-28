import 'package:flutter/material.dart';

/// Typing "/" in the chat box offers ready prompts.
class PromptBar extends StatelessWidget {
  const PromptBar({super.key, required this.controller});
  final TextEditingController controller;

  static const _prompts = {
    '🌐 ترجمه': 'این متن رو روان ترجمه کن (فارسی به انگلیسی یا برعکس):\n',
    '📝 خلاصه': 'این متن رو کوتاه و دقیق خلاصه کن:\n',
    '✍️ ویرایش': 'غلط‌ها و روانی این متن رو درست کن، بدون تغییر معنی:\n',
    '💡 ساده بگو': 'این رو خیلی ساده و با مثال توضیح بده:\n',
    '📧 ایمیل': 'یه ایمیل مودبانه و کوتاه بنویس درباره‌ی:\n',
    '🚀 ایده': 'ده تا ایده‌ی خلاقانه بده برای:\n',
    '⚖️ مقایسه': 'مزایا و معایب این‌ها رو مقایسه کن:\n',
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
