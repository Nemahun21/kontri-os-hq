import 'dart:async';
import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:kohntri_os_hq/models/language_question.dart';
import 'package:kohntri_os_hq/models/question.dart';
import 'package:kohntri_os_hq/screens/preview_question_screen.dart';
import 'package:kohntri_os_hq/services/lesson_vocab_service.dart';
import 'package:kohntri_os_hq/widgets/shared_visual_assets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<bool?> showLanguageQuestionEditor(BuildContext context, {
  required LanguageQuestion question,
  required String languageName,
  required String themeName,
  required Future<void> Function(LanguageQuestion) onSave,
  bool saveAndNext = false,
}) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (_) => LanguageQuestionEditor(question: question,
    languageName: languageName, themeName: themeName, onSave: onSave,
    saveAndNext: saveAndNext),
);

class LanguageQuestionEditor extends StatefulWidget {
  final LanguageQuestion question;
  final String languageName, themeName;
  final Future<void> Function(LanguageQuestion) onSave;
  final bool saveAndNext;
  const LanguageQuestionEditor({super.key, required this.question,
    required this.languageName, required this.themeName, required this.onSave,
    this.saveAndNext = false});

  @override
  State<LanguageQuestionEditor> createState() => _LanguageQuestionEditorState();
}

bool _link(String? s) {
  final uri = Uri.tryParse(s?.trim() ?? '');
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}

class _LanguageQuestionEditorState extends State<LanguageQuestionEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _question, _hint, _position, _points, _image, _audio;
  late final List<TextEditingController> _options;
  late final Map<String, dynamic> _data;
  late final String _originalAudio;
  late int _correct;
  bool _busy = false, _playing = false, _audioBusy = false;
  String? _notice;
  String? _languageCode;
  AudioPlayer? _player;
  StreamSubscription<void>? _complete;
  LanguageQuestion get q => widget.question;
  bool get _choice => q.type == QuestionType.multipleChoice.name ||
      q.type == QuestionType.trueFalse.name || q.type == QuestionType.imageChoice.name;
  bool get _fill => q.type == QuestionType.fillBlank.name;
  bool get _match => q.type == QuestionType.matchPairs.name;
  bool get _textAnswer => q.type == QuestionType.textInput.name ||
      q.type == QuestionType.audioGuess.name || q.type == QuestionType.dragAndDrop.name;
  static const _sharedPrefix =
      'https://eeeusvsefoxbgshouqjb.supabase.co/storage/v1/object/public/vocabulary_assets_v2/';

  @override
  void initState() {
    super.initState();
    _question = TextEditingController(text: q.question);
    _hint = TextEditingController(text: q.explanation ?? '');
    _position = TextEditingController(text: q.position.toString());
    _points = TextEditingController(text: q.points.toString());
    _image = TextEditingController(text: q.imageUrl ?? '');
    _originalAudio = q.audioUrl ?? q.typeData?['audio_url']?.toString() ?? '';
    _audio = TextEditingController(text: _originalAudio);
    _options = q.options.map((o) => TextEditingController(text: o)).toList();
    if (_textAnswer && _options.isEmpty) _options.add(TextEditingController());
    _correct = q.correctAnswerIndex;
    _data = q.typeData == null ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(jsonEncode(q.typeData)) as Map);
  }

  @override
  void dispose() {
    for (final c in [_question, _hint, _position, _points, _image, _audio, ..._options]) {
      c.dispose();
    }
    _complete?.cancel();
    _player?.dispose();
    super.dispose();
  }

  void _message(String? message) {
    if (mounted) setState(() => _notice = message);
  }

  Future<String> _mediaContext() async {
    final client = Supabase.instance.client;
    final store = client.storage.from(LessonVocabularyService.draftBucket);
    if (store.getPublicUrl('images/check.png') != '${_sharedPrefix}images/check.png') {
      throw StateError('Shared media is only enabled on Test1.');
    }
    if (await client.rpc('is_active_admin') != true) {
      throw StateError('Active administrator required.');
    }
    if (_languageCode != null) return _languageCode!;
    final row = await client.from('language_type').select('code')
        .eq('id', q.languageTypeId).single();
    final code = row['code']?.toString().trim().toLowerCase() ?? '';
    if (!RegExp(r'^[a-z0-9]+$').hasMatch(code)) {
      throw StateError('This language has no supported storage code.');
    }
    return _languageCode = code;
  }

  Future<void> _stop() async {
    if (_player != null) await _player!.stop();
    if (mounted) setState(() => _playing = false);
  }

  Future<void> _listen() async {
    if (_busy || _audioBusy || !_link(_audio.text)) return;
    final wasPlaying = _playing;
    setState(() => _audioBusy = true);
    try {
      await _stop();
      if (!mounted || wasPlaying) return;
      final player = _player ??= AudioPlayer();
      _complete ??= player.onPlayerComplete.listen((_) {
        if (mounted) setState(() => _playing = false);
      });
      setState(() => _playing = true);
      await player.play(UrlSource(_audio.text.trim()));
    } catch (_) {
      if (mounted) setState(() => _playing = false);
      _message('Audio could not play. Check the link and retry.');
    } finally {
      if (mounted) setState(() => _audioBusy = false);
    }
  }

  Future<void> _mediaTask(Future<void> Function() task) async {
    if (_busy || _audioBusy) return;
    setState(() { _busy = true; _notice = null; });
    try {
      await _stop();
      if (!mounted) return;
      await task();
    } catch (e) {
      _message('Media operation failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _suggestion => _correct >= 0 && _correct < _options.length
      ? _options[_correct].text.trim() : '';

  Future<void> _pickImage() => _mediaTask(() async {
    final assets = await SharedVisualLibrary().load();
    if (!mounted) return;
    final selected = await pickSharedVisual(context, assets: assets, meaning: _suggestion);
    if (selected != null && mounted) setState(() => _image.text = selected.url);
  });

  Future<void> _pickAudio() => _mediaTask(() async {
    final code = await _mediaContext();
    final store = Supabase.instance.client.storage.from(LessonVocabularyService.draftBucket);
    final assets = <_AudioAsset>[];
    const limit = 100;
    for (var offset = 0; ; offset += limit) {
      final page = await store.list(path: 'audio/$code', searchOptions: SearchOptions(
        limit: limit, offset: offset, sortBy: SortBy(column: 'name', order: 'asc')));
      for (final file in page) {
        if (file.id != null && file.name.startsWith(code + '_') &&
            file.name.toLowerCase().endsWith('.mp3')) {
          assets.add(_AudioAsset(file.name, store.getPublicUrl('audio/$code/${file.name}')));
        }
      }
      if (page.length < limit) break;
    }
    if (!mounted) return;
    final selected = await showDialog<_AudioAsset>(context: context, builder: (_) =>
      _AudioPicker(assets: assets, language: widget.languageName, suggestion: _suggestion));
    if (selected != null && mounted) setState(() => _audio.text = selected.url);
  });

  Future<void> _upload(bool audio) => _mediaTask(() async {
    final code = await _mediaContext();
    if (!mounted) return;
    final approved = await showDialog<bool>(context: context, builder: (ctx) =>
      AlertDialog(
        title: Text(audio ? 'Upload shared pronunciation' : 'Upload shared image'),
        content: Text(audio
          ? 'Use an MP3 named ${code}_term_english_meaning.mp3. Confirm that the recording is in ${widget.languageName}. Existing files are never overwritten.'
          : 'Use a lowercase concept name such as drum.png. The image will be available to other languages. Existing files are never overwritten.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Choose file')),
        ],
      ));
    if (approved != true || !mounted) return;
    final files = await FilePicker.pickFiles(type: FileType.custom,
      allowedExtensions: audio ? const ['mp3'] : const ['png', 'jpg', 'jpeg', 'webp']);
    if (files.isEmpty || !mounted) return;
    final file = files.first;
    final name = file.name.toLowerCase();
    String? slug;
    if (audio) {
      if (!RegExp(r'^[a-z0-9]+_[a-z0-9]+_[a-z0-9]+(?:_[a-z0-9]+)*[.]mp3$').hasMatch(name)
          || !name.startsWith(code + '_')) {
        throw const FormatException('Use the correct language_term_meaning MP3 filename.');
      }
      slug = name.substring(0, name.length - 4);
    }
    final size = file.lengthSync() ?? await file.length();
    if (size != null && size > (audio ? 10 : 5) * 1024 * 1024) {
      throw const FormatException('File exceeds the shared library size limit.');
    }
    final url = await LessonVocabularyService().uploadSharedAsset(
      filename: name, bytes: await file.readAsBytes(), audio: audio, fileSlug: slug);
    if (!mounted) return;
    setState(() => (audio ? _audio : _image).text = url);
    _message('Uploaded to shared library. Save changes to attach it to this question.');
  });

  List<dynamic>? get _parts => _data['sentenceParts'] is List ? _data['sentenceParts'] as List : null;
  List<dynamic>? get _bank => _data['wordBank'] is List ? _data['wordBank'] as List : null;
  Map<dynamic, dynamic>? get _answers => _data['correctAnswers'] is Map ? _data['correctAnswers'] as Map : null;
  List<dynamic>? get _pairs => _data['pairs'] is List ? _data['pairs'] as List : null;

  Map<String, String> get _words => {
    for (final item in (_bank ?? const []).whereType<Map>())
      if (item['id'] != null) item['id'].toString(): item['text']?.toString() ?? '',
  };

  Widget _field(TextEditingController controller, String label, {int lines = 1, bool number = false,
    String? Function(String?)? validator, ValueChanged<String>? onChanged, bool readOnly = false}) =>
    TextFormField(controller: controller, enabled: !_busy, readOnly: readOnly, maxLines: lines,
      keyboardType: number ? TextInputType.number : TextInputType.text,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
      validator: validator, onChanged: onChanged);

  Widget _structuredField(String label, String initial, ValueChanged<String> change, Key key) =>
    Padding(padding: const EdgeInsets.only(bottom: 8), child: TextFormField(
      key: key, initialValue: initial, enabled: !_busy,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
      onChanged: change));

  Widget _structured() {
    final parts = _parts, bank = _bank, answers = _answers, pairs = _pairs;
    if (_fill && parts != null && bank != null && answers != null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Sentence and word bank • existing blank IDs are preserved'),
        const SizedBox(height: 8),
        for (var i = 0; i < parts.length; i++)
          if (parts[i] != null)
            _structuredField('Sentence segment ${i + 1}', parts[i].toString(),
              (v) => parts[i] = v, ValueKey('part$i'))
          else
            Padding(padding: const EdgeInsets.only(bottom: 8), child: DropdownButtonFormField<String>(
              key: ValueKey('blank$i'),
              isExpanded: true,
              value: _words.containsKey(answers[i.toString()]?.toString())
                ? answers[i.toString()].toString() : null,
              decoration: InputDecoration(labelText: 'Blank ${i + 1} answer', border: const OutlineInputBorder()),
              items: _words.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value))).toList(),
              onChanged: _busy ? null : (v) => setState(() => answers[i.toString()] = v))),
        for (var i = 0; i < bank.length; i++)
          if (bank[i] is Map)
            _structuredField('Word bank ${i + 1}', (bank[i] as Map)['text']?.toString() ?? '',
              (v) => setState(() => (bank[i] as Map)['text'] = v), ValueKey('word$i')),
      ]);
    }
    if (_match && pairs != null) {
      final matches = _data['correctMatches'];
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Matching pairs • edit the existing labels and answer mapping'),
        const SizedBox(height: 8),
        for (var i = 0; i < pairs.length; i++)
          if (pairs[i] is Map) ...[
            _structuredField('Left ${i + 1}', (pairs[i] as Map)['left']?.toString() ?? '',
              (v) => (pairs[i] as Map)['left'] = v, ValueKey('left$i')),
            _structuredField('Right ${i + 1}', (pairs[i] as Map)['right']?.toString() ?? '',
              (v) => setState(() => (pairs[i] as Map)['right'] = v), ValueKey('right$i')),
          ],
        if (matches is List)
          for (var i = 0; i < matches.length; i++)
            if (matches[i] is Map)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: DropdownButtonFormField<int>(
                key: ValueKey('match$i'), isExpanded: true,
                value: (matches[i] as Map)['rightIndex'] is int &&
                  ((matches[i] as Map)['rightIndex'] as int) >= 0 &&
                  ((matches[i] as Map)['rightIndex'] as int) < pairs.length
                    ? (matches[i] as Map)['rightIndex'] as int : null,
                decoration: InputDecoration(labelText: 'Answer for left ${(int.tryParse((matches[i] as Map)['leftIndex'].toString()) ?? i) + 1}',
                  border: const OutlineInputBorder()),
                items: List.generate(pairs.length, (j) => DropdownMenuItem(value: j,
                  child: Text(pairs[j] is Map ? (pairs[j] as Map)['right']?.toString() ?? '' : 'Right ${j + 1}'))),
                onChanged: _busy ? null : (v) => setState(() => (matches[i] as Map)['rightIndex'] = v))),
      ]);
    }
    return const Text('Existing structured answer data is not editable here because its format is incomplete. Other fields are preserved.');
  }

  LanguageQuestion? _buildQuestion() {
    if (!(_form.currentState?.validate() ?? false)) return null;
    final options = (_choice || _textAnswer) ? List<String>.generate(_options.length, (i) {
      final text = _options[i].text.trim();
      return i < q.options.length && text == q.options[i].trim() ? q.options[i] : text;
    }) : q.options;
    if (_choice && (_correct < 0 || _correct >= options.length || options.length < 2 || options.any((o) => o.trim().isEmpty))) {
      _message('Complete the options and select the correct answer.'); return null;
    }
    if (_textAnswer && options.every((o) => o.trim().isEmpty)) {
      _message('Enter the accepted answer.'); return null;
    }
    if (_fill && _parts != null && _bank != null && _answers != null) {
      for (var i = 0; i < _parts!.length; i++) {
        if (_parts![i] == null && (_words[_answers![i.toString()]?.toString()]?.trim().isNotEmpty != true)) {
          _message('Select a valid word for every blank.'); return null;
        }
      }
    }
    if (_match && _pairs != null && _pairs!.whereType<Map>().any((p) =>
      (p['left']?.toString().trim().isEmpty ?? true) || (p['right']?.toString().trim().isEmpty ?? true))) {
      _message('Complete both labels of every matching pair.'); return null;
    }
    final image = _image.text.trim(), audio = _audio.text.trim();
    final audioChanged = audio != _originalAudio.trim();
    if (image != (q.imageUrl ?? '').trim() && image.isNotEmpty && !_link(image)) {
      _message('Image URL must be HTTPS.'); return null;
    }
    if (audioChanged && audio.isNotEmpty && !_link(audio)) {
      _message('Audio URL must be HTTPS.'); return null;
    }
    if (q.type == QuestionType.audioGuess.name && audio.isEmpty) {
      _message('Audio Guess requires an audio recording.'); return null;
    }
    if (_match && _pairs != null && _data['correctMatches'] is List &&
        jsonEncode(_data) != jsonEncode(q.typeData ?? {})) {
      final matches = (_data['correctMatches'] as List).whereType<Map>().toList();
      final left = matches.map((m) => int.tryParse(m['leftIndex'].toString())).toSet();
      final right = matches.map((m) => int.tryParse(m['rightIndex'].toString())).toSet();
      final count = _pairs!.length;
      if (matches.length != count || left.length != count || right.length != count ||
          [...left, ...right].any((i) => i == null || i < 0 || i >= count)) {
        _message('Assign a different valid right answer to every left item.'); return null;
      }
    }
    final data = Map<String, dynamic>.from(_data);
    if (audioChanged) {
      for (final key in ['audio_url', 'trim_start', 'trim_end']) { data.remove(key); }
      if (audio.isNotEmpty && q.type == QuestionType.audioGuess.name) data['audio_url'] = audio;
    }
    return LanguageQuestion(id: q.id, languageTypeId: q.languageTypeId, themeId: q.themeId,
      type: q.type, question: _question.text.trim() == q.question.trim() ? q.question : _question.text.trim(), options: options,
      correctAnswerIndex: _choice ? _correct : q.correctAnswerIndex,
      explanation: _hint.text.trim() == (q.explanation ?? '').trim() ? q.explanation : _hint.text.trim(),
      points: int.parse(_points.text), position: int.parse(_position.text),
      imageUrl: image == (q.imageUrl ?? '').trim() ? q.imageUrl : image.isEmpty ? null : image,
      audioUrl: !audioChanged ? q.audioUrl : audio.isEmpty ? null : audio,
      trimStart: audioChanged ? null : q.trimStart, trimEnd: audioChanged ? null : q.trimEnd,
      createdAt: q.createdAt, typeData: data.isEmpty && q.typeData == null ? null : data);
  }

  Future<void> _save() async {
    if (_busy || _audioBusy) return;
    final edited = _buildQuestion();
    if (edited == null) return;
    setState(() { _busy = true; _notice = null; });
    try {
      await _stop();
      final audio = _audio.text.trim();
      if (audio != _originalAudio.trim() && audio.startsWith(_sharedPrefix)) {
        final code = await _mediaContext();
        if (!audio.startsWith('${_sharedPrefix}audio/$code/')) {
          throw StateError('Select shared audio from the same language.');
        }
      }
      await widget.onSave(edited);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _message('Could not save: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _preview() async {
    if (_busy || _audioBusy) return;
    final edited = _buildQuestion();
    if (edited == null) return;
    setState(() => _busy = true);
    try {
      await _stop();
      if (!mounted) return;
      final data = edited.toSupabase();
      if (_audio.text.trim().isNotEmpty) data['audio_url'] = _audio.text.trim();
      await Navigator.push(context, MaterialPageRoute(builder: (_) =>
        PreviewQuestionScreen(questionData: data, questionIndex: edited.position)));
    } catch (_) {
      _message('Could not open preview.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _dirty => _question.text != q.question || _hint.text != (q.explanation ?? '') ||
      _position.text != q.position.toString() || _points.text != q.points.toString() ||
      _image.text != (q.imageUrl ?? '') || _audio.text != _originalAudio ||
      _correct != q.correctAnswerIndex ||
      jsonEncode(_options.map((c) => c.text).toList()) != jsonEncode(q.options) ||
      jsonEncode(_data) != jsonEncode(q.typeData ?? {});

  Future<void> _cancel() async {
    if (_busy || _audioBusy) return;
    if (_dirty) {
      final discard = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Discard unsaved changes?'),
        content: const Text('The question will not change. Any newly uploaded shared files remain available in the library.'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep editing')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Discard'))],
      ));
      if (discard != true) return;
    }
    if (mounted) Navigator.pop(context, false);
  }

  Widget _media() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Row(children: [
      if (_link(_image.text))
        ClipRRect(borderRadius: BorderRadius.circular(8), child: CachedNetworkImage(
          imageUrl: _image.text.trim(), width: 64, height: 64, fit: BoxFit.contain,
          errorWidget: (_, __, ___) => const Icon(Icons.broken_image_outlined)))
      else const SizedBox(width: 64, height: 48, child: Icon(Icons.image_outlined)),
      const SizedBox(width: 10),
      Expanded(child: Text(_link(_image.text) ? 'Image linked' : 'Image not linked · optional')),
    ]),
    const SizedBox(height: 8),
    _field(_image, 'Image URL (optional)', onChanged: (_) => setState(() {})),
    const SizedBox(height: 8),
    Wrap(spacing: 8, runSpacing: 6, children: [
      OutlinedButton.icon(onPressed: _busy || _audioBusy ? null : _pickImage,
        icon: const Icon(Icons.collections_outlined), label: const Text('Find / reuse shared image')),
      TextButton.icon(onPressed: _busy || _audioBusy ? null : () => _upload(false),
        icon: const Icon(Icons.upload_file), label: const Text('Upload shared image')),
      if (_image.text.isNotEmpty) TextButton(onPressed: _busy || _audioBusy ? null : () => setState(_image.clear),
        child: const Text('Unlink')),
    ]),
    const Divider(height: 28),
    Row(children: [
      IconButton(onPressed: _busy || _audioBusy || !_link(_audio.text) ? null : _listen,
        tooltip: _playing ? 'Stop audio' : 'Listen to full recording',
        icon: Icon(_playing ? Icons.stop_circle_outlined : Icons.play_circle_outline)),
      Expanded(child: Text(_link(_audio.text) ? 'Audio linked · ${widget.languageName}' : 'No linked audio · ${widget.languageName}')),
    ]),
    _field(_audio, 'Audio URL (MP3)', readOnly: _playing || _audioBusy, onChanged: (_) { setState(() {}); }),
    const SizedBox(height: 8),
    Wrap(spacing: 8, runSpacing: 6, children: [
      OutlinedButton.icon(onPressed: _busy || _audioBusy ? null : _pickAudio,
        icon: const Icon(Icons.library_music_outlined), label: const Text('Find / reuse audio')),
      TextButton.icon(onPressed: _busy || _audioBusy ? null : () => _upload(true),
        icon: const Icon(Icons.upload_file), label: const Text('Upload target-language MP3')),
      if (_audio.text.isNotEmpty) TextButton(onPressed: _busy || _audioBusy ? null : () => _mediaTask(() async {
        if (mounted) setState(_audio.clear);
      }), child: const Text('Unlink')),
    ]),
    if (_audio.text.trim() != _originalAudio.trim())
      const Text('A replacement recording resets the old trim range. The original file is not deleted.'),
  ]);

  @override
  Widget build(BuildContext context) {
    final typeLabel = QuestionType.values.where((t) => t.name == q.type)
      .map((t) => t.displayName).firstOrNull ?? q.type;
    final colors = Theme.of(context).colorScheme;
    return PopScope(canPop: false, child: AlertDialog(
      title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Edit question'),
        Text('${widget.languageName} • ${widget.themeName}', style: Theme.of(context).textTheme.bodySmall),
      ]),
      content: SizedBox(width: 720, height: MediaQuery.sizeOf(context).height * 0.64,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_busy) const LinearProgressIndicator(),
          if (_notice != null) Padding(padding: const EdgeInsets.only(bottom: 8),
            child: Text(_notice!, style: TextStyle(color: colors.primary))),
          Expanded(child: Form(key: _form, child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 8, bottom: 12, right: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(typeLabel, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              _field(_question, 'Question', lines: 3, validator: (v) =>
                v == null || v.trim().isEmpty ? 'Question required' : null),
              const SizedBox(height: 12),
              if (_choice || _textAnswer) ...[
                Text(_choice ? 'Options · select the correct answer' : 'Accepted answer(s)'),
                const SizedBox(height: 8),
                for (var i = 0; i < _options.length; i++)
                  Padding(padding: const EdgeInsets.only(bottom: 8), child: Row(children: [
                    if (_choice) Radio<int>(value: i, groupValue: _correct,
                      onChanged: _busy ? null : (v) { if (v != null) setState(() => _correct = v); }),
                    Expanded(child: _field(_options[i], 'Answer ${i + 1}')),
                  ])),
              ] else if (_fill || _match) _structured(),
              _field(_hint, 'Hint / explanation', lines: 2),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: _field(_position, 'Position', number: true, validator: (v) =>
                  (int.tryParse(v ?? '') ?? 0) < 1 ? 'At least 1' : null)),
                const SizedBox(width: 12),
                Expanded(child: _field(_points, 'Points', number: true, validator: (v) =>
                  int.tryParse(v ?? '') == null || int.parse(v!) < 0 ? 'Enter valid points' : null)),
              ]),
              const Divider(height: 32),
              Text('Media', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              _media(),
            ]),
          ))),
        ])),
      actions: [
        OutlinedButton.icon(onPressed: _busy || _audioBusy ? null : _preview,
          icon: const Icon(Icons.visibility_outlined), label: const Text('Preview')),
        TextButton(onPressed: _busy || _audioBusy ? null : _cancel, child: const Text('Cancel')),
        FilledButton(onPressed: _busy || _audioBusy ? null : _save,
          child: Text(widget.saveAndNext ? 'Save & next' : 'Save changes')),
      ],
    ));
  }
}

class _AudioAsset {
  final String name, url;
  const _AudioAsset(this.name, this.url);
}

class _AudioPicker extends StatefulWidget {
  final List<_AudioAsset> assets;
  final String language, suggestion;
  const _AudioPicker({required this.assets, required this.language, required this.suggestion});
  @override
  State<_AudioPicker> createState() => _AudioPickerState();
}

class _AudioPickerState extends State<_AudioPicker> {
  String _search = '';
  _AudioAsset? _selected;
  AudioPlayer? _player;
  StreamSubscription<void>? _done;
  String? _playing, _error;
  bool _busy = false;

  @override
  void dispose() {
    _done?.cancel();
    _player?.dispose();
    super.dispose();
  }

  Future<void> _play(_AudioAsset asset) async {
    if (_busy) return;
    final wasPlaying = _playing == asset.url;
    setState(() { _busy = true; _error = null; });
    try {
      final player = _player ??= AudioPlayer();
      _done ??= player.onPlayerComplete.listen((_) {
        if (mounted) setState(() => _playing = null);
      });
      await player.stop();
      if (!mounted) return;
      setState(() => _playing = wasPlaying ? null : asset.url);
      if (!wasPlaying) await player.play(UrlSource(asset.url));
    } catch (_) {
      if (mounted) setState(() { _playing = null; _error = 'Playback failed. Try again.'; });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _close([_AudioAsset? asset]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try { await _player?.stop(); } catch (_) {}
    if (mounted) Navigator.pop(context, asset);
  }

  String _key(String value) => value.toLowerCase().replaceAll('_', ' ').trim();

  @override
  Widget build(BuildContext context) {
    final query = _key(_search), hint = _key(widget.suggestion);
    final shown = widget.assets.where((a) => _key(a.name).contains(query)).toList();
    shown.sort((a,b) {
      final score = (hint.isNotEmpty && _key(b.name).contains(hint) ? 1 : 0) -
          (hint.isNotEmpty && _key(a.name).contains(hint) ? 1 : 0);
      return score == 0 ? a.name.compareTo(b.name) : score;
    });
    return AlertDialog(
      title: Text('Shared audio • ${widget.language}'),
      content: SizedBox(width: 560, height: 380, child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Search by term or meaning. Listen and verify the pronunciation before attaching.'),
          const SizedBox(height: 8),
          TextField(onChanged: (v) => setState(() => _search = v),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search),
              labelText: 'Search recordings', border: OutlineInputBorder())),
          if (_error != null) Text(_error!),
          const SizedBox(height: 8),
          Text('${shown.length} of ${widget.assets.length} recordings'),
          Expanded(child: shown.isEmpty ? const Center(child: Text('No matching recordings.'))
            : ListView.builder(itemCount: shown.length, itemBuilder: (_, i) {
              final asset = shown[i];
              return ListTile(
                leading: IconButton(onPressed: _busy ? null : () => _play(asset),
                  tooltip: _playing == asset.url ? 'Stop' : 'Listen',
                  icon: Icon(_playing == asset.url ? Icons.stop_circle_outlined : Icons.play_circle_outline)),
                title: Text(asset.name),
                trailing: Icon(_selected == asset ? Icons.check_circle : Icons.radio_button_unchecked),
                onTap: _busy ? null : () => setState(() => _selected = asset));
            })),
        ],
      )),
      actions: [
        TextButton(onPressed: _busy ? null : () => _close(), child: const Text('Cancel')),
        FilledButton(onPressed: _busy || _selected == null ? null : () => _close(_selected),
          child: const Text('Use recording')),
      ],
    );
  }
}
