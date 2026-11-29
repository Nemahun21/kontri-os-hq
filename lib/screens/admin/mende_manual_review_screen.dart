import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Source review only. No writes, promotion, or publishing.
class MendeManualReviewScreen extends StatefulWidget {
  const MendeManualReviewScreen({super.key});

  @override
  State<MendeManualReviewScreen> createState() => _MendeManualReviewScreenState();
}

class _MendeManualReviewScreenState extends State<MendeManualReviewScreen> {
  static const _tag = '[PC-MENDE-1989-20261129]%';
  static const _labels = ['Vocabulary', 'Quizzes', 'Review queue'];
  late Future<List<List<Map<String, dynamic>>>> _data;
  int _tab = 0;
  String _theme = 'All';
  String _query = '';
  SupabaseClient get _db => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<List<Map<String, dynamic>>> _read(
    String table, String column, String fields,
  ) async {
    final rows = <Map<String, dynamic>>[];
    for (var start = 0; ; start += 200) {
      final page = await _db.from(table).select(fields)
          .like(column, _tag).order('id').range(start, start + 199);
      rows.addAll(List<Map<String, dynamic>>.from(page));
      if (page.length < 200) return rows;
    }
  }

  Future<List<List<Map<String, dynamic>>>> _load() async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null || await _db.rpc('is_active_admin') != true) {
      throw StateError('Active administrator required');
    }
    final themes = await _db.from('language_themes').select('id,name')
        .eq('language_type_id', 'b20be96c-3091-440b-84b3-81419ada026f');
    final names = <String, String>{
      for (final t in themes) t['id'].toString(): t['name'].toString(),
    };
    final result = await Future.wait([
      _read('lesson_vocabulary_revisions', 'review_note',
          'id,theme_id,term,definition,difficulty,position,file_slug,status,review_note'),
      _read('language_questions', 'review_note',
          'id,theme_id,question,options,correct_answer_index,status,review_note'),
      _read('content_submissions', 'source_reference',
          'id,title,content,area,submission_type,status,source_reference,review_notes'),
    ]);
    if (_db.auth.currentUser?.id != uid) throw StateError('Session changed');
    for (final group in result) {
      for (final row in group) {
        row['display_theme'] = names[row['theme_id']] ?? row['area'] ?? 'Unknown';
      }
      group.sort((a, b) {
        final c = a['display_theme'].toString().compareTo(b['display_theme'].toString());
        if (c != 0) return c;
        final pa = a['position'] as int?;
        final pb = b['position'] as int?;
        if (pa != null && pb != null && pa != pb) return pa.compareTo(pb);
        return a['id'].toString().compareTo(b['id'].toString());
      });
    }
    return result;
  }

  void _reload() => setState(() {
    _theme = 'All';
    _data = _load();
  });

  String _heading(Map<String, dynamic> row) =>
      (row['term'] ?? row['question'] ?? row['title'] ?? '').toString();

  String _detail(Map<String, dynamic> row) {
    if (_tab == 0) {
      return '${row['definition']}\nStage: ${row['difficulty']} · Position: ${row['position']}\nSlug: ${row['file_slug']}';
    }
    if (_tab == 1) {
      final options = row['options'];
      final answer = row['correct_answer_index'];
      if (options is! List) return 'Question options unavailable.';
      return List.generate(options.length, (i) =>
          '${i == answer ? 'Correct: ' : 'Option: '}${options[i]}').join('\n');
    }
    return row['content']?.toString() ?? '';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mende manual review'), actions: [
        IconButton(onPressed: _reload, icon: const Icon(Icons.refresh), tooltip: 'Refresh'),
      ]),
      body: FutureBuilder<List<List<Map<String, dynamic>>>>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError || !snapshot.hasData) {
            return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Unable to load the Test1 source review.'),
              TextButton(onPressed: _reload, child: const Text('Retry')),
            ]));
          }
          final all = snapshot.data!;
          final group = all[_tab];
          final themes = group.map((r) => r['display_theme'].toString()).toSet().toList()..sort();
          final rows = group.where((r) {
            if (_theme != 'All' && r['display_theme'] != _theme) return false;
            return _query.isEmpty || r.values.any((v) => v.toString().toLowerCase().contains(_query));
          }).toList();
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Padding(padding: EdgeInsets.all(12),
              child: Text('1989 scanned source. Rights, dialect, glyphs and cultural context require review. Read-only; nothing is published here.')),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(spacing: 8, runSpacing: 4, children: [
                for (var i = 0; i < all.length; i++)
                  ChoiceChip(label: Text('${_labels[i]} (${all[i].length})'),
                    selected: _tab == i, onSelected: (_) => setState(() {
                      _tab = i; _theme = 'All';
                    })),
              ]),
            ),
            Padding(padding: const EdgeInsets.all(12), child: Column(children: [
              TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search),
                  labelText: 'Search term, source page, note or ID'),
                onChanged: (v) => setState(() => _query = v.trim().toLowerCase())),
              DropdownButton<String>(
                isExpanded: true,
                value: themes.contains(_theme) ? _theme : 'All',
                items: ['All', ...themes].map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
                onChanged: (v) => setState(() => _theme = v ?? 'All')),
              Align(alignment: Alignment.centerLeft, child: Text('${rows.length} of ${group.length} records')),
            ])),
            Expanded(child: rows.isEmpty
              ? const Center(child: Text('No matching review records'))
              : ListView.builder(itemCount: rows.length, itemBuilder: (context, index) {
                  final r = rows[index];
                  return Card(margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: ExpansionTile(
                      title: Text(_heading(r)),
                      subtitle: Text('${r['display_theme']} · ${r['status']}'),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(_detail(r)),
                        const SizedBox(height: 8),
                        const Text('Source and review notes', style: TextStyle(fontWeight: FontWeight.bold)),
                        SelectableText((r['review_note'] ?? r['review_notes'] ?? r['source_reference'] ?? '').toString()),
                        const SizedBox(height: 6),
                        SelectableText('Record ID: ${r['id']}'),
                      ],
                    ));
                })),
          ]);
        },
      ),
    );
  }
}
