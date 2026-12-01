import 'package:flutter_test/flutter_test.dart';
import 'package:kohntri_os_hq/models/lesson_vocab.dart';
import 'package:kohntri_os_hq/widgets/shared_visual_assets.dart';

void main() {
  const chair = SharedVisualAsset('chair.png', 'https://example.test/chair.png');
  const fruit = SharedVisualAsset('orange_fruit.png', 'https://example.test/orange_fruit.png');
  const colour = SharedVisualAsset('orange_colour.png', 'https://example.test/orange_colour.png');
  const assets = [chair, fruit, colour];
  LessonVocabulary row(String id, String meaning, {String? image, String? status = 'draft', String? difficulty = 'easy'}) =>
    LessonVocabulary(id: id, contentType: 'language', themeId: 'theme', term: id,
      definition: meaning, difficulty: difficulty, imageUrl: image, status: status);

  test('normalizes and uses explicit aliases only', () {
    expect(suggestSharedVisuals(' A chair ', assets), [chair]);
    expect(suggestSharedVisuals('Chairs', assets), [chair]);
    expect(suggestSharedVisuals('orange (fruit)', assets), [fruit]);
    expect(suggestSharedVisuals('orange color', assets), [colour]);
    expect(suggestSharedVisuals('a wooden chair', assets), isEmpty);
    expect(suggestSharedVisuals('orange', assets), isEmpty);
  });
  test('same asset URL can be proposed for independent language rows', () {
    final matches = buildSharedVisualMatches([row('mende', 'chair'), row('krio', 'chairs')], assets);
    expect(matches.length, 2);
    expect(matches.map((m) => m.asset.url).toSet(), {chair.url});
  });
  test('skips existing links, pending review, unknown status and unclassified rows', () {
    final matches = buildSharedVisualMatches([
      row('existing', 'chair', image: chair.url),
      row('pending', 'chair', status: 'pending_approval'),
      row('unknown', 'chair', status: 'other'),
      row('unclassified', 'chair', difficulty: null),
      row('eligible', 'chair'),
    ], assets);
    expect(matches.map((m) => m.row.id), ['eligible']);
  });
  test('multiple files for one concept do not enter bulk suggestions', () {
    expect(buildSharedVisualMatches([row('one','chair')], [chair,
      const SharedVisualAsset('chair.jpg', 'https://example.test/chair.jpg')]), isEmpty);
  });
}
