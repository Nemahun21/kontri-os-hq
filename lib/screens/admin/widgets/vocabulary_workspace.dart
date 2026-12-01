import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:kohntri_os_hq/models/lesson_vocab.dart';

const workspaceStages = ['easy', 'medium', 'hard'];
String workspaceStage(String? value) => switch (value) {
  'easy' => 'Beginner', 'medium' => 'Intermediate', 'hard' => 'Advanced', _ => 'Unassigned',
};
String workspaceObjective(String? value) => switch (value) {
  'easy' => 'Recognize • connect a word with its meaning.',
  'medium' => 'Apply • use language in familiar situations.',
  'hard' => 'Understand • explore cultural meaning and context.',
  _ => 'Choose a stage based on the learning objective.',
};
bool workspaceHasLink(String? value) {
  final uri = Uri.tryParse(value?.trim() ?? '');
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}
String workspaceStatus(LessonVocabulary row) => row.status == 'draft'
    ? 'draft' : row.status == 'pending_approval' ? 'pending_approval' : 'published';
String workspaceStatusLabel(LessonVocabulary row) => switch (workspaceStatus(row)) {
  'draft' => 'Draft', 'pending_approval' => 'Pending approval', _ => 'Published',
};

class VocabularyReadiness {
  final int total, classified, images, audio, drafts, pending;
  const VocabularyReadiness(this.total,this.classified,this.images,this.audio,this.drafts,this.pending);
  factory VocabularyReadiness.fromRows(List<LessonVocabulary> rows) => VocabularyReadiness(
    rows.length,
    rows.where((r) => workspaceStages.contains(r.difficulty)).length,
    rows.where((r) => workspaceHasLink(r.imageUrl)).length,
    rows.where((r) => workspaceHasLink(r.audioUrl)).length,
    rows.where((r) => workspaceStatus(r) == 'draft').length,
    rows.where((r) => workspaceStatus(r) == 'pending_approval').length,
  );
}
List<LessonVocabulary> filterVocabularyWorkspace(List<LessonVocabulary> rows, {
  String search = '', String stage = 'all', String status = 'all', String media = 'all',
}) {
  final needle = search.trim().toLowerCase();
  return rows.where((r) {
    final text = [r.term,r.definition,r.pronunciation,r.example,r.fileSlug].whereType<String>().join(' ').toLowerCase();
    if (!text.contains(needle)) return false;
    if (stage == 'unassigned' && workspaceStages.contains(r.difficulty)) return false;
    if (stage != 'all' && stage != 'unassigned' && r.difficulty != stage) return false;
    if (status != 'all' && workspaceStatus(r) != status) return false;
    if (media == 'missing_audio' && workspaceHasLink(r.audioUrl)) return false;
    if (media == 'missing_image' && workspaceHasLink(r.imageUrl)) return false;
    if (media == 'both_linked' && !(workspaceHasLink(r.audioUrl) && workspaceHasLink(r.imageUrl))) return false;
    return true;
  }).toList(growable: false);
}

/// Presentation-only workspace. All writes remain in the caller's existing RPC services.
class VocabularyWorkspace extends StatefulWidget {
  final List<LessonVocabulary> items;
  final bool canPublish;
  final VoidCallback onAdd,onImport,onSubmit,onPublish;
  final VoidCallback? onMatchImages;
  final ValueChanged<LessonVocabulary> onEdit,onDiscard;
  const VocabularyWorkspace({super.key,required this.items,required this.canPublish,
    required this.onAdd,required this.onImport,required this.onSubmit,required this.onPublish,
    required this.onEdit,required this.onDiscard,this.onMatchImages});
  @override
  State<VocabularyWorkspace> createState()=>_VocabularyWorkspaceState();
}
class _VocabularyWorkspaceState extends State<VocabularyWorkspace> {
  String _search = '', _stage = 'all', _status = 'all', _media = 'all';
  final _searchController = TextEditingController();
  AudioPlayer? _rowPlayer;
  StreamSubscription<void>? _rowCompletion;
  String? _activeAudio;
  bool _audioBusy = false;
  final Set<String> _failedAudio = <String>{};

  @override
  void dispose() {
    _searchController.dispose();
    _rowCompletion?.cancel();
    _rowPlayer?.dispose();
    super.dispose();
  }

  Color _green(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFFA7D9B9)
          : const Color(0xFF287649);

  Future<void> _toggleRowAudio(String url) async {
    if (_audioBusy) return;
    final wasActive = _activeAudio == url;
    setState(() => _audioBusy = true);
    try {
      final player = _rowPlayer ??= AudioPlayer();
      _rowCompletion ??= player.onPlayerComplete.listen((_) {
        if (mounted) setState(() => _activeAudio = null);
      });
      await player.stop();
      if (!mounted) return;
      setState(() {
        _activeAudio = wasActive ? null : url;
        _failedAudio.remove(url);
      });
      if (!wasActive) await player.play(UrlSource(url));
    } catch (_) {
      if (mounted) {
        setState(() {
          _activeAudio = null;
          _failedAudio.add(url);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not play audio. Tap to retry.')),
        );
      }
    } finally {
      if (mounted) setState(() => _audioBusy = false);
    }
  }

  // Stop inline playback before opening the separate learner preview/editor.
  Future<void> _afterAudioStops(VoidCallback action) async {
    if (_audioBusy) return;
    if (_activeAudio == null) {
      action();
      return;
    }
    setState(() => _audioBusy = true);
    try {
      await _rowPlayer?.stop();
      if (!mounted) return;
      setState(() => _activeAudio = null);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not stop audio. Please retry.')),
        );
      }
      return;
    } finally {
      if (mounted) setState(() => _audioBusy = false);
    }
    if (mounted) action();
  }

  void _preview(LessonVocabulary row) {
    _afterAudioStops(() => showVocabularyPreview(context, row));
  }

  Widget _imageCell(LessonVocabulary row) {
    final colors = Theme.of(context).colorScheme;
    if (!workspaceHasLink(row.imageUrl)) {
      return Tooltip(
        message: 'No image',
        child: SizedBox(width: 48, height: 48,
          child: Icon(Icons.image_not_supported_outlined,
            color: colors.onSurfaceVariant)),
      );
    }
    return Tooltip(
      message: 'Image linked • open learner preview',
      child: Material(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _audioBusy ? null : () => _preview(row),
          child: SizedBox(width: 48, height: 48,
            child: CachedNetworkImage(
              imageUrl: row.imageUrl!.trim(),
              fit: BoxFit.cover,
              placeholder: (_, __) => const Center(
                child: SizedBox(width: 18, height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))),
              errorWidget: (_, __, ___) => Tooltip(
                message: 'Image unavailable • open preview to inspect',
                child: Icon(Icons.broken_image_outlined, color: colors.error)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _audioCell(LessonVocabulary row) {
    final colors = Theme.of(context).colorScheme;
    if (!workspaceHasLink(row.audioUrl)) {
      return Tooltip(
        message: 'No audio',
        child: SizedBox(width: 48, height: 48,
          child: Icon(Icons.remove_circle_outline, color: colors.onSurfaceVariant)),
      );
    }
    final url = row.audioUrl!.trim();
    final active = _activeAudio == url;
    final failed = _failedAudio.contains(url);
    return IconButton(
      tooltip: active ? 'Stop audio' : failed
          ? 'Audio unavailable • retry playback' : 'Audio linked • play',
      onPressed: _audioBusy ? null : () => _toggleRowAudio(url),
      icon: Icon(active ? Icons.stop_circle_outlined : failed
          ? Icons.error_outline : Icons.check_circle,
        color: failed ? colors.error : _green(context)),
    );
  }

  Widget _statusChip(LessonVocabulary row) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = workspaceStatus(row);
    final color = status == 'published' ? _green(context)
        : status == 'pending_approval'
          ? (theme.brightness == Brightness.dark
              ? const Color(0xFFFFCA80) : const Color(0xFF925000))
          : colors.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        border: Border.all(color: color.withOpacity(0.32)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(workspaceStatusLabel(row),
        maxLines: 2, overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelMedium?.copyWith(color: color)),
    );
  }

  Widget _contentCell(LessonVocabulary row) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min, children: [
        Text(row.term, maxLines: 2, overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 3),
        Text(row.definition, maxLines: 2, overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall),
      ]);
  }

  Widget _stageCell(LessonVocabulary row) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(workspaceStage(row.difficulty),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: _green(context), fontWeight: FontWeight.w600)),
      Text('Position ${row.position}', style: Theme.of(context).textTheme.bodySmall),
    ],
  );

  Widget _actions(LessonVocabulary row, {required bool wide}) {
    final canDiscard = workspaceStatus(row) != 'published';
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (wide) ...[
        IconButton(tooltip: 'Preview',
          onPressed: _audioBusy ? null : () => _preview(row),
          icon: const Icon(Icons.visibility_outlined, size: 20)),
        IconButton(tooltip: 'Edit draft',
          onPressed: _audioBusy ? null : () => _afterAudioStops(() => widget.onEdit(row)),
          icon: const Icon(Icons.edit_outlined, size: 20)),
      ],
      PopupMenuButton<String>(
        tooltip: 'More actions',
        enabled: !_audioBusy,
        onSelected: (action) {
          if (action == 'preview') _preview(row);
          if (action == 'edit') _afterAudioStops(() => widget.onEdit(row));
          if (action == 'discard') _afterAudioStops(() => widget.onDiscard(row));
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'preview', child: Text('Preview')),
          const PopupMenuItem(value: 'edit', child: Text('Edit draft')),
          if (canDiscard)
            const PopupMenuItem(value: 'discard', child: Text('Discard revision')),
        ],
      ),
    ]);
  }

  Widget _wideColumns({required List<Widget> cells}) => Row(children: [
    Expanded(flex: 4, child: cells[0]),
    const SizedBox(width: 12),
    Expanded(flex: 2, child: cells[1]),
    SizedBox(width: 72, child: Center(child: cells[2])),
    SizedBox(width: 72, child: Center(child: cells[3])),
    SizedBox(width: 136, child: Align(alignment: Alignment.centerLeft, child: cells[4])),
    SizedBox(width: 144, child: Align(alignment: Alignment.centerRight, child: cells[5])),
  ]);

  Widget _contentRow(LessonVocabulary row, {required bool wide}) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: wide ? _wideColumns(cells: [
        _contentCell(row), _stageCell(row), _imageCell(row),
        _audioCell(row), _statusChip(row), _actions(row, wide: true),
      ]) : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: _contentCell(row)),
          const SizedBox(width: 8),
          _imageCell(row), _audioCell(row), _actions(row, wide: false),
        ]),
        const SizedBox(height: 7),
        Wrap(spacing: 12, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center,
          children: [_stageCell(row), _statusChip(row)]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = _green(context);
    final r = VocabularyReadiness.fromRows(widget.items);
    final rows = filterVocabularyWorkspace(widget.items,
      search: _search, stage: _stage, status: _status, media: _media);

    Widget metric(String label, int count, int total) => Container(
      constraints: const BoxConstraints(minWidth: 118),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$count / $total', style: theme.textTheme.titleMedium?.copyWith(
          color: accent, fontWeight: FontWeight.bold)),
        Text(label, style: theme.textTheme.bodySmall),
      ]),
    );

    Widget filter(String label, String value, Map<String, String> choices,
        ValueChanged<String> set) => SizedBox(width: 170,
      child: DropdownButtonFormField<String>(value: value, isExpanded: true,
        decoration: InputDecoration(labelText: label,
          border: const OutlineInputBorder(), isDense: true),
        items: choices.entries.map((e) => DropdownMenuItem<String>(
          value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))).toList(),
        onChanged: (v) { if (v != null) setState(() => set(v)); }),
    );

    Widget heading(String text) => Text(text,
      style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600));

    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 820;
      return Stack(children: [
        CustomScrollView(slivers: [
          SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Learning workspace', style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold, color: accent)),
              const SizedBox(height: 4),
              const Text('Test1 • Prepare, preview and review language content.'),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                metric('Classified', r.classified, r.total),
                metric('Image links', r.images, r.total),
                metric('Audio links', r.audio, r.total),
                metric('Drafts', r.drafts, r.total),
                metric('Pending approval', r.pending, r.total),
              ]),
              const SizedBox(height: 8),
              Text('Link counts measure availability, not verified media quality. '
                'Images are optional where not useful. Tap an audio icon to listen.',
                style: theme.textTheme.bodySmall),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton.icon(onPressed: _audioBusy ? null :
                  () => _afterAudioStops(widget.onImport),
                  icon: const Icon(Icons.upload_file), label: const Text('Import CSV / TXT / XLSX')),
                if (widget.onMatchImages != null) OutlinedButton.icon(
                  onPressed: _audioBusy ? null : () => _afterAudioStops(widget.onMatchImages!),
                  icon: const Icon(Icons.collections_outlined), label: const Text('Match shared images')),
                OutlinedButton.icon(onPressed: r.drafts == 0 || _audioBusy ? null :
                  () => _afterAudioStops(widget.onSubmit),
                  icon: const Icon(Icons.fact_check_outlined), label: const Text('Submit drafts')),
                if (widget.canPublish) OutlinedButton.icon(
                  onPressed: r.pending == 0 || r.drafts > 0 || _audioBusy ? null :
                    () => _afterAudioStops(widget.onPublish),
                  icon: const Icon(Icons.publish), label: const Text('Publish on Test1')),
              ]),
              const SizedBox(height: 16),
              TextField(controller: _searchController,
                onChanged: (v) => setState(() => _search = v),
                decoration: InputDecoration(
                  labelText: 'Search words, meanings, examples or slugs',
                  prefixIcon: const Icon(Icons.search), border: const OutlineInputBorder(),
                  suffixIcon: _search.isEmpty ? null : IconButton(tooltip: 'Clear search',
                    icon: const Icon(Icons.clear), onPressed: () {
                      _searchController.clear(); setState(() => _search = '');
                    }))),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                filter('Stage', _stage, {'all':'All stages','easy':'Beginner',
                  'medium':'Intermediate','hard':'Advanced','unassigned':'Unassigned'}, (v) => _stage = v),
                filter('Review status', _status, {'all':'All statuses','published':'Published',
                  'draft':'Draft','pending_approval':'Pending approval'}, (v) => _status = v),
              ]),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 6, children: [
                for (final entry in const {'all':'All media','missing_image':'Missing image',
                  'missing_audio':'Missing audio','both_linked':'Both linked'}.entries)
                  ChoiceChip(label: Text(entry.value), selected: _media == entry.key,
                    onSelected: (selected) => setState(() => _media = selected ? entry.key : 'all')),
              ]),
              const SizedBox(height: 12),
              Text('${rows.length} of ${r.total} cards', style: theme.textTheme.titleSmall),
            ]))),
          if (rows.isEmpty) SliverToBoxAdapter(child: Padding(
            padding: const EdgeInsets.all(24), child: Center(child: Text(widget.items.isEmpty
              ? 'No cards yet. Create or import a draft.' : 'No cards match your filters.'))))
          else ...[
            if (wide) SliverToBoxAdapter(child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                decoration: BoxDecoration(color: colors.surfaceContainerHighest,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(10))),
                child: _wideColumns(cells: [heading('Content'), heading('Stage'),
                  heading('Image'), heading('Audio'), heading('Status'), heading('Actions')]),
              ),
            )),
            SliverPadding(padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList(delegate: SliverChildBuilderDelegate((context, i) {
                final row = rows[i];
                return _contentRow(row, wide: wide);
              }, childCount: rows.length))),
          ],
          // Leave space so the floating button never obscures the final row.
          const SliverToBoxAdapter(child: SizedBox(height: 104)),
        ]),
        Positioned(right: 16, bottom: 16,
          child: SafeArea(top: false, left: false, child: FloatingActionButton.extended(
            heroTag: null,
            tooltip: 'New draft',
            onPressed: _audioBusy ? null : () => _afterAudioStops(widget.onAdd),
            icon: const Icon(Icons.add), label: const Text('Add content'),
          )),
        ),
      ]);
    });
  }
}

Future<void> showVocabularyPreview(BuildContext context,LessonVocabulary row,{bool unsaved=false}) =>
  showDialog<void>(context:context,builder:(_)=>_VocabularyPreview(row:row,unsaved:unsaved));
class _VocabularyPreview extends StatefulWidget {
  final LessonVocabulary row;
  final bool unsaved;
  const _VocabularyPreview({required this.row,required this.unsaved});
  @override
  State<_VocabularyPreview> createState()=>_VocabularyPreviewState();
}
class _VocabularyPreviewState extends State<_VocabularyPreview> {
  AudioPlayer? _player;
  StreamSubscription<void>? _completion;
  bool _busy=false,_playing=false,_failed=false;
  Future<void> _toggle() async {
    if(_busy)return;
    setState((){_busy=true;_failed=false;});
    try {
      if(_playing){await _player?.stop();if(mounted)setState(()=>_playing=false);}
      else {
        if(_player==null){
          _player=AudioPlayer();
          _completion=_player!.onPlayerComplete.listen((_){if(mounted)setState(()=>_playing=false);});
        }
        if(mounted)setState(()=>_playing=true);
        await _player!.play(UrlSource(widget.row.audioUrl!.trim()));
      }
    }catch(_){if(mounted)setState((){_playing=false;_failed=true;});}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override
  void dispose(){_completion?.cancel();_player?.dispose();super.dispose();}
  @override
  Widget build(BuildContext context){
    final row=widget.row;
    final dark=Theme.of(context).brightness==Brightness.dark;
    final surface=dark?const Color(0xFF23362F):const Color(0xFFF6F4ED);
    final ink=dark?const Color(0xFFF0F6F2):const Color(0xFF18372C);
    return AlertDialog(
      title:Text(widget.unsaved?'Unsaved learner preview':'Learner preview'),
      content: SizedBox(width:440,child:SingleChildScrollView(child:Container(
        padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:surface,borderRadius:BorderRadius.circular(16)),
        child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
          Text('${workspaceStage(row.difficulty)} · ${workspaceStatusLabel(row)}',style:TextStyle(color:ink)),
          const SizedBox(height:6),Text(workspaceObjective(row.difficulty),style:TextStyle(color:ink)),
          const SizedBox(height:12),
          if(workspaceHasLink(row.imageUrl)) AspectRatio(aspectRatio:4/3,child:CachedNetworkImage(
            imageUrl:row.imageUrl!.trim(),fit:BoxFit.contain,
            placeholder:(_,__)=>const Center(child:CircularProgressIndicator()),
            errorWidget:(_,__,___)=>const Center(child:Text('Image unavailable'))))
          else Text('No image attached',style:TextStyle(color:ink)),
          const SizedBox(height:12),
          Text(row.term,style:TextStyle(fontSize:24,fontWeight:FontWeight.bold,color:ink)),
          if(row.pronunciation?.trim().isNotEmpty==true) Text(row.pronunciation!,style:TextStyle(fontStyle:FontStyle.italic,color:ink)),
          const SizedBox(height:8),Text(row.definition,style:TextStyle(fontSize:17,color:ink)),
          if(workspaceHasLink(row.audioUrl)) OutlinedButton.icon(onPressed:_busy?null:_toggle,
            icon:Icon(_playing?Icons.stop_circle_outlined:Icons.volume_up_outlined),label:Text(_playing?'Stop audio':'Listen to pronunciation'))
          else Text('Audio not available',style:TextStyle(color:ink)),
          if(_failed) const Text('Could not play audio. Tap to retry.'),
          if(row.example?.trim().isNotEmpty==true)...[const SizedBox(height:12),Text(row.example!,style:TextStyle(color:ink))],
          const SizedBox(height:10),Text('Slug: ${row.fileSlug??"Assigned when saved"}',style:TextStyle(fontSize:12,color:ink)),
        ]),
      ))),
      actions:[TextButton(onPressed:_busy?null:()=>Navigator.pop(context),child:const Text('Close'))],
    );
  }
}
