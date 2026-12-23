import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/providers.dart';
import '../../core/sport.dart';
import '../../core/theme.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/ui.dart';
import '../auth/auth_service.dart';
import '../record/photo_intake.dart';

class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key, this.creating = false});
  final bool creating;
  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileState();
}

class _EditProfileState extends ConsumerState<EditProfileScreen> {
  late final Map<String, dynamic> _old = ref.read(meProvider).value?.profile ?? const {};
  TextEditingController _c(String key) => TextEditingController(text: _old[key] ?? '');
  late final _name = _c('display_name'),
      _username = _c('username'),
      _bio = _c('bio'),
      _location = _c('location'),
      _goal = _c('fitness_goal');
  late final _sports = {for (final s in _old['preferred_sports'] ?? const []) Sport.parse(s)};
  late String? _avatar = _old['avatar_path'];
  File? _newAvatar;
  final _form = GlobalKey<FormState>();
  Timer? _debounce;
  bool? _available;

  @override
  void dispose() {
    _debounce?.cancel();
    for (final c in [_name, _username, _bio, _location, _goal]) {
      c.dispose();
    }
    super.dispose();
  }

  void _checkUsername(String v) {
    _debounce?.cancel();
    setState(() => _available = null);
    if (validateUsername(v) != null || v == _old['username']) return;
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      try {
        final ok = await ref.read(supabaseProvider).rpc('username_available', params: {'p_username': v});
        if (mounted && _username.text == v) setState(() => _available = ok);
      } catch (_) {
        // Only a hint. Saving checks again and reports properly.
      }
    });
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final db = ref.read(supabaseProvider), uid = ref.read(userIdProvider)!, before = _old['avatar_path'] as String?;
    final values = {
      'display_name': _name.text.trim(),
      'username': _username.text,
      'bio': _bio.text.trim(),
      'location': _location.text.trim(),
      'fitness_goal': _goal.text.trim(),
      'preferred_sports': [for (final s in _sports) s.name],
      'avatar_path': _avatar,
    };
    try {
      if (widget.creating) {
        await db.from('profiles').insert({'id': uid, ...values});
        // Weekly goals and streaks follow the athlete's own midnight.
        final zone = (await FlutterTimezone.getLocalTimezone()).identifier;
        await db.from('user_settings').update({'timezone': zone}).eq('user_id', uid);
      } else {
        await db.from('profiles').update(values).eq('id', uid);
      }
    } on PostgrestException catch (e) {
      if (e.code != '23505' || !e.message.contains('username')) rethrow;
      setState(() => _available = false);
      return;
    }
    final f = _newAvatar;
    if (f != null) {
      final path = '$uid/${p.basename(f.path)}';
      await db.storage
          .from('avatars')
          .upload(path, f, fileOptions: FileOptions(contentType: path.endsWith('png') ? 'image/png' : 'image/jpeg'));
      await db.from('profiles').update({'avatar_path': path}).eq('id', uid);
      f.deleteSync();
    }
    if (before != null && (f != null || _avatar == null)) await db.storage.from('avatars').remove([before]);
    await ref.read(meProvider.notifier).refresh();
    ref.read(activityRevision.notifier).bump();
    if (mounted && !widget.creating) {
      context.pop();
      showMessage(context, 'Profile saved');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: !widget.creating,
      title: Text(widget.creating ? 'Create your profile' : 'Edit profile'),
      actions: [
        if (widget.creating)
          TextButton(onPressed: ref.read(authServiceProvider).signOut, child: const Text('Sign out')),
      ],
    ),
    body: SafeArea(
      child: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                _newAvatar != null
                    ? ClipOval(child: Image.file(_newAvatar!, width: 80, height: 80, fit: BoxFit.cover))
                    : ListenableBuilder(
                        listenable: _name,
                        builder: (_, _) => Avatar(name: _name.text, path: _avatar, size: 80),
                      ),
                const SizedBox(width: 16),
                Expanded(
                  child: Wrap(
                    children: [
                      TextButton(
                        onPressed: () => attempt(context, () async {
                          final r = await pickPhotos(avatar: true, limit: 1, newId: const Uuid().v4);
                          if (r.files.isNotEmpty) setState(() => _newAvatar = r.files.first);
                          if (r.skipped > 0 && context.mounted) showMessage(context, 'Use a JPEG or PNG photo.');
                        }),
                        child: Text(_avatar == null && _newAvatar == null ? 'Add photo' : 'Change photo'),
                      ),
                      if (_avatar != null || _newAvatar != null)
                        TextButton(
                          onPressed: () => setState(() => _avatar = _newAvatar = null),
                          style: TextButton.styleFrom(foregroundColor: context.colors.danger),
                          child: const Text('Remove'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            TextFormField(
              controller: _name,
              maxLength: 60,
              textCapitalization: TextCapitalization.words,
              validator: (v) => (v ?? '').trim().isEmpty ? 'Enter the name people know you by' : null,
              decoration: const InputDecoration(labelText: 'Name', counterText: ''),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _username,
              autocorrect: false,
              onChanged: _checkUsername,
              validator: validateUsername,
              decoration: InputDecoration(
                labelText: 'Username',
                prefixText: '@',
                errorText: _available == false ? 'That username is taken' : null,
                helperText: _available == true ? 'Available' : 'Lowercase letters, numbers, dots and underscores',
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _bio,
              maxLength: 300,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(labelText: 'About you (optional)', alignLabelWithHint: true),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _location,
              maxLength: 80,
              decoration: const InputDecoration(
                labelText: 'Town or city (optional)',
                counterText: '',
                helperText: 'Shown on your profile. Do not enter your street.',
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _goal,
              maxLength: 160,
              decoration: const InputDecoration(
                labelText: 'What are you working towards? (optional)',
                counterText: '',
                hintText: 'Run a half marathon in June',
              ),
            ),
            const SizedBox(height: 20),
            Text('What do you do?', style: context.text.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final s in Sport.values)
                  FilterChip(
                    avatar: Icon(
                      sportIcon(s),
                      size: 18,
                      color: _sports.contains(s) ? context.colors.ground : context.colors.muted,
                    ),
                    label: Text(s.label),
                    labelStyle: context.text.labelLarge!.copyWith(
                      color: _sports.contains(s) ? context.colors.ground : context.colors.ink,
                    ),
                    selected: _sports.contains(s),
                    onSelected: (on) => setState(() => on ? _sports.add(s) : _sports.remove(s)),
                  ),
              ],
            ),
            const SizedBox(height: 28),
            ActionButton(widget.creating ? 'Start using Paceon' : 'Save profile', onPressed: _save),
          ],
        ),
      ),
    ),
  );
}
