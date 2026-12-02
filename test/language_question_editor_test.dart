import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kohntri_os_hq/models/language_question.dart';
import 'package:kohntri_os_hq/widgets/language_question_editor.dart';

LanguageQuestion sample({String type = 'multipleChoice', List<String> options = const ['a', 'b', 'c'],
  int correct = 1, Map<String, dynamic>? data}) => LanguageQuestion(
    id: 'question-1', languageTypeId: 'lang-1', themeId: 'theme-1',
    question: 'Original question', options: options, correctAnswerIndex: correct,
    type: type, explanation: 'Hint', points: 2, position: 8,
    audioUrl: 'https://example.invalid/audio.mp3', trimStart: 1.0, trimEnd: 2.0,
    createdAt: DateTime.utc(2026, 1, 1), typeData: data,
);

Future<void> openEditor(WidgetTester tester, LanguageQuestion question,
    Future<void> Function(LanguageQuestion) save) async {
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
    builder: (context) => TextButton(onPressed: () => showLanguageQuestionEditor(
      context, question: question, languageName: 'Krio', themeName: 'Greetings',
      onSave: save), child: const Text('Edit')),
  ))));
  await tester.tap(find.text('Edit'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('editing question text preserves correct answer, identity and audio trim', (tester) async {
    final original = sample(data: {'custom_key': 'keep'});
    LanguageQuestion? saved;
    await openEditor(tester, original, (q) async { saved = q; });
    await tester.enterText(find.byType(TextFormField).first, 'Revised question');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(saved?.question, 'Revised question');
    expect(saved?.id, original.id);
    expect(saved?.themeId, original.themeId);
    expect(saved?.languageTypeId, original.languageTypeId);
    expect(saved?.options, original.options);
    expect(saved?.correctAnswerIndex, 1);
    expect(saved?.position, original.position);
    expect(saved?.audioUrl, original.audioUrl);
    expect(saved?.trimStart, 1.0);
    expect(saved?.trimEnd, 2.0);
    expect(saved?.createdAt, original.createdAt);
    expect(saved?.typeData, original.typeData);
  });

  testWidgets('fill blank edit retains the word IDs and mapping', (tester) async {
    final original = sample(type: 'fillBlank', options: [], correct: 0, data: {
      'sentenceParts': ['I ', null, '.'],
      'wordBank': [{'id': 'word1', 'text': 'learn'}, {'id': 'word2', 'text': 'sleep'}],
      'correctAnswers': {'1': 'word1'},
    });
    LanguageQuestion? saved;
    await openEditor(tester, original, (q) async { saved = q; });
    final field = find.byKey(const ValueKey('word0'));
    await tester.ensureVisible(field);
    await tester.enterText(field, 'study');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(saved?.typeData?['correctAnswers'], {'1': 'word1'});
    expect(saved?.typeData?['wordBank'][0], {'id': 'word1', 'text': 'study'});
    expect(original.typeData?['wordBank'][0], {'id': 'word1', 'text': 'learn'});
  });

  testWidgets('cancel protects unsaved edits and never saves', (tester) async {
    var count = 0;
    await openEditor(tester, sample(), (_) async { count++; });
    await tester.enterText(find.byType(TextFormField).first, 'Unsaved edit');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Discard unsaved changes?'), findsOneWidget);
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(count, 0);
    expect(find.text('Edit question'), findsNothing);
  });
}
