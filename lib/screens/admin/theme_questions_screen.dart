import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:kohntri_os_hq/models/language_question.dart';
import 'package:kohntri_os_hq/models/question.dart';
import 'package:kohntri_os_hq/screens/admin/add_edit_question.dart';
import 'package:kohntri_os_hq/screens/preview_question_screen.dart';
import 'package:kohntri_os_hq/services/language_question_service.dart';
import 'package:kohntri_os_hq/services/pending_operation_service.dart';
import 'package:kohntri_os_hq/utils/connectivity_helper.dart';
import 'package:kohntri_os_hq/widgets/language_question_editor.dart';

/// Dedicated language-only workspace; use the native model to retain media,
/// position and structured answers rather than round-tripping generic Question.
class ThemeQuestionsScreen extends StatefulWidget {
  final String themeId;
  final String themeName;
  final String languageName;
  final String languageId;

  const ThemeQuestionsScreen({
    super.key,
    required this.themeId,
    required this.themeName,
    required this.languageName,
    required this.languageId,
  });

  @override
  State<ThemeQuestionsScreen> createState() => _ThemeQuestionsScreenState();
}

class _ThemeQuestionsScreenState extends State<ThemeQuestionsScreen> {
  final _service = LanguageQuestionService();
  final _search = TextEditingController();
  final _selection = <String>{};
  List<LanguageQuestion> _rows = [];
  Set<String> _pending = {};
  String _type = 'all', _media = 'all', _status = 'all';
  bool _loading = true, _offline = false, _busy = false;
  bool _descending = false, _pendingKnown = false;
  String? _error;
  AudioPlayer? _player;
  StreamSubscription<void>? _completion;
  String? _playing;
  bool _audioBusy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _completion?.cancel();
    _player?.dispose();
    super.dispose();
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() { _loading = true; _error = null; });
    try {
      final online = await ConnectivityHelper.isOnline();
      final rows = await _service.getQuestionsForTheme(widget.themeId);
      Set<String> pending = {};
      var pendingKnown = false;
      try {
        pending = await PendingOperationService().getPendingIdsForTable('language_questions');
        pendingKnown = true;
      } catch (_) {
        // Some platforms do not support the local pending-operation store.
        if (mounted) _message('Local pending-operation status unavailable.');
      }
      if (!mounted) return;
      setState(() {
        _rows = rows.where((q) => q.themeId == widget.themeId &&
            q.languageTypeId == widget.languageId).toList();
        _pending = pending;
        _pendingKnown = pendingKnown;
        if (!pendingKnown) _status = 'all';
        _selection.retainAll(_rows.map((q) => q.id));
        _offline = !online;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not load questions. Refresh to retry.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _linked(String? value) {
    final uri = Uri.tryParse(value?.trim() ?? '');
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
  }
  String? _audio(LanguageQuestion q) =>
      q.audioUrl ?? q.typeData?['audio_url']?.toString();

  String _answer(LanguageQuestion q) {
    if (q.type == QuestionType.fillBlank.name) {
      final data = q.typeData;
      final correct = data?['correctAnswers'];
      final bank = data?['wordBank'];
      if (correct is! Map || bank is! List) return '—';
      final words = <String, String>{
        for (final item in bank.whereType<Map>())
          if (item['id'] != null) item['id'].toString(): item['text']?.toString() ?? '',
      };
      final entries = correct.entries.toList()
        ..sort((a, b) => (int.tryParse(a.key.toString()) ?? 0)
            .compareTo(int.tryParse(b.key.toString()) ?? 0));
      return entries.map((e) => words[e.value.toString()] ?? 'Unmapped')
          .join(' • ');
    }
    if (q.type == QuestionType.matchPairs.name) {
      final pairs = q.typeData?['pairs'];
      return pairs is List
          ? pairs.whereType<Map>().map((p) => "${p['left']} ↔ ${p['right']}").join(' • ')
          : '—';
    }
    if (q.type == QuestionType.textInput.name ||
        q.type == QuestionType.audioGuess.name) {
      return q.options.isEmpty ? '—' : q.options.join(' / ');
    }
    return q.correctAnswerIndex >= 0 && q.correctAnswerIndex < q.options.length
        ? q.options[q.correctAnswerIndex] : '—';
  }

  String _options(LanguageQuestion q) {
    if (q.type == QuestionType.fillBlank.name) {
      final bank = q.typeData?['wordBank'];
      if (bank is List) {
        return bank.whereType<Map>().map((p) => p['text']?.toString() ?? '')
            .where((s) => s.isNotEmpty).join(' • ');
      }
    }
    return q.options.join(' • ');
  }

  String _typeLabel(LanguageQuestion q) => QuestionType.values
      .where((t) => t.name == q.type).map((t) => t.displayName)
      .firstOrNull ?? q.type;

  List<LanguageQuestion> get _visible {
    final needle = _search.text.trim().toLowerCase();
    final result = _rows.where((q) {
      if (_type != 'all' && _type != q.type) return false;
      final image = _linked(q.imageUrl), audio = _linked(_audio(q));
      if (_media == 'noImage' && image) return false;
      if (_media == 'noAudio' && audio) return false;
      if (_media == 'both' && !(image && audio)) return false;
      if (_status == 'pending' && !_pending.contains(q.id)) return false;
      if (_status == 'saved' && _pending.contains(q.id)) return false;
      return [q.question, _options(q), _answer(q), q.explanation ?? '',
        q.position.toString(), _typeLabel(q)].join(' ').toLowerCase().contains(needle);
    }).toList();
    result.sort((a, b) {
      final c = a.position.compareTo(b.position);
      return _descending ? -c : c;
    });
    return result;
  }

  Future<void> _stopAudio() async {
    if (_player != null) await _player!.stop();
    if (mounted) setState(() => _playing = null);
  }

  Future<void> _toggleAudio(LanguageQuestion q) async {
    if (_audioBusy || _busy || !_linked(_audio(q))) return;
    final wasPlaying = _playing == q.id;
    setState(() => _audioBusy = true);
    try {
      await _stopAudio();
      if (!mounted || wasPlaying) return;
      final player = _player ??= AudioPlayer();
      _completion ??= player.onPlayerComplete.listen((_) {
        if (mounted) setState(() => _playing = null);
      });
      setState(() => _playing = q.id);
      await player.play(UrlSource(_audio(q)!.trim()));
    } catch (_) {
      if (mounted) setState(() => _playing = null);
      _message('Could not play audio. Tap to retry.');
    } finally {
      if (mounted) setState(() => _audioBusy = false);
    }
  }

  Future<void> _openEditor({LanguageQuestion? question, bool review = false,
      List<LanguageQuestion>? sequence}) async {
    if (_busy || _audioBusy || _loading) return;
    setState(() => _busy = true);
    try {
      if (!await ConnectivityHelper.isOnline()) {
        _message('Connect to the internet to save question changes.');
        return;
      }
      await _stopAudio();
      final items = sequence != null
          ? sequence.map<LanguageQuestion?>((q) => q).toList()
          : <LanguageQuestion?>[question];
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        if (!mounted) return;
        if (item != null && _pending.contains(item.id)) {
          _message('Resolve pending sync before editing this question.');
          break;
        }
        final bool? saved;
        if (item != null) {
          saved = await showLanguageQuestionEditor(context,
            question: item,
            languageName: widget.languageName,
            themeName: widget.themeName,
            saveAndNext: i + 1 < items.length,
            onSave: (edited) => _service.saveWorkspaceEdit(item, edited),
          );
        } else {
          saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
            builder: (_) => AddEditQuestionScreen(
              initialCategory: 'Languages',
              initialLanguageId: widget.languageId,
              initialThemeId: widget.themeId,
              workspaceReviewOnly: true,
              openReviewQueue: review,
            ),
          ));
        }
        if (!mounted) return;
        if (saved != true) break;
        if (item != null) _selection.remove(item.id);
      }
    } catch (_) {
      _message('Unable to open or complete the editor.');
    } finally {
      if (mounted) {
        await _load();
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _preview(LanguageQuestion q) async {
    if (_audioBusy || _busy) return;
    setState(() => _busy = true);
    try {
      await _stopAudio();
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PreviewQuestionScreen(
          questionData: q.toSupabase(),
          questionIndex: q.position,
        ),
      ));
    } catch (_) {
      _message('Could not open preview.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(LanguageQuestion q) async {
    if (_busy || _audioBusy || _pending.contains(q.id)) return;
    final yes = await showDialog<bool>(context: context, builder: (ctx) =>
      AlertDialog(
        title: const Text('Delete question?'),
        content: Text('This removes the saved question: ${q.question}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ));
    if (yes != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _stopAudio();
      if (await ConnectivityHelper.isOnline()) {
        await _service.deleteQuestion(q.id);
        _message('Question deleted.');
      } else {
        await PendingOperationService().enqueue('language_questions', 'delete', {'id': q.id});
        _message('Deletion queued for sync.');
      }
      await _load();
    } catch (_) {
      _message('Could not delete question. Retry.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _metric(String label, Object value) => Container(
    constraints: const BoxConstraints(minWidth: 120),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('$value', style: Theme.of(context).textTheme.titleLarge?.copyWith(
        color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold)),
      Text(label),
    ]),
  );

  Widget _filter(String label, String value, Map<String, String> choices,
      ValueChanged<String> set) => SizedBox(width: 190, child: DropdownButtonFormField<String>(
    value: value, isExpanded: true,
    decoration: InputDecoration(labelText: label, isDense: true, border: const OutlineInputBorder()),
    items: choices.entries.map((e) => DropdownMenuItem(value: e.key,
      child: Text(e.value, overflow: TextOverflow.ellipsis))).toList(),
    onChanged: (v) { if (v != null) setState(() => set(v)); },
  ));

  Widget _image(LanguageQuestion q) => _linked(q.imageUrl)
      ? ClipRRect(borderRadius: BorderRadius.circular(7), child: CachedNetworkImage(
          imageUrl: q.imageUrl!.trim(), width: 48, height: 48, fit: BoxFit.cover,
          errorWidget: (_, __, ___) => const Icon(Icons.broken_image_outlined)))
      : const Tooltip(message: 'No linked image', child: Icon(Icons.image_not_supported_outlined));

  Widget _audioButton(LanguageQuestion q) => IconButton(
    tooltip: !_linked(_audio(q)) ? 'No linked audio' : _playing == q.id ? 'Stop audio' : 'Listen to full audio',
    onPressed: !_linked(_audio(q)) || _busy || _audioBusy ? null : () => _toggleAudio(q),
    icon: Icon(!_linked(_audio(q)) ? Icons.remove_circle_outline
        : _playing == q.id ? Icons.stop_circle_outlined : Icons.play_circle_outline),
  );

  Widget _statusLabel(LanguageQuestion q) => Text(
    !_pendingKnown ? 'Sync unknown' : _pending.contains(q.id) ? 'Pending sync' : 'Saved',
    style: Theme.of(context).textTheme.labelMedium,
  );

  Widget _actions(LanguageQuestion q) => Row(mainAxisSize: MainAxisSize.min, children: [
    IconButton(tooltip: 'Learner preview', onPressed: _busy || _audioBusy ? null : () => _preview(q),
      icon: const Icon(Icons.visibility_outlined)),
    IconButton(tooltip: 'Edit question', onPressed: _busy || _audioBusy || _pending.contains(q.id) ? null : () => _openEditor(question: q),
      icon: const Icon(Icons.edit_outlined)),
    PopupMenuButton<String>(
      enabled: !_busy && !_audioBusy && !_pending.contains(q.id),
      onSelected: (_) => _delete(q),
      itemBuilder: (_) => const [PopupMenuItem(value: 'delete', child: Text('Delete question'))],
    ),
  ]);

  Widget _text(String value, {int lines = 2}) => Text(value, maxLines: lines,
      overflow: TextOverflow.ellipsis);
  Widget _columns(List<Widget> c) => Row(children: [
    SizedBox(width: 48, child: c[0]),
    Expanded(flex: 5, child: c[1]),
    const SizedBox(width: 12),
    Expanded(flex: 3, child: c[2]),
    const SizedBox(width: 12),
    SizedBox(width: 64, child: Center(child: c[3])),
    SizedBox(width: 64, child: Center(child: c[4])),
    SizedBox(width: 96, child: c[5]),
    SizedBox(width: 144, child: Align(alignment: Alignment.centerRight, child: c[6])),
  ]);

  Widget _row(LanguageQuestion q, bool wide) {
    final colors = Theme.of(context).colorScheme;
    final selection = Checkbox(value: _selection.contains(q.id),
      onChanged: _busy || _pending.contains(q.id) ? null : (v) => setState(() {
        if (v == true) { _selection.add(q.id); } else { _selection.remove(q.id); }
      }));
    final question = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _text(q.question, lines: 3),
      const SizedBox(height: 4),
      Text('${_typeLabel(q)} • Position ${q.position} • ${q.points} pts',
          style: Theme.of(context).textTheme.bodySmall),
    ]);
    final answer = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _text(_answer(q), lines: 3),
      if (_options(q).isNotEmpty) _text('Options: ${_options(q)}'),
      if (q.explanation?.trim().isNotEmpty == true) _text('Hint: ${q.explanation}'),
    ]);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.outlineVariant))),
      child: wide ? _columns([selection, question, answer, _image(q), _audioButton(q), _statusLabel(q), _actions(q)])
        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [selection, Expanded(child: question), _image(q)]),
          Padding(padding: const EdgeInsets.only(left: 48, top: 6), child: answer),
          Row(children: [_audioButton(q), _statusLabel(q), const Spacer(), _actions(q)]),
        ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final visible = _visible;
    final selected = visible.where((q) => _selection.contains(q.id) && !_pending.contains(q.id)).toList();
    final selectable = visible.where((q) => !_pending.contains(q.id)).toList();
    final allSelected = selectable.isNotEmpty && selectable.every((q) => _selection.contains(q.id));
    return Scaffold(
      appBar: AppBar(title: Text('Question workspace: ${widget.languageName} • ${widget.themeName}'),
        actions: [IconButton(tooltip: 'Refresh', onPressed: _busy || _loading ? null : _load, icon: const Icon(Icons.refresh))]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy || _loading || _audioBusy ? null : () => _openEditor(),
        icon: const Icon(Icons.add), label: const Text('Add question')),
      body: LayoutBuilder(builder: (context, constraints) {
        final wide = constraints.maxWidth >= 960;
        return CustomScrollView(slivers: [
          SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(16), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Language question workspace', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 4),
              const Text('Review imports before saving. Saved questions use the existing question collection; no separate draft workflow.'),
              if (_offline) const Padding(padding: EdgeInsets.only(top: 8),
                child: Text('Offline • cached questions may be shown. Editing requires connection.')),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: colors.error))),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                _metric('Questions', _rows.length),
                _metric('Image linked', _rows.where((q) => _linked(q.imageUrl)).length),
                _metric('Audio linked', _rows.where((q) => _linked(_audio(q))).length),
                _metric('Pending sync', _pendingKnown ? _rows.where((q) => _pending.contains(q.id)).length : '—'),
              ]),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton.icon(onPressed: _busy || _loading || _audioBusy ? null : () => _openEditor(review: true),
                  icon: const Icon(Icons.upload_file), label: const Text('Review import CSV / TXT / XLSX')),
                OutlinedButton.icon(onPressed: _busy || _loading || _audioBusy || selected.isEmpty ? null : () => _openEditor(sequence: selected),
                  icon: const Icon(Icons.edit_note), label: Text('Edit selected (${selected.length})')),
              ]),
              const SizedBox(height: 14),
              TextField(controller: _search, onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: 'Search questions, answers, hints or positions',
                  prefixIcon: const Icon(Icons.search), border: const OutlineInputBorder(),
                  suffixIcon: IconButton(tooltip: 'Clear search', onPressed: () => setState(() => _search.clear()), icon: const Icon(Icons.clear)))),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                _filter('Question type', _type, {'all': 'All types', for (final t in QuestionType.values) t.name: t.displayName}, (v) => _type = v),
                if (_pendingKnown) _filter('Sync status', _status, {'all': 'All statuses', 'saved': 'Saved', 'pending': 'Pending sync'}, (v) => _status = v),
                OutlinedButton.icon(onPressed: () => setState(() => _descending = !_descending),
                  icon: Icon(_descending ? Icons.arrow_downward : Icons.arrow_upward),
                  label: const Text('Position')),
              ]),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 6, children: [
                for (final e in const {'all': 'All media', 'noImage': 'Missing image', 'noAudio': 'Missing audio', 'both': 'Both linked'}.entries)
                  ChoiceChip(label: Text(e.value), selected: _media == e.key, onSelected: (v) => setState(() => _media = v ? e.key : 'all')),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Checkbox(value: allSelected, onChanged: _busy || selectable.isEmpty ? null : (v) => setState(() {
                  if (v == true) { _selection.addAll(selectable.map((q) => q.id)); }
                  else { _selection.removeAll(selectable.map((q) => q.id)); }
                })),
                Expanded(child: Text('${visible.length} of ${_rows.length} questions • ${selected.length} selected in view')),
                if (_selection.isNotEmpty) TextButton(onPressed: _busy ? null : () => setState(_selection.clear), child: const Text('Clear')),
              ]),
            ],
          ))),
          if (_loading) const SliverToBoxAdapter(child: Center(child: CircularProgressIndicator()))
          else if (visible.isEmpty) SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(24),
            child: Center(child: Text(_rows.isEmpty ? 'No questions to display.' : 'No matching questions.'))))
          else ...[
            if (wide) SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                decoration: BoxDecoration(color: colors.surfaceContainerHighest, borderRadius: const BorderRadius.vertical(top: Radius.circular(10))),
                child: _columns([const SizedBox(), const Text('Question'), const Text('Answer / Hint'), const Text('Image'), const Text('Audio'), const Text('Status'), const Text('Actions')])))),
            SliverPadding(padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList(delegate: SliverChildBuilderDelegate((_, i) => _row(visible[i], wide), childCount: visible.length))),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 100)),
        ]);
      }),
    );
  }
}
