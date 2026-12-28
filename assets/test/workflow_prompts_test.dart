import 'package:flutter_test/flutter_test.dart';
import 'package:trolai/services/workflow_prompts.dart';

void main() {
  group('WorkflowPrompts', () {
    test('research plan does not pretend to browse the live web', () {
      final prompt = WorkflowPrompts.researchPlan('Compare two battery chemistries');
      expect(prompt, contains('no live web browsing'));
      expect(prompt, contains('Compare two battery chemistries'));
      expect(prompt, contains('Do not invent sources'));
    });

    test('research report includes the plan and uncertainty requirements', () {
      final prompt = WorkflowPrompts.researchReport(
        question: 'Explain the topic',
        plan: '1. Definitions\n2. Evidence',
      );
      expect(prompt, contains('1. Definitions'));
      expect(prompt, contains('Uncertainties, assumptions'));
      expect(prompt, contains('Never imply that you searched the web'));
    });

    test('prompt compiler preserves the rough request as input', () {
      final prompt = WorkflowPrompts.compilePrompt('Make a small weather app');
      expect(prompt, contains('Make a small weather app'));
      expect(prompt, contains('Preserve the user\'s intent'));
      expect(prompt, contains('Return only the finished prompt'));
    });
  });
}
