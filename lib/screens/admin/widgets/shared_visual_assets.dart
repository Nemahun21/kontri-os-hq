import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:kohntri_os_hq/models/lesson_vocab.dart';

/// Shared visuals use an immutable concept filename, not a vocabulary slug.
/// Suggestions are advisory. A human must confirm every attachment.
class SharedVisualAsset {
  final String name;
  final String url;
  const SharedVisualAsset(this.name, this.url);

  String get concept => name.substring(0, name.lastIndexOf('.'));
  String get label => concept.replaceAll('_', ' ');
}

String visualConceptKey(String text) => text.trim().toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
    .replaceAll(RegExp(r'^_+|_+$'), '');

// Deliberately small, explicit aliases. Never guess with fuzzy matching.
const visualAliases = <String, String>{
  'a_chair': 'chair', 'chairs': 'chair',
  'a_table': 'table', 'tables': 'table',
  'a_house': 'house', 'houses': 'house',
  'a_lion': 'lion', 'lions': 'lion',
  'orange_fruit': 'orange_fruit', 'orange_colour': 'orange_colour',
  'orange_color': 'orange_colour',
};
const _eligibleStages = <String>{'easy', 'medium', 'hard'};
const _ambiguous = <String>{
  'orange', 'bank', 'bat', 'palm', 'date', 'seal', 'spring',
  'light', 'right', 'match', 'bark', 'ring', 'bow', 'fly',
  'mouse', 'crane', 'rock', 'nail', 'trunk', 'fan', 'drum', 'rattle',
};

List<SharedVisualAsset> suggestSharedVisuals(
  String meaning, List<SharedVisualAsset> assets,
) {
  final key = visualConceptKey(meaning);
  if (key.isEmpty || _ambiguous.contains(key)) return [];
  final canonical = visualAliases[key] ?? key;
  return assets.where((asset) => asset.concept == canonical).toList();
}

class SharedVisualLibrary {
  static const bucket = 'vocabulary_assets_v2';
  static const _prefix = 'https://eeeusvsefoxbgshouqjb.supabase.co/'
      'storage/v1/object/public/$bucket/';
  static final _filename = RegExp(r'^[a-z0-9]+(?:_[a-z0-9]+)*\.(png|jpg|jpeg|webp)$');

  /// Read-only storage inventory, using the existing admin SELECT policy.
  Future<List<SharedVisualAsset>> load() async {
    final client = Supabase.instance.client;
    final store = client.storage.from(bucket);
    if (store.getPublicUrl('images/check.png') != '${_prefix}images/check.png') {
      throw StateError('Shared image library is enabled only on Test1.');
    }
    if (await client.rpc('is_active_admin') != true) {
      throw StateError('Active administrator required.');
    }
    final byName = <String, SharedVisualAsset>{};
    const limit = 100;
    for (var offset = 0; ; offset += limit) {
      final page = await store.list(path: 'images', searchOptions: SearchOptions(
        limit: limit, offset: offset, sortBy: SortBy(column: 'name', order: 'asc'),
      ));
      for (final file in page) {
        if (!_filename.hasMatch(file.name) || file.id == null) continue;
        byName[file.name] = SharedVisualAsset(file.name, store.getPublicUrl('images/${file.name}'));
      }
      if (page.length < limit) break;
    }
    return byName.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  }
}

class _AssetThumb extends StatelessWidget {
  final SharedVisualAsset asset;
  const _AssetThumb(this.asset);
  @override
  Widget build(BuildContext context) => SizedBox(width: 54, height: 54,
    child: ClipRRect(borderRadius: BorderRadius.circular(8),
      child: CachedNetworkImage(imageUrl: asset.url, fit: BoxFit.contain,
        placeholder: (_, __) => const Center(child: SizedBox(width: 18, height: 18,
          child: CircularProgressIndicator(strokeWidth: 2))),
        errorWidget: (_, __, ___) => const Tooltip(message: 'Image could not load',
          child: Icon(Icons.broken_image_outlined)),
      ),
    ),
  );
}

Future<SharedVisualAsset?> pickSharedVisual(BuildContext context, {
  required List<SharedVisualAsset> assets,
  required String meaning,
}) => showDialog<SharedVisualAsset>(context: context,
  builder: (_) => _SharedVisualPicker(assets: assets, meaning: meaning));

class _SharedVisualPicker extends StatefulWidget {
  final List<SharedVisualAsset> assets;
  final String meaning;
  const _SharedVisualPicker({required this.assets, required this.meaning});
  @override
  State<_SharedVisualPicker> createState() => _SharedVisualPickerState();
}
class _SharedVisualPickerState extends State<_SharedVisualPicker> {
  String _search = '';
  SharedVisualAsset? _selected;
  @override
  Widget build(BuildContext context) {
    final suggested = suggestSharedVisuals(widget.meaning, widget.assets);
    final needle = visualConceptKey(_search);
    final shown = widget.assets.where((a) => a.concept.contains(needle)).toList();
    shown.sort((a,b) {
      final rank = (suggested.contains(b) ? 1 : 0) - (suggested.contains(a) ? 1 : 0);
      return rank == 0 ? a.name.compareTo(b.name) : rank;
    });
    return AlertDialog(
      title: const Text('Shared image library'),
      content: SizedBox(width: 580, height: 430, child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (widget.meaning.trim().isNotEmpty) Text('Meaning: ${widget.meaning}', maxLines: 2, overflow: TextOverflow.ellipsis),
          Text(suggested.isEmpty ? 'No unambiguous filename suggestion. Browse and verify the meaning.'
            : '${suggested.length} filename suggestion(s). Verify the image before selecting.'),
          const SizedBox(height: 12),
          TextField(onChanged: (v) => setState(() => _search = v),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search),
              labelText: 'Search shared images', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          Text('${shown.length} of ${widget.assets.length} images'),
          Expanded(child: shown.isEmpty ? const Center(child: Text('No matching images.')) :
            ListView.builder(itemCount: shown.length, itemBuilder: (context, i) {
              final asset = shown[i];
              return ListTile(leading: _AssetThumb(asset),
                title: Text(asset.label),
                subtitle: Text(suggested.contains(asset) ? '${asset.name} · Suggested' : asset.name),
                selected: _selected == asset,
                trailing: Icon(_selected == asset ? Icons.check_circle : Icons.radio_button_unchecked),
                onTap: () => setState(() => _selected = asset));
            })),
        ],
      )),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _selected == null ? null : () => Navigator.pop(context, _selected),
          child: const Text('Use existing image'))],
    );
  }
}

class SharedVisualMatch {
  final LessonVocabulary row;
  final SharedVisualAsset asset;
  const SharedVisualMatch(this.row, this.asset);
}

/// Existing links, pending approval rows and unclassified rows are never bulk-edited.
List<SharedVisualMatch> buildSharedVisualMatches(List<LessonVocabulary> rows,
    List<SharedVisualAsset> assets) {
  final matches = <SharedVisualMatch>[];
  for (final row in rows) {
    if (row.id.isEmpty || row.contentType != 'language' || row.themeId == null ||
        row.status == 'pending_approval' ||
        (row.status != null && row.status != 'draft' && row.status != 'published') ||
        (row.imageUrl?.trim().isNotEmpty ?? false) ||
        !_eligibleStages.contains(row.difficulty)) continue;
    final options = suggestSharedVisuals(row.definition, assets);
    if (options.length == 1) matches.add(SharedVisualMatch(row, options.single));
  }
  return matches;
}

Future<List<SharedVisualMatch>?> reviewSharedVisualMatches(BuildContext context,
    List<SharedVisualMatch> matches) => showDialog<List<SharedVisualMatch>>(
  context: context, builder: (_) => _BulkVisualReview(matches: matches));

class _BulkVisualReview extends StatefulWidget {
  final List<SharedVisualMatch> matches;
  const _BulkVisualReview({required this.matches});
  @override
  State<_BulkVisualReview> createState() => _BulkVisualReviewState();
}
class _BulkVisualReviewState extends State<_BulkVisualReview> {
  final _selected = <String>{};
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Review shared image matches'),
    content: SizedBox(width: 650, height: 440, child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Only unique filename matches with no existing image are suggested. '
          'Check each image against the translation. Approved selections are saved as drafts, never published.'),
        const SizedBox(height: 8),
        Text('${_selected.length} of ${widget.matches.length} selected'),
        Expanded(child: widget.matches.isEmpty ? const Center(child: Text('No eligible matches in this theme.')) :
          ListView.builder(itemCount: widget.matches.length, itemBuilder: (context, i) {
            final match = widget.matches[i];
            return CheckboxListTile(
              secondary: _AssetThumb(match.asset),
              title: Text('${match.row.term} · ${match.row.definition}'),
              subtitle: Text(match.asset.name),
              value: _selected.contains(match.row.id),
              onChanged: (checked) => setState(() {
                if (checked == true) { _selected.add(match.row.id); }
                else { _selected.remove(match.row.id); }
              }),
            );
          })),
      ],
    )),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _selected.isEmpty ? null : () => Navigator.pop(context,
        widget.matches.where((m) => _selected.contains(m.row.id)).toList()),
        child: Text('Save ${_selected.length} as drafts'))],
  );
}
