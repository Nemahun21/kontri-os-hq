import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:kohntri_os_hq/models/heritage_mission_manifest.dart';
import 'package:kohntri_os_hq/services/xlsx_reader.dart';
import 'package:kohntri_os_hq/services/heritage_audio_converter.dart';
export 'package:kohntri_os_hq/models/heritage_mission_manifest.dart';

const _required = ['id', 'title', 'story'];
const _optionalContent = ['objective', 'lesson_ids', 'question_ids'];
const _evidence = ['verification_method', 'verification_notes', 'sources'];
const _verificationLabels = {
  'pending': 'Pending verification',
  'founder': 'Founder verified',
  'community': 'Community verified',
  'document': 'Documentary verified',
  'web': 'Web verified',
};
const _lists = ['lesson_ids', 'question_ids', 'sources'];
const _credits = [
  'image_credit',
  'image_license',
  'audio_credit',
  'audio_license',
];
const _reviews = ['facts_approved', 'rights_approved', 'checks_approved'];
bool _filled(Map<String, dynamic> s, String k) =>
    (s[k] ?? '').toString().trim().isNotEmpty;

/// Stable, ASCII filenames. Reject unsupported extensions; never guess media type.
String normalizeMissionFilename(String input) {
  final name = input.trim().toLowerCase();
  final dot = name.lastIndexOf('.');
  if (dot <= 0)
    throw const FormatException(
      'Choose an image or MP3 with a file extension.',
    );
  final ext = name.substring(dot + 1);
  if (!['png', 'jpg', 'jpeg', 'webp', 'mp3'].contains(ext))
    throw const FormatException('Use PNG, JPG, JPEG, WebP or MP3.');
  final slug = _mediaKey(name.substring(0, dot));
  if (slug.isEmpty || slug.length > 160)
    throw const FormatException(
      'Filename needs 1–160 ASCII letters or digits.',
    );
  return '$slug.$ext';
}

String _mediaKey(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
    .replaceAll(RegExp(r'^_+|_+$'), '');

/// Only exact, unambiguous stop IDs or titles may be auto-matched.
int? matchMissionMedia(String filename, List<Map<String, dynamic>> stops) {
  final name = normalizeMissionFilename(filename);
  final key = name.substring(0, name.lastIndexOf('.'));
  final base = key.replaceFirst(RegExp(r'_(image|audio)$'), '');
  final matches = <int>[
    for (var i = 0; i < stops.length; i++)
      if ([
        _mediaKey(stops[i]['id'].toString()),
        _mediaKey(stops[i]['title'].toString()),
      ].any((v) => v == key || v == base))
        i,
  ];
  return matches.length == 1 ? matches.single : null;
}

List<String> _values(String s) =>
    s.split('|').map((v) => v.trim()).where((v) => v.isNotEmpty).toList();
List<String> _sourceValues(String s) => s
    .split(RegExp(r'[|\r\n]+'))
    .map((v) => v.trim())
    .where((v) => v.isNotEmpty)
    .toSet()
    .toList();
String _verificationMethodOf(Map<String, dynamic> s) {
  final method = s['verification_method']?.toString();
  if (_verificationLabels.containsKey(method)) return method!;
  return (s['sources'] as List?)?.isNotEmpty == true ? 'web' : 'pending';
}

String? _sourceError(String input) {
  for (final v in _sourceValues(input)) {
    final u = Uri.tryParse(v);
    if (u == null ||
        u.scheme != 'https' ||
        u.host.isEmpty ||
        RegExp(r'\s').hasMatch(v))
      return 'Use HTTPS links only here. Put offline evidence in verification notes.';
  }
  return null;
}

bool _hasEvidence(Map<String, dynamic> s) {
  final method = _verificationMethodOf(s);
  if (method == 'pending') return false;
  if (method == 'web') return (s['sources'] as List?)?.isNotEmpty == true;
  return _filled(s, 'verification_notes');
}

/// Quoted cells, multiline stories and escaped quotes; CSV or tab-delimited TXT.
List<List<String>> parseMissionText(String text) {
  text = text
      .replaceFirst('\uFEFF', '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  final delimiter = text.split('\n').first.contains('\t') ? '\t' : ',';
  final rows = <List<String>>[];
  var row = <String>[];
  var field = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (c == '"') {
      if (quoted && i + 1 < text.length && text[i + 1] == '"') {
        field.write('"');
        i++;
      } else {
        quoted = !quoted;
      }
    } else if (!quoted && (c == delimiter || c == '\n')) {
      row.add(field.toString().trim());
      field = StringBuffer();
      if (c == '\n') {
        if (row.any((v) => v.isNotEmpty)) rows.add(row);
        row = <String>[];
      }
    } else {
      field.write(c);
    }
  }
  if (quoted) throw const FormatException('Unclosed quoted cell.');
  row.add(field.toString().trim());
  if (row.any((v) => v.isNotEmpty)) rows.add(row);
  return rows;
}

void _validateStop(Map<String, dynamic> s) {
  final id = s['id'].toString();
  if (!RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$').hasMatch(id) || id.length > 80)
    throw FormatException('Invalid content ID: $id');
  for (final k in ['title', 'story']) {
    if (!_filled(s, k)) throw FormatException('$id: $k required.');
  }
  if ((s['hook'] ?? '').toString().length > 140)
    throw FormatException(
      '$id: discovery hook must be 140 characters or less.',
    );
  for (final k in _lists) {
    final values = List<String>.from(s[k] as List);
    if (k != 'sources' && values.toSet().length != values.length)
      throw FormatException('$id: $k must contain distinct references.');
    if (k == 'sources') {
      final error = _sourceError(values.join('|'));
      if (error != null) throw FormatException('$id: $error');
    } else if (values.any(
      (v) => !RegExp(
        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
      ).hasMatch(v),
    )) {
      throw FormatException('$id: invalid reference UUID.');
    }
  }
  if (s['verification_method'] != null &&
      !_verificationLabels.containsKey(s['verification_method']))
    throw FormatException('$id: invalid verification method.');
  if ((s['verification_notes'] ?? '').toString().length > 2000)
    throw FormatException('$id: verification notes exceed 2000 characters.');
}

/// Merge by stable ID, preserving existing attachments. Changed rows require
/// review again. No imported approval flags are trusted.
List<Map<String, dynamic>> mergeMissionRows(
  List<List<String>> rows,
  List<Map<String, dynamic>> current,
) {
  if (rows.length < 2)
    throw const FormatException(
      'Header and at least one content entry required.',
    );
  final headers = rows.first.map((v) => v.trim().toLowerCase()).toList();
  if (headers.toSet().length != headers.length ||
      _required.any((k) => !headers.contains(k)))
    throw const FormatException('Required columns: id, title, story.');
  final merged = [for (final s in current) Map<String, dynamic>.of(s)];
  final seen = <String>{};
  for (var i = 1; i < rows.length; i++) {
    final cells = rows[i];
    if (cells.every((v) => v.trim().isEmpty)) continue;
    String read(String k) {
      final n = headers.indexOf(k);
      return n < 0 || n >= cells.length ? '' : cells[n].trim();
    }

    final id = read('id');
    if (!seen.add(id)) throw FormatException('Duplicate content: $id');
    final at = merged.indexWhere((s) => s['id'] == id);
    final previous = at < 0 ? <String, dynamic>{} : merged[at];
    final next = <String, dynamic>{
      ...previous,
      'id': id,
      for (final k in ['title', 'story']) k: read(k),
      'objective': headers.contains('objective')
          ? read('objective')
          : (previous['objective'] ?? '').toString(),
      for (final k in ['lesson_ids', 'question_ids'])
        k: headers.contains(k)
            ? _values(read(k))
            : List<String>.from(previous[k] as List? ?? const []),
      'sources': headers.contains('sources')
          ? _sourceValues(read('sources'))
          : List<String>.from(previous['sources'] as List? ?? const []),
      if (headers.contains('verification_method') &&
          read('verification_method').isNotEmpty)
        'verification_method': read('verification_method').toLowerCase(),
      if (headers.contains('verification_notes'))
        'verification_notes': read('verification_notes'),
      if (headers.contains('hook')) 'hook': read('hook'),
      for (final k in _credits)
        if (read(k).isNotEmpty) k: read(k),
    };
    _validateStop(next);
    if (at < 0 ||
        [
          ..._required,
          ..._optionalContent,
          ..._evidence,
          'hook',
          ..._credits,
        ].any((k) => jsonEncode(previous[k]) != jsonEncode(next[k]))) {
      for (final k in _reviews) {
        next[k] = false;
      }
    }
    if (at < 0) {
      merged.add(next);
    } else {
      merged[at] = next;
    }
  }
  if (merged.isEmpty || merged.length > 50)
    throw const FormatException('Use 1–50 content entries.');
  return merged;
}

class HeritagePilotScreen extends StatefulWidget {
  const HeritagePilotScreen({super.key});
  @override
  State<HeritagePilotScreen> createState() => _HeritagePilotScreenState();
}

class _HeritagePilotScreenState extends State<HeritagePilotScreen> {
  final _db = Supabase.instance.client;
  final _title = TextEditingController(text: 'Monuments & Relics');
  List<Map<String, dynamic>> _stops = [];
  List<Map<String, dynamic>> _history = [];
  Map<String, dynamic>? _record;
  bool _busy = true, _failed = false, _dirty = false, _canPublish = false;
  String? _error;
  String _search = '', _filter = 'All';
  final _thumbs = <String, Future<String>>{};
  final _availability = <String, bool?>{};
  final _checkingPaths = <String>{};
  bool _assetPresent(Map<String, dynamic> s, String key) =>
      _filled(s, key) && _availability[s[key].toString()] == true;
  bool _readyStop(Map<String, dynamic> s) =>
      _filled(s, 'objective') &&
      _filled(s, 'hook') &&
      (s['question_ids'] as List?)?.isNotEmpty == true &&
      _reviews.every((k) => s[k] == true) &&
      _hasEvidence(s) &&
      _assetPresent(s, 'image_path') &&
      _filled(s, 'image_credit') &&
      _filled(s, 'image_license') &&
      (!_filled(s, 'audio_path') ||
          (_assetPresent(s, 'audio_path') &&
              _filled(s, 'audio_credit') &&
              _filled(s, 'audio_license')));
  bool _visible(Map<String, dynamic> s) =>
      (s['title'].toString() + ' ' + s['id'].toString()).toLowerCase().contains(
        _search.toLowerCase(),
      ) &&
      (_filter == 'All' ||
          (_filter == 'Needs review' && !_readyStop(s)) ||
          (_filter == 'Missing image' && !_assetPresent(s, 'image_path')) ||
          (_filter == 'Missing audio' && !_assetPresent(s, 'audio_path')) ||
          (_filter == 'Ready' && _readyStop(s)));
  Future<String> _thumbnail(String path) => _thumbs.putIfAbsent(
    path,
    () => _db.storage.from('mission_assets_v2').createSignedUrl(path, 600),
  );
  String get _status => _record?['status']?.toString() ?? 'local';
  bool get _editable => !_failed && (_status == 'local' || _status == 'draft');
  int get _ready => _stops.where(_readyStop).length;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<dynamic> _rpc(
    String action, {
    Map<String, dynamic>? manifest,
    int? expected,
    int? revision,
  }) async => await _db.rpc(
    'v2_mission_action',
    params: {
      'p_action': action,
      'p_id': heritageMissionId,
      if (manifest != null) 'p_manifest': manifest,
      if (expected != null) 'p_expected': expected,
      if (revision != null) 'p_revision': revision,
    },
  );
  List<Map<String, dynamic>> _seed() => [
    for (final s in heritageStops)
      {
        'id': s.id,
        'title': s.title,
        'objective': s.objective,
        'story': s.story,
        'lesson_ids': s.lessonIds,
        'question_ids': s.questionIds,
        'sources': s.sources,
        for (final k in _reviews) k: false,
      },
  ];
  void _adopt(dynamic r) {
    _record = r == null ? null : Map<String, dynamic>.from(r as Map);
    final m = _record?['manifest'] as Map?;
    _title.text = m?['title']?.toString() ?? 'Monuments & Relics';
    _stops = m == null
        ? _seed()
        : [
            for (final s in m['stops'] as List)
              Map<String, dynamic>.from(s as Map),
          ];
    _dirty = false;
    _thumbs.clear();
    _availability.clear();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _busy = true;
      _failed = false;
      _error = null;
    });
    try {
      if (await _db.rpc('is_active_admin') != true)
        throw StateError('Active administrator required.');
      final can = await _db.rpc('is_super_admin') == true;
      final r = await _rpc('get_preview');
      final history = await _rpc('history') as List;
      if (!mounted) return;
      setState(() {
        _canPublish = can;
        _adopt(r);
        _history = [
          for (final h in history) Map<String, dynamic>.from(h as Map),
        ];
      });
      await _verifyMedia();
    } catch (e) {
      if (mounted)
        setState(() {
          _failed = true;
          _error = e.toString();
        });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Confirm'),
            ),
          ],
        ),
      ) ==
      true;
  Future<void> _run(Future<void> Function() fn) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await fn();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() => _run(() async {
    if (_title.text.trim().isEmpty)
      throw const FormatException('Mission title required.');
    for (final s in _stops) {
      _validateStop(s);
    }
    final r = await _rpc(
      'save',
      manifest: {'title': _title.text.trim(), 'stops': _stops},
      expected: (_record?['edit_token'] as int?) ?? 0,
      revision: _record?['revision'] as int?,
    );
    if (mounted) {
      setState(() => _adopt(r));
      await _verifyMedia();
    }
  });
  Future<void> _transition(String action) async {
    if (!await _confirm(
      '$action mission?',
      action == 'publish'
          ? 'Publish this revision to Test1 only.'
          : 'Apply $action to the saved Test1 revision.',
    ))
      return;
    if (!mounted) return;
    await _run(() async {
      await _rpc(
        action,
        expected: _record?['edit_token'] as int?,
        revision: _record?['revision'] as int?,
      );
      if (mounted) await _load();
    });
  }

  Future<void> _import() => _run(() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['csv', 'txt', 'xlsx'],
    );
    if (file == null || !mounted) return;
    final bytes = await file.readAsBytes();
    if (bytes.length > 5 * 1024 * 1024)
      throw const FormatException('Maximum import size 5 MB.');
    List<List<String>> rows;
    if (file.name.toLowerCase().endsWith('.xlsx')) {
      final sheets = XlsxReader.read(bytes);
      if (sheets.isEmpty) throw const FormatException('No worksheet data.');
      if (!mounted) return;
      final chosen = sheets.length == 1
          ? sheets.first
          : await showDialog<XlsxSheet>(
              context: context,
              builder: (c) => SimpleDialog(
                title: const Text('Choose worksheet'),
                children: [
                  for (final s in sheets)
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(c, s),
                      child: Text(s.name),
                    ),
                ],
              ),
            );
      if (chosen == null) return;
      rows = chosen.rows;
    } else {
      rows = parseMissionText(utf8.decode(bytes));
    }
    final next = mergeMissionRows(rows, _stops);
    if (!mounted) return;
    if (!await _confirm(
      'Review import',
      '${rows.length - 1} input rows; ${next.length} total content entries. Changed rows require review. Confirm to save to the Test1 draft.',
    ))
      return;
    if (!mounted) return;
    setState(() {
      _stops = next;
      _dirty = true;
    });
    final saved = await _rpc(
      'save',
      manifest: {'title': _title.text.trim(), 'stops': next},
      expected: (_record?['edit_token'] as int?) ?? 0,
      revision: _record?['revision'] as int?,
    );
    if (mounted) {
      setState(() => _adopt(saved));
      await _verifyMedia();
    }
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Import saved to Test1 draft.')),
      );
  });
  Future<void> _pickReferences(
    BuildContext editor,
    TextEditingController field,
    bool lessons,
  ) async {
    var term = '';
    final search = await showDialog<String>(
      context: editor,
      builder: (c) => AlertDialog(
        title: Text(
          lessons ? 'Find a heritage lesson' : 'Find a knowledge check',
        ),
        content: TextField(
          autofocus: true,
          onChanged: (v) => term = v,
          onSubmitted: (v) => Navigator.pop(c, v.trim()),
          decoration: const InputDecoration(hintText: 'Enter a keyword'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, term.trim()),
            child: const Text('Search'),
          ),
        ],
      ),
    );
    if (search == null || search.isEmpty || !editor.mounted) return;
    try {
      final pattern = '%${search.replaceAll(RegExp(r'[%_]'), ' ')}%';
      final List<Map<String, dynamic>> rows;
      if (lessons) {
        rows = await _db
            .from('lesson_vocabulary')
            .select('id,term,category')
            .eq('content_type', 'adventure')
            .inFilter('category', ['History', 'Places'])
            .ilike('term', pattern)
            .limit(40);
      } else {
        final result = await _db
            .from('questions')
            .select('id,question,category,type,options,correct_answer_index')
            .inFilter('category', ['History', 'Places'])
            .ilike('question', pattern)
            .limit(40);
        rows = result.where(supportedHeritageQuestion).toList();
      }
      if (!editor.mounted) return;
      final selected = _values(field.text).toSet();
      final chosen = await showDialog<List<String>>(
        context: editor,
        builder: (c) => StatefulBuilder(
          builder: (c, refresh) => AlertDialog(
            title: Text(
              '${rows.length} matching ${lessons ? 'lessons' : 'checks'}',
            ),
            content: SizedBox(
              width: 540,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (rows.isEmpty)
                      const Text(
                        'No supported matching records. Try a different keyword.',
                      ),
                    for (final row in rows)
                      CheckboxListTile(
                        value: selected.contains(row['id'].toString()),
                        title: Text(
                          (row[lessons ? 'term' : 'question'] ?? '').toString(),
                        ),
                        subtitle: Text(row['category'].toString()),
                        onChanged: (v) => refresh(() {
                          if (v == true) {
                            selected.add(row['id'].toString());
                          } else {
                            selected.remove(row['id'].toString());
                          }
                        }),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, selected.toList()),
                child: const Text('Use selected references'),
              ),
            ],
          ),
        ),
      );
      if (chosen != null && editor.mounted) field.text = chosen.join('|');
    } catch (_) {
      if (editor.mounted)
        ScaffoldMessenger.of(editor).showSnackBar(
          const SnackBar(
            content: Text('Could not search Test1 references. Try again.'),
          ),
        );
    }
  }

  // A saved path is not evidence that the object still exists.
  Future<void> _verifyMedia() async {
    final paths = <String>{
      for (final s in _stops)
        for (final k in ['image_path', 'audio_path'])
          if (_filled(s, k)) s[k].toString(),
    };
    if (!mounted) return;
    setState(() {
      _checkingPaths.addAll(paths);
    });
    final results = <String, bool?>{};
    final pending = paths.toList();
    Future<void> check(String path) async {
      final slash = path.lastIndexOf('/');
      if (slash < 0) {
        results[path] = false;
        return;
      }
      final name = path.substring(slash + 1);
      try {
        final objects = await _db.storage
            .from('mission_assets_v2')
            .list(
              path: path.substring(0, slash),
              searchOptions: SearchOptions(search: name, limit: 100),
            );
        results[path] = objects.any((item) => item.name == name);
      } catch (_) {
        results[path] = null;
      }
    }

    for (var offset = 0; offset < pending.length; offset += 6) {
      if (!mounted) return;
      await Future.wait(pending.skip(offset).take(6).map(check));
    }
    if (mounted)
      setState(() {
        _availability.addAll(results);
        _checkingPaths.removeAll(paths);
      });
  }

  Future<void> _edit(int? i) async {
    if (_busy || !_editable) return;
    if (i == null && _stops.length >= 50) {
      setState(
        () => _error =
            'The current collection supports up to 50 content entries.',
      );
      return;
    }
    final original = i == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.of(_stops[i]);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ContentEditor(
          original: original,
          existingIds: _stops.map((row) => row['id'].toString()).toSet(),
          availability: Map<String, bool?>.of(_availability),
          thumbnail: _thumbnail,
          pickReferences: _pickReferences,
          onSave: (next, image, audio) async {
            if (!_editable || _busy)
              throw StateError('This draft is no longer editable.');
            _validateStop(next);
            final rows = [
              for (final row in _stops) Map<String, dynamic>.of(row),
            ];
            if (i == null) {
              if (rows.any((row) => row['id'] == next['id']))
                throw const FormatException(
                  'Content already exists. Open it to edit.',
                );
              if (rows.length >= 50)
                throw const FormatException(
                  'Maximum 50 entries in this collection.',
                );
            }
            final changed =
                [
                  ..._required,
                  ..._optionalContent,
                  ..._evidence,
                  'hook',
                  ..._credits,
                  'image_path',
                  'audio_path',
                ].any(
                  (k) =>
                      jsonEncode(next[k] ?? '') !=
                      jsonEncode(original[k] ?? ''),
                );
            if (changed || image != null || audio != null) {
              for (final k in _reviews) {
                next[k] = false;
              }
            }
            if (image != null) {
              next['image_path'] = await _storeMedia(
                next,
                image.name,
                image.bytes,
                false,
              );
            }
            if (audio != null) {
              next['audio_path'] = await _storeMedia(
                next,
                audio.name,
                audio.bytes,
                true,
              );
            }
            if (i == null) {
              rows.add(next);
            } else {
              rows[i] = next;
            }
            // Keep any previously imported local changes; save the entire version once.
            final r = await _rpc(
              'save',
              manifest: {'title': _title.text.trim(), 'stops': rows},
              expected: (_record?['edit_token'] as int?) ?? 0,
              revision: _record?['revision'] as int?,
            );
            if (!mounted) return;
            setState(() => _adopt(r));
            await _verifyMedia();
          },
        ),
      ),
    );
  }

  Future<String> _storeMedia(
    Map<String, dynamic> content,
    String filename,
    Uint8List bytes,
    bool audio,
  ) async {
    final ext = filename.split('.').last.toLowerCase();
    if (audio ? ext != 'mp3' : !['png', 'jpg', 'jpeg', 'webp'].contains(ext))
      throw const FormatException('Choose the correct media type.');
    final mime = audio
        ? 'audio/mpeg'
        : ext == 'png'
        ? 'image/png'
        : ext == 'webp'
        ? 'image/webp'
        : 'image/jpeg';
    if (bytes.length < 12 || bytes.length > 15 * 1024 * 1024)
      throw const FormatException('Invalid media size; maximum 15 MB.');
    final valid = audio
        ? ((bytes[0] == 73 && bytes[1] == 68 && bytes[2] == 51) ||
              (bytes[0] == 255 && (bytes[1] & 224) == 224))
        : mime == 'image/png'
        ? listEquals(bytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10])
        : mime == 'image/webp'
        ? String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
              String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP'
        : bytes[0] == 255 && bytes[1] == 216 && bytes[2] == 255;
    if (!valid)
      throw const FormatException('File contents do not match the extension.');
    final slug = _mediaKey(content['id'].toString());
    final stem = '${slug}_${audio ? 'audio' : 'image'}';
    final prefix = '$heritageMissionId/${content['id']}';
    final store = _db.storage.from('mission_assets_v2');
    // Immutable versions prevent a replacement from changing a published revision.
    for (var version = 1; version <= 100; version++) {
      final path = '$prefix/$stem${version == 1 ? '' : '_v$version'}.$ext';
      try {
        await store.uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: mime, upsert: false),
        );
        return path;
      } on StorageException catch (e) {
        if (e.statusCode != '409' && e.statusCode != '400') rethrow;
        // Only reuse an existing object if its contents are identical. A
        // permission/network error must propagate rather than masquerade as a collision.
        final existing = await store.download(path);
        if (listEquals(existing, bytes)) return path;
      }
    }
    throw StateError('Too many asset versions for this content.');
  }

  Future<void> _uploadMedia(
    int i,
    String filename,
    Uint8List bytes,
    bool audio,
  ) async {
    final path = await _storeMedia(_stops[i], filename, bytes, audio);
    if (mounted)
      setState(() {
        _availability[path] = true;
        final key = audio ? 'audio_path' : 'image_path';
        if (_stops[i][key] != path) {
          _stops[i][key] = path;
          _stops[i][audio ? 'audio_credit' : 'image_credit'] = '';
          _stops[i][audio ? 'audio_license' : 'image_license'] = '';
          _stops[i]['rights_approved'] = false;
          _dirty = true;
        }
      });
  }

  Future<void> _bulkMedia() => _run(() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp', 'mp3'],
    );
    if (files.isEmpty || !mounted) return;
    final matches = <int, int>{};
    final destinations = <String, List<int>>{};
    final skipped = <String>[];
    for (var n = 0; n < files.length; n++) {
      final file = files[n];
      try {
        final name = normalizeMissionFilename(file.name);
        final i = matchMissionMedia(name, _stops);
        if (i == null) {
          skipped.add('${file.name}: no unique content match');
          continue;
        }
        final key = '$i:${name.endsWith('.mp3')}';
        destinations.putIfAbsent(key, () => []).add(n);
        matches[n] = i;
      } catch (_) {
        skipped.add('${file.name}: unsupported filename');
      }
    }
    for (final group in destinations.values.where((g) => g.length > 1)) {
      for (final n in group) {
        matches.remove(n);
        skipped.add(
          '${files[n].name}: multiple files for the same content and type',
        );
      }
    }
    if (!mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Review media • ${matches.length} matched'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Exact content ID/title matches only. Existing attachments may be replaced; new media requires fresh rights review.',
                ),
                for (final e in matches.entries)
                  ListTile(
                    dense: true,
                    title: Text(files[e.key].name),
                    subtitle: Text('→ ${_stops[e.value]['title']}'),
                  ),
                if (skipped.isNotEmpty)
                  Text(
                    '${skipped.length} skipped',
                    style: Theme.of(c).textTheme.titleMedium,
                  ),
                for (final reason in skipped) Text(reason),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: matches.isEmpty ? null : () => Navigator.pop(c, true),
            child: const Text('Attach matched files'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    var success = 0;
    final failures = <String>[];
    for (final e in matches.entries) {
      if (!mounted) return;
      final file = files[e.key];
      try {
        await _uploadMedia(
          e.value,
          file.name,
          await file.readAsBytes(),
          normalizeMissionFilename(file.name).endsWith('.mp3'),
        );
        success++;
      } catch (error) {
        failures.add('${file.name}: $error');
      }
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('$success attached • ${failures.length} failed'),
        content: SizedBox(
          width: 500,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Save draft to deliver the successful attachments to QA.',
                ),
                for (final reason in [...skipped, ...failures]) Text(reason),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  });
  Future<void> _rollback() async {
    final archived = _history.where((r) => r['status'] == 'archived').toList();
    final chosen = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Restore archived revision'),
        children: [
          for (final r in archived)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, r['revision'] as int),
              child: Text('Revision ${r['revision']}'),
            ),
        ],
      ),
    );
    if (chosen == null ||
        !mounted ||
        !await _confirm(
          'Restore revision $chosen?',
          'Creates a new published Test1 revision.',
        ))
      return;
    if (!mounted) return;
    await _run(() async {
      await _rpc(
        'rollback',
        revision: chosen,
        expected: _record?['revision'] as int?,
      );
      if (mounted) await _load();
    });
  }

  Widget _metric(String label, int value) => Chip(
    label: Text(
      '$label  $value',
      style: const TextStyle(fontWeight: FontWeight.w600),
    ),
  );
  Widget _mediaStatus(Map<String, dynamic> content, bool audio) {
    final key = audio ? 'audio_path' : 'image_path';
    if (!_filled(content, key))
      return const Text('—', semanticsLabel: 'Not attached');
    final path = content[key].toString();
    if (_checkingPaths.contains(path))
      return const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    final available = _availability[path];
    if (available != true)
      return Tooltip(
        message: available == false
            ? 'File missing in Storage'
            : 'Unable to verify file',
        child: Icon(
          available == false ? Icons.error_outline : Icons.help_outline,
          color: Theme.of(context).colorScheme.error,
        ),
      );
    if (audio)
      return const Tooltip(
        message: 'Audio available',
        child: Icon(Icons.check_circle, color: Colors.green),
      );
    return SizedBox(
      width: 44,
      height: 44,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: FutureBuilder<String>(
          future: _thumbnail(path),
          builder: (context, snapshot) => snapshot.hasData
              ? Image.network(
                  snapshot.data!,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      const Icon(Icons.broken_image_outlined),
                )
              : const Icon(Icons.image_outlined),
        ),
      ),
    );
  }

  Widget _contentTable() {
    final indexes = [
      for (var i = 0; i < _stops.length; i++)
        if (_visible(_stops[i])) i,
    ];
    if (indexes.isEmpty)
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Text('No matching content.'),
      );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: box.maxWidth),
            child: DataTable(
              showCheckboxColumn: false,
              columnSpacing: 24,
              dataRowMinHeight: 64,
              dataRowMaxHeight: 72,
              columns: const [
                DataColumn(label: Text('Content')),
                DataColumn(label: Text('Image')),
                DataColumn(label: Text('Audio')),
                DataColumn(label: Text('Review')),
              ],
              rows: [
                for (final i in indexes)
                  DataRow(
                    onSelectChanged: _busy || !_editable
                        ? null
                        : (_) => _edit(i),
                    cells: [
                      DataCell(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _stops[i]['title'].toString(),
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (_editable) ...[
                              const SizedBox(width: 8),
                              IconButton(
                                tooltip: 'Edit content',
                                onPressed: _busy ? null : () => _edit(i),
                                icon: const Icon(Icons.edit_outlined, size: 18),
                              ),
                              PopupMenuButton<String>(
                                enabled: !_busy,
                                tooltip: 'Content actions',
                                onSelected: (action) async {
                                  if (action == 'remove') {
                                    if (await _confirm(
                                      'Remove content?',
                                      'The saved revision is unchanged until you save.',
                                    )) {
                                      if (mounted)
                                        setState(() {
                                          _stops.removeAt(i);
                                          _dirty = true;
                                        });
                                    }
                                  } else if (mounted) {
                                    setState(() {
                                      final row = _stops.removeAt(i);
                                      _stops.insert(
                                        action == 'up' ? i - 1 : i + 1,
                                        row,
                                      );
                                      _dirty = true;
                                    });
                                  }
                                },
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: 'up',
                                    enabled: i > 0,
                                    child: const Text('Move up'),
                                  ),
                                  PopupMenuItem(
                                    value: 'down',
                                    enabled: i < _stops.length - 1,
                                    child: const Text('Move down'),
                                  ),
                                  PopupMenuItem(
                                    value: 'remove',
                                    enabled: _stops.length > 1,
                                    child: const Text('Remove'),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      DataCell(_mediaStatus(_stops[i], false)),
                      DataCell(_mediaStatus(_stops[i], true)),
                      DataCell(
                        Chip(
                          label: Text(
                            _readyStop(_stops[i]) ? 'Ready' : 'Pending',
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    floatingActionButton: _editable && !_busy
        ? FloatingActionButton.extended(
            onPressed: () => _edit(null),
            icon: const Icon(Icons.add),
            label: const Text('Add content'),
          )
        : null,
    appBar: AppBar(
      title: Text(_title.text),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _busy
              ? null
              : () async {
                  if (!_dirty ||
                      await _confirm(
                        'Discard local changes?',
                        'Unsaved edits will be lost.',
                      )) {
                    if (mounted) await _load();
                  }
                },
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
            children: [
              if (_busy) const LinearProgressIndicator(),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (_failed)
                TextButton(
                  onPressed: _busy ? null : _load,
                  child: const Text('Retry'),
                ),
              if (!_failed) ...[
                Text(
                  'Test1 • $_status${_record == null ? '' : ' · revision ${_record!['revision']}'}${_dirty ? ' · unsaved' : ''}',
                ),
                TextField(
                  controller: _title,
                  enabled: _editable && !_busy,
                  onChanged: (_) => setState(() => _dirty = true),
                  decoration: const InputDecoration(
                    labelText: 'Collection title',
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _metric('Content', _stops.length),
                    _metric(
                      'Images',
                      _stops
                          .where((s) => _assetPresent(s, 'image_path'))
                          .length,
                    ),
                    _metric(
                      'Audio',
                      _stops
                          .where((s) => _assetPresent(s, 'audio_path'))
                          .length,
                    ),
                    _metric('Ready', _ready),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (_editable)
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _import,
                        icon: const Icon(Icons.upload_file),
                        label: const Text('Import CSV / TXT / XLSX'),
                      ),
                    if (_editable)
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _bulkMedia,
                        icon: const Icon(Icons.collections_outlined),
                        label: const Text('Bulk media'),
                      ),
                    if (_editable)
                      FilledButton(
                        onPressed: _busy || (!_dirty && _record != null)
                            ? null
                            : _save,
                        child: const Text('Save draft'),
                      ),
                    if (_status == 'draft')
                      OutlinedButton(
                        onPressed:
                            _busy ||
                                _dirty ||
                                _stops.isEmpty ||
                                _ready != _stops.length
                            ? null
                            : () => _transition('submit'),
                        child: const Text('Submit'),
                      ),
                    if (_status == 'submitted')
                      OutlinedButton(
                        onPressed: _busy ? null : () => _transition('reopen'),
                        child: const Text('Reopen'),
                      ),
                    if (_status == 'submitted' && _canPublish)
                      FilledButton(
                        onPressed: _busy ? null : () => _transition('publish'),
                        child: const Text('Publish on Test1'),
                      ),
                    if (_status == 'draft' || _status == 'submitted')
                      TextButton(
                        onPressed: _busy ? null : () => _transition('discard'),
                        child: const Text('Discard'),
                      ),
                    if (_status == 'published')
                      FilledButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                _record = null;
                                _dirty = true;
                              }),
                        child: const Text('New draft'),
                      ),
                    if (_status == 'published' &&
                        _canPublish &&
                        _history.any((r) => r['status'] == 'archived'))
                      TextButton(
                        onPressed: _busy ? null : _rollback,
                        child: const Text('Restore revision'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                ExpansionTile(
                  title: const Text('Import format and media matching'),
                  tilePadding: EdgeInsets.zero,
                  children: const [
                    Padding(
                      padding: EdgeInsets.all(8),
                      child: Text(
                        'Required import columns: id, title, story. Optional: objective, lesson_ids, question_ids, sources, verification_method, verification_notes, hook, media credits and licenses. Separate references with |. Existing IDs merge; new IDs append. For bulk matching, use the content name (e.g. cotton_tree_image.png or cotton_tree_audio.mp3). The editor names individually attached files automatically. Review matches and save before submitting.',
                      ),
                    ),
                  ],
                ),
                TextField(
                  onChanged: (v) => setState(() => _search = v),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search discoveries',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final filter in [
                      'All',
                      'Needs review',
                      'Missing image',
                      'Missing audio',
                      'Ready',
                    ])
                      ChoiceChip(
                        label: Text(filter),
                        selected: _filter == filter,
                        onSelected: (_) => setState(() => _filter = filter),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                _contentTable(),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

class _SelectedMedia {
  final String name;
  final Uint8List bytes;
  const _SelectedMedia(this.name, this.bytes);
}

typedef _SaveContent =
    Future<void> Function(
      Map<String, dynamic> row,
      _SelectedMedia? image,
      _SelectedMedia? audio,
    );
typedef _PickReference =
    Future<void> Function(
      BuildContext context,
      TextEditingController field,
      bool lessons,
    );

class _ContentEditor extends StatefulWidget {
  final Map<String, dynamic> original;
  final Set<String> existingIds;
  final Map<String, bool?> availability;
  final Future<String> Function(String path) thumbnail;
  final _PickReference pickReferences;
  final _SaveContent onSave;
  const _ContentEditor({
    required this.original,
    required this.existingIds,
    required this.availability,
    required this.thumbnail,
    required this.pickReferences,
    required this.onSave,
  });
  @override
  State<_ContentEditor> createState() => _ContentEditorState();
}

class _ContentEditorState extends State<_ContentEditor> {
  static const _keys = [
    'title',
    'objective',
    'hook',
    'story',
    'lesson_ids',
    'question_ids',
    'sources',
    'verification_notes',
    'image_credit',
    'image_license',
    'audio_credit',
    'audio_license',
  ];
  late final Map<String, TextEditingController> _fields;
  late final Map<String, bool> _reviewsState;
  late String _verificationMethod;
  final _form = GlobalKey<FormState>();
  _SelectedMedia? _image, _audio;
  bool _saving = false,
      _reading = false,
      _removeImage = false,
      _removeAudio = false;
  bool _referenceDialog = false;
  String? _error;
  bool get _new => widget.original.isEmpty;
  bool get _busy => _saving || _reading || _referenceDialog;
  String get _id => _new
      ? _mediaKey(_fields['title']!.text).replaceAll('_', '-')
      : widget.original['id'].toString();
  @override
  void initState() {
    super.initState();
    _fields = {
      for (final k in _keys)
        k: TextEditingController(
          text: widget.original[k] is List
              ? (widget.original[k] as List).join('|')
              : (widget.original[k] ?? '').toString(),
        ),
    };
    _reviewsState = {for (final k in _reviews) k: widget.original[k] == true};
    _verificationMethod = _verificationMethodOf(widget.original);
    _fields['title']!.addListener(_updateTitle);
  }

  void _updateTitle() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _existingPath(bool audio) =>
      ((audio ? _removeAudio : _removeImage)
              ? ''
              : widget.original[audio ? 'audio_path' : 'image_path'] ?? '')
          .toString();
  String _predictedName(bool audio, _SelectedMedia media) {
    final ext = media.name.split('.').last.toLowerCase();
    final slug = _mediaKey(_id);
    return '${slug.isEmpty ? 'content' : slug}_${audio ? 'audio' : 'image'}.$ext';
  }

  Future<void> _readMedia(
    String name,
    int? size,
    Future<Uint8List> Function() read,
    bool audio,
  ) async {
    if (_busy) return;
    setState(() {
      _reading = true;
      _error = null;
    });
    try {
      if (size != null && (size < 12 || size > 15 * 1024 * 1024))
        throw const FormatException('Choose a media file up to 15 MB.');
      final ext = name.split('.').last.toLowerCase();
      if (audio &&
          ![
            'mp3',
            'wav',
            'm4a',
            'aac',
            'ogg',
            'opus',
            'webm',
            'flac',
          ].contains(ext))
        throw const FormatException(
          'Choose an MP3, WAV, M4A, AAC, OGG, OPUS, WebM or FLAC recording.',
        );
      if (!audio && !['png', 'jpg', 'jpeg', 'webp'].contains(ext))
        throw const FormatException('Choose PNG, JPG, JPEG or WebP.');
      var data = await read();
      if (data.length < 12 || data.length > 15 * 1024 * 1024)
        throw const FormatException('Invalid media size.');
      if (audio && ext != 'mp3') {
        data = await convertHeritageAudioToMp3(data);
        name = 'converted_audio.mp3';
        if (data.length < 12 || data.length > 15 * 1024 * 1024)
          throw const FormatException(
            'Converted MP3 exceeds the 15 MB limit or is empty.',
          );
      }
      // Decode image bytes now, rather than accepting a corrupted image silently.
      if (!audio) {
        final image = await decodeImageFromList(data);
        image.dispose();
      }
      if (!mounted) return;
      setState(() {
        final current = audio ? _audio : _image;
        if (current == null || !listEquals(current.bytes, data)) {
          _fields[audio ? 'audio_credit' : 'image_credit']!.clear();
          _fields[audio ? 'audio_license' : 'image_license']!.clear();
          _reviewsState['rights_approved'] = false;
        }
        if (audio) {
          _audio = _SelectedMedia(name, data);
          _removeAudio = false;
        } else {
          _image = _SelectedMedia(name, data);
          _removeImage = false;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _browse(bool audio) async {
    if (_busy) return;
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: audio
            ? const ['mp3', 'wav', 'm4a', 'aac', 'ogg', 'opus', 'webm', 'flac']
            : const ['png', 'jpg', 'jpeg', 'webp'],
      );
      if (file == null || !mounted) return;
      await _readMedia(file.name, await file.length(), file.readAsBytes, audio);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  void _removeMedia(bool audio) {
    setState(() {
      if (audio) {
        _audio = null;
        _removeAudio = true;
      } else {
        _image = null;
        _removeImage = true;
      }
      _fields[audio ? 'audio_credit' : 'image_credit']!.clear();
      _fields[audio ? 'audio_license' : 'image_license']!.clear();
      _reviewsState['rights_approved'] = false;
    });
  }

  Future<void> _save() async {
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final next = <String, dynamic>{
        ...widget.original,
        'id': _id,
        for (final k in _keys)
          k: k == 'sources'
              ? _sourceValues(_fields[k]!.text)
              : _lists.contains(k)
              ? _values(_fields[k]!.text)
              : _fields[k]!.text.trim(),
        'verification_method': _verificationMethod,
        ..._reviewsState,
      };
      if (_new && widget.existingIds.contains(_id))
        throw const FormatException(
          'This content already exists. Open its row to edit it.',
        );
      if (_removeImage) next.remove('image_path');
      if (_removeAudio) next.remove('audio_path');
      _validateStop(next);
      await widget.onSave(next, _image, _audio);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _findReferences(bool lessons) async {
    if (_busy) return;
    setState(() => _referenceDialog = true);
    try {
      await widget.pickReferences(
        context,
        _fields[lessons ? 'lesson_ids' : 'question_ids']!,
        lessons,
      );
    } finally {
      if (mounted) setState(() => _referenceDialog = false);
    }
  }

  Widget _field(
    String key,
    String label, {
    int lines = 1,
    bool requiredField = false,
    String? hint,
    int? maxLength,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextFormField(
      controller: _fields[key],
      enabled: !_busy,
      maxLines: lines,
      maxLength: maxLength,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        border: const OutlineInputBorder(),
        alignLabelWithHint: lines > 1,
      ),
      validator: key == 'sources'
          ? (value) => _sourceError(value ?? '')
          : requiredField
          ? (value) => (value ?? '').trim().isEmpty ? 'Required' : null
          : null,
    ),
  );
  Widget _section(String title, List<Widget> children) => Card(
    margin: const EdgeInsets.only(bottom: 16),
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    ),
  );
  Widget _media(bool audio) {
    final selected = audio ? _audio : _image;
    final path = _existingPath(audio);
    final kind = audio ? 'Audio' : 'Image';
    final available = widget.availability[path];
    final color = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(kind, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        _MediaDropArea(
          enabled: !_busy,
          onFile: (name, size, read) => _readMedia(name, size, read, audio),
          onError: (message) => setState(() => _error = message),
          onBrowse: () => _browse(audio),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (!audio && selected != null)
                ClipOval(
                  child: Image.memory(
                    selected.bytes,
                    width: 104,
                    height: 104,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) =>
                        const Icon(Icons.broken_image_outlined),
                  ),
                )
              else if (!audio && path.isNotEmpty && available == true)
                FutureBuilder<String>(
                  future: widget.thumbnail(path),
                  builder: (context, snapshot) => snapshot.hasData
                      ? ClipOval(
                          child: Image.network(
                            snapshot.data!,
                            width: 104,
                            height: 104,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                const Icon(Icons.broken_image_outlined),
                          ),
                        )
                      : const Icon(Icons.image_outlined, size: 36),
                )
              else
                Icon(
                  audio
                      ? Icons.audio_file_outlined
                      : Icons.add_photo_alternate_outlined,
                  size: 36,
                  color: color.primary,
                ),
              const SizedBox(height: 8),
              Text(
                selected != null
                    ? _predictedName(audio, selected)
                    : path.isNotEmpty
                    ? path.split('/').last
                    : 'Drop ${kind.toLowerCase()} here',
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                selected != null
                    ? 'Ready to upload • name assigned automatically'
                    : path.isNotEmpty
                    ? (available == true
                          ? 'Available in Storage'
                          : available == false
                          ? 'File missing in Storage'
                          : 'Availability not verified')
                    : (audio
                          ? 'MP3 or common recordings · up to 15 MB'
                          : 'PNG, JPG, JPEG, WebP · up to 15 MB'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              TextButton.icon(
                onPressed: _busy ? null : () => _browse(audio),
                icon: const Icon(Icons.folder_open),
                label: Text(
                  selected != null || path.isNotEmpty
                      ? 'Replace'
                      : 'Browse files',
                ),
              ),
            ],
          ),
        ),
        if (selected != null || path.isNotEmpty)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _busy ? null : () => _removeMedia(audio),
              icon: const Icon(Icons.link_off),
              label: const Text('Remove attachment'),
            ),
          ),
        const SizedBox(height: 12),
        _field(audio ? 'audio_credit' : 'image_credit', '$kind credit'),
        _field(
          audio ? 'audio_license' : 'image_license',
          '$kind license / permission',
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: Text(_new ? 'Add content' : 'Edit content')),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  onPressed: _busy ? null : _save,
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_outlined),
                  label: Text(_saving ? 'Saving…' : 'Save content'),
                ),
              ],
            ),
          ),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1000),
              child: Form(
                key: _form,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (_busy) const LinearProgressIndicator(),
                    if (_reading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('Preparing media…'),
                      ),
                    if (_error != null)
                      Card(
                        color: Theme.of(context).colorScheme.errorContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            _error!,
                            style: TextStyle(
                              color: Theme.of(
                                context,
                              ).colorScheme.onErrorContainer,
                            ),
                          ),
                        ),
                      ),
                    _section('Content details', [
                      _field(
                        'title',
                        'Content title',
                        requiredField: true,
                        hint: 'Cotton Tree',
                      ),
                      if (_id.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            'Content ID: $_id',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      _field(
                        'objective',
                        'Theme / objective (optional for draft)',
                        hint: 'Memory and identity',
                      ),
                      _field(
                        'hook',
                        'Discovery hook',
                        maxLength: 140,
                        hint: 'A curiosity-led question',
                      ),
                      _field(
                        'story',
                        'Story / description',
                        lines: 5,
                        requiredField: true,
                      ),
                    ]),
                    _section('Media', [
                      LayoutBuilder(
                        builder: (context, constraints) =>
                            constraints.maxWidth >= 600
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: _media(false)),
                                  const SizedBox(width: 16),
                                  Expanded(child: _media(true)),
                                ],
                              )
                            : Column(
                                children: [
                                  _media(false),
                                  const SizedBox(height: 12),
                                  _media(true),
                                ],
                              ),
                      ),
                      const Text(
                        'Media is stored privately. Replacement files receive versioned names to protect published revisions. On Chrome, supported non-MP3 recordings are converted locally when selected.',
                      ),
                    ]),
                    _section('Verification & sources', [
                      DropdownButtonFormField<String>(
                        value: _verificationMethod,
                        decoration: const InputDecoration(
                          labelText: 'Verification method',
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (final e in _verificationLabels.entries)
                            DropdownMenuItem(
                              value: e.key,
                              child: Text(e.value),
                            ),
                        ],
                        onChanged: _busy
                            ? null
                            : (v) => setState(() {
                                _verificationMethod = v ?? 'pending';
                                _reviewsState['facts_approved'] = false;
                              }),
                      ),
                      const SizedBox(height: 12),
                      if (_verificationMethod != 'pending')
                        _field(
                          'verification_notes',
                          'Basis of verification',
                          lines: 3,
                          maxLength: 2000,
                          hint:
                              'Firsthand knowledge, named publication, museum record or cultural authority. Avoid private contact details.',
                        ),
                      _field(
                        'sources',
                        'External URLs (optional for draft)',
                        lines: 2,
                        hint: 'HTTPS links, one per line or separated by |',
                      ),
                      const Text(
                        'Save a draft without evidence. Before publication, approve facts using reliable evidence. Founder, community and documentary verification require notes; web verification requires an HTTPS source. Founder approval requires a super administrator.',
                      ),
                    ]),
                    _section('Linked learning content', [
                      const Text(
                        'Save now and link learning content later. At least one knowledge check, an objective and a hook are required before publication.',
                      ),
                      const SizedBox(height: 12),
                      _field(
                        'lesson_ids',
                        'Linked lessons (optional)',
                        lines: 2,
                        hint: 'Use Find lessons to select existing records',
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : () => _findReferences(true),
                          icon: const Icon(Icons.search),
                          label: const Text('Find lessons'),
                        ),
                      ),
                      const SizedBox(height: 14),
                      _field(
                        'question_ids',
                        'Linked knowledge checks (optional for draft)',
                        lines: 2,
                        hint: 'Use Find questions to select existing records',
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: _busy
                              ? null
                              : () => _findReferences(false),
                          icon: const Icon(Icons.search),
                          label: const Text('Find questions'),
                        ),
                      ),
                    ]),
                    _section('Review', [
                      const Text(
                        'Content or media changes reset approvals. Save first, then review the saved content.',
                      ),
                      for (final entry in const {
                        'facts_approved': 'Facts checked',
                        'rights_approved': 'Media rights checked',
                        'checks_approved': 'Knowledge checks reviewed',
                      }.entries)
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(entry.value),
                          value: _reviewsState[entry.key] ?? false,
                          onChanged: _busy
                              ? null
                              : (v) => setState(
                                  () => _reviewsState[entry.key] = v ?? false,
                                ),
                        ),
                      const Text(
                        'Save content updates the Test1 draft, including any unsaved changes already imported in the workspace. Publication remains separate.',
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MediaDropArea extends StatefulWidget {
  final bool enabled;
  final Future<void> Function(String, int?, Future<Uint8List> Function())
  onFile;
  final ValueChanged<String> onError;
  final VoidCallback onBrowse;
  final Widget child;
  const _MediaDropArea({
    required this.enabled,
    required this.onFile,
    required this.onError,
    required this.onBrowse,
    required this.child,
  });
  @override
  State<_MediaDropArea> createState() => _MediaDropAreaState();
}

class _MediaDropAreaState extends State<_MediaDropArea> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return DropTarget(
      onDragEntered: (_) {
        if (widget.enabled) setState(() => _hover = true);
      },
      onDragExited: (_) {
        if (mounted) setState(() => _hover = false);
      },
      onDragDone: (details) async {
        if (mounted) setState(() => _hover = false);
        if (!widget.enabled) return;
        if (details.files.length != 1) {
          widget.onError('Drop one file into each media field.');
          return;
        }
        try {
          final file = details.files.single;
          final size = await file.length();
          if (mounted && widget.enabled)
            await widget.onFile(file.name, size, file.readAsBytes);
        } catch (e) {
          if (mounted) widget.onError('Could not read dropped file: $e');
        }
      },
      child: InkWell(
        onTap: widget.enabled ? widget.onBrowse : null,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          constraints: const BoxConstraints(minHeight: 180),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _hover ? color.primaryContainer : color.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _hover ? color.primary : color.outlineVariant,
              width: _hover ? 2 : 1,
            ),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
