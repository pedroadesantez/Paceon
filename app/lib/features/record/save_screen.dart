import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/sport.dart';
import '../../core/theme.dart';
import '../../core/widgets/route_view.dart';
import '../../core/widgets/ui.dart';
import '../activities/activity.dart';
import 'engine/geo.dart';
import 'engine/track.dart';
import 'photo_intake.dart';

class VisibilityPicker extends StatelessWidget {
  const VisibilityPicker({super.key, required this.value, required this.onChanged});
  final ActivityVisibility value;
  final ValueChanged<ActivityVisibility> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Who can see it', style: context.text.titleSmall),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: [
          for (final v in ActivityVisibility.values)
            ChoiceChip(label: Text(v.label), selected: v == value, onSelected: (_) => onChanged(v)),
        ],
      ),
      const SizedBox(height: 6),
      Text(value.help, style: context.text.bodySmall),
    ],
  );
}

/// Last step of a recording. Going back returns to it, paused.
class SaveScreen extends ConsumerStatefulWidget {
  const SaveScreen({super.key});
  @override
  ConsumerState<SaveScreen> createState() => _SaveState();
}

class _SaveState extends ConsumerState<SaveScreen> {
  late final _r = ref.read(recorderProvider);
  late final _summary = TrackSummary.of(_r.engine.points);
  // Whole seconds, as uploaded, so the pace reads the same afterwards.
  late final int _activeMs = _r.engine.activeMsStored ~/ 1000 * 1000;
  late Sport _sport = _r.engine.sport;
  late final _title = TextEditingController(
    text: defaultTitle(
      _sport,
      DateTime.fromMillisecondsSinceEpoch(_r.engine.startedMs ?? DateTime.now().millisecondsSinceEpoch),
    ),
  );
  final _description = TextEditingController();
  late ActivityVisibility _visibility = ActivityVisibility.parse(ref.read(meProvider).value?.defaultVisibility);
  late final _photos = [for (final p in _r.photos) File(p.file)];
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  /// Keeps the recording's photos in step with the picker, so going back or a crash loses none.
  Future<void> _photosChanged() async {
    setState(() {});
    final shown = {for (final f in _photos) f.path}, stored = {for (final p in _r.photos) p.file};
    await attempt(context, () async {
      for (final p in _r.photos) {
        if (!shown.contains(p.file)) await _r.removePhoto(p);
      }
      for (final path in shown.difference(stored)) {
        await _r.addPhoto(path);
      }
    });
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    await _r.save(
      title: _title.text.trim(),
      description: _description.text.trim(),
      visibility: _visibility.name,
      sport: _sport,
    );
    ref.read(activityRevision.notifier).bump();
    unawaited(ref.read(syncProvider.notifier).syncNow());
    if (mounted) {
      showMessage(context, 'Saved on this phone. It uploads when you are online.');
      context.go('/home');
    }
  }

  Future<void> _discard() async {
    if (!await confirm(
      context,
      title: 'Discard this activity?',
      body: 'The route and times will be deleted. This cannot be undone.',
      action: 'Discard',
    )) {
      return;
    }
    await _r.discard();
    if (mounted) context.go('/home');
  }

  @override
  Widget build(BuildContext context) {
    final units = ref.watch(unitsProvider);
    final speed = _activeMs < 1000 ? 0.0 : _summary.distance / (_activeMs / 1000), effort = units.effort(_sport, speed);
    final segments = <int, List<LatLngPoint>>{};
    for (final q in _r.engine.points) {
      segments.putIfAbsent(q.segment, () => []).add((lat: q.lat, lng: q.lng));
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (done, _) => done ? null : context.pushReplacement('/record'),
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back to recording',
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => context.pushReplacement('/record'),
          ),
          title: const Text('Save activity'),
          actions: [
            TextButton(
              onPressed: _discard,
              style: TextButton.styleFrom(foregroundColor: context.colors.danger),
              child: const Text('Discard'),
            ),
          ],
        ),
        body: SafeArea(
          child: Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: RoutePreview(
                    polylines: [
                      for (final s in segments.values)
                        if (s.length > 1) encodePolyline(s),
                    ],
                    color: context.colors.sport(_sport),
                    height: 180,
                    empty: _r.engine.points.isEmpty
                        ? 'No route: GPS never got a precise position. Next time, wait outdoors for "GPS good" before you start.'
                        : 'You did not move far enough to draw a route.',
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Stat('Distance', units.distance(_summary.distance), unit: units.distanceLabel, size: 32),
                    ),
                    Expanded(child: Stat('Time', formatDuration(_activeMs / 1000), size: 32)),
                    Expanded(child: Stat(effort.label, effort.value, unit: effort.unit, size: 32)),
                  ],
                ),
                if (_summary.distance < 100) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Less than 100 m of GPS distance was recorded, so this will not count in rankings or challenges.',
                    style: context.text.bodySmall,
                  ),
                ],
                const SizedBox(height: 24),
                TextFormField(
                  controller: _title,
                  maxLength: 100,
                  textCapitalization: TextCapitalization.sentences,
                  validator: (v) => (v ?? '').trim().isEmpty ? 'Give it a title' : null,
                  decoration: const InputDecoration(labelText: 'Title'),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _description,
                  maxLength: 2000,
                  minLines: 2,
                  maxLines: 6,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(labelText: 'How did it go?', alignLabelWithHint: true),
                ),
                const SizedBox(height: 16),
                Text('Sport', style: context.text.titleSmall),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final s in Sport.values)
                      ChoiceChip(
                        label: Text(s.label),
                        selected: s == _sport,
                        onSelected: (_) => setState(() => _sport = s),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                VisibilityPicker(value: _visibility, onChanged: (v) => setState(() => _visibility = v)),
                const SizedBox(height: 20),
                PhotoPicker(files: _photos, onChanged: _photosChanged),
                if (_r.photos.any((p) => p.place != null)) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Photos you took on the way are pinned on the map for whoever can see this activity. '
                    'Pins near the hidden start and end of your route are shown only to you.',
                    style: context.text.bodySmall,
                  ),
                ],
                const SizedBox(height: 28),
                ActionButton('Save activity', onPressed: _save),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PhotoPicker extends StatelessWidget {
  const PhotoPicker({super.key, required this.files, required this.onChanged, this.limit = 8});
  final List<File> files;
  final VoidCallback onChanged;
  final int limit;

  Future<void> _add(BuildContext context) => attempt(context, () async {
    final r = await pickPhotos(limit: limit - files.length, newId: const Uuid().v4);
    files.addAll(r.files);
    onChanged();
    if (r.skipped > 0 && context.mounted) showMessage(context, '${r.skipped} skipped. Use JPEG or PNG photos.');
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Photos', style: context.text.titleSmall),
      const SizedBox(height: 8),
      SizedBox(
        height: 88,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final f in files)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.file(f, width: 88, height: 88, fit: BoxFit.cover, cacheWidth: 264),
                    ),
                    Positioned(
                      right: 0,
                      top: 0,
                      child: IconButton.filled(
                        tooltip: 'Remove photo',
                        iconSize: 16,
                        style: IconButton.styleFrom(
                          backgroundColor: context.colors.ground,
                          foregroundColor: context.colors.ink,
                        ),
                        onPressed: () {
                          files.remove(f);
                          f.deleteSync();
                          onChanged();
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ),
                  ],
                ),
              ),
            if (files.length < limit)
              Semantics(
                button: true,
                label: 'Add photos',
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _add(context),
                  child: Container(
                    width: 88,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: context.colors.line),
                    ),
                    child: Icon(Icons.add_photo_alternate_outlined, color: context.colors.muted),
                  ),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 6),
      Text('Location and camera details are removed from every photo file.', style: context.text.bodySmall),
    ],
  );
}
