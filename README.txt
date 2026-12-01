KONTRIOS HQ — Shared Visual Asset Library (Test1 only)

Copy lib/ and test/ into the HQ repository root, preserving the paths.
The two replacement files are based on the previously delivered local redesigns,
not the earlier remote versions. Compare local changes before replacing them.
No changes to database schema, existing service, model, dependencies, or main app.

Run from HQ root:
  dart format lib/widgets/shared_visual_assets.dart lib/widgets/vocabulary_workspace.dart lib/screens/admin/lesson_vocab_mangt_screen.dart test/shared_visual_assets_test.dart
  flutter analyze lib/widgets/shared_visual_assets.dart lib/widgets/vocabulary_workspace.dart lib/screens/admin/lesson_vocab_mangt_screen.dart test/shared_visual_assets_test.dart
  flutter test test/shared_visual_assets_test.dart

Device test (Test1):
1. Open a language vocabulary editor. Click Find / reuse shared image.
2. Search drum or rattle; manually inspect, select, preview, save draft.
3. Repeat with a meaning-equivalent word in another language. Confirm same URL.
4. Confirm existing audio, stage, ID, file slug, and position remain unchanged.
5. For a uniquely named unambiguous asset such as chair.png, open a theme
   after importing vocabulary; click Match shared images, select intended rows,
   save as drafts. Do not submit or publish as part of this test.
6. Verify existing linked images and pending approval rows were skipped.
7. Confirm no extra objects were uploaded. Discard test revisions if needed.

Limits: filename suggestions are not semantic verification. Ambiguous words
including drum and rattle require manual search. Bulk operation uses existing
per-row draft RPCs and is not atomic across rows; it refreshes before saving but
cannot guarantee concurrent-edit isolation. Use one editor at a time for bulk
work. Existing V2 storage policies and backend RPCs are unchanged. The two
existing assets were confirmed in live metadata, not visually verified.
Flutter/Dart SDK not present in the preparation environment; run analysis and
unit tests locally before use. No GitHub changes made and no data written.
