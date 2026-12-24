import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/ui.dart';
import '../activities/activity.dart';
import '../auth/auth_service.dart';
import '../record/record_options.dart';

class _Group extends StatelessWidget {
  const _Group(this.title, this.children);
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Semantics(header: true, child: Text(title, style: context.text.titleLarge)),
      ),
      ...children,
    ],
  );
}

class _Choice<T> extends StatelessWidget {
  const _Choice({required this.title, required this.value, required this.options, required this.onChanged});
  final String title;
  final T value;
  final Map<T, String> options;
  final Future<void> Function(T) onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: context.text.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final o in options.entries)
              ChoiceChip(
                label: Text(o.value),
                selected: o.key == value,
                onSelected: (_) => o.key == value ? null : attempt(context, () => onChanged(o.key)),
              ),
          ],
        ),
      ],
    ),
  );
}

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _signOut(BuildContext context, WidgetRef ref) async {
    final uid = ref.read(userIdProvider)!;
    if (ref.read(recorderProvider).active) {
      return showMessage(context, 'Finish or discard the activity you are recording first.');
    }
    final waiting = await ref.read(storeProvider).pendingCount(uid);
    if (!context.mounted) return;
    final yes = await confirm(
      context,
      title: 'Sign out?',
      body: waiting == 0
          ? 'You can sign in again at any time.'
          : '$waiting ${waiting == 1 ? 'item has' : 'items have'} not been uploaded. They stay on this phone and upload when you sign in here again.',
      action: 'Sign out',
      destructive: false,
    );
    if (yes && context.mounted) await attempt(context, ref.read(authServiceProvider).signOut);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider).value, save = ref.read(meProvider.notifier).saveSettings;
    if (me == null) return const Scaffold(body: SkeletonList());
    Widget link(IconData icon, String title, String to, {String? subtitle}) => ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => context.push(to),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          _Group('Account', [
            link(Icons.person_outline_rounded, 'Edit profile', '/settings/profile', subtitle: '@${me.username}'),
            link(
              Icons.lock_outline_rounded,
              'Password',
              '/settings/password',
              subtitle: ref.read(authServiceProvider).email,
            ),
          ]),
          _Group('Privacy', [
            link(Icons.shield_outlined, 'Privacy and location', '/settings/privacy'),
            link(Icons.how_to_reg_outlined, 'Follow requests', '/requests'),
            link(Icons.block_rounded, 'Blocked accounts', '/settings/blocked'),
          ]),
          _Group('Preferences', [
            link(Icons.notifications_none_rounded, 'Notifications', '/settings/notifications'),
            _Choice(
              title: 'Units',
              value: me.settings['units'] as String,
              options: const {'metric': 'Kilometres', 'imperial': 'Miles'},
              onChanged: (v) => save({'units': v}),
            ),
            _Choice(
              title: 'Appearance',
              value: me.settings['theme'] as String,
              options: const {'system': 'Match phone', 'light': 'Light', 'dark': 'Dark'},
              onChanged: (v) => save({'theme': v}),
            ),
          ]),
          const _Group('Recording', [RecordOptionSwitches()]),
          _Group('Your data', [
            link(Icons.download_outlined, 'Export your data', '/settings/export'),
            link(Icons.delete_outline_rounded, 'Delete account', '/settings/delete'),
          ]),
          _Group('About', [
            ListTile(
              leading: const Icon(Icons.map_outlined),
              title: const Text('Map data'),
              subtitle: const Text(
                '© OpenStreetMap contributors, served by OpenFreeMap with the OpenMapTiles schema. '
                'Satellite: Esri, Vantor, Earthstar Geographics, and the GIS User Community. '
                'Hills: Mapzen Terrain Tiles, hosted by AWS.',
              ),
            ),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Open-source licences'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => showLicensePage(context: context, applicationName: 'Paceon'),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
            child: Column(
              children: [
                ActionButton('Sign out', outlined: true, onPressed: () => _signOut(context, ref)),
                TextButton(
                  onPressed: () => attempt(context, () async {
                    if (await confirm(
                      context,
                      title: 'Sign out on all devices?',
                      body: 'Use this if you lost a phone or think someone else is using your account.',
                      action: 'Sign out everywhere',
                    )) {
                      await ref.read(authServiceProvider).signOutEverywhere();
                    }
                  }),
                  child: const Text('Sign out on all devices'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PrivacyScreen extends ConsumerWidget {
  const PrivacyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider).value, n = ref.read(meProvider.notifier), db = ref.read(supabaseProvider);
    if (me == null) return const Scaffold(body: SkeletonList());
    final imperial = me.units.imperial;
    final visibility = ActivityVisibility.parse(me.defaultVisibility);
    Widget note(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Text(t, style: context.text.bodySmall),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy and location')),
      body: ListView(
        children: [
          SwitchListTile(
            title: const Text('Private account'),
            subtitle: const Text('People ask before they can follow you. Others see only your name and photo.'),
            value: me.isPrivate,
            onChanged: (v) => attempt(context, () async {
              if (!v &&
                  !await confirm(
                    context,
                    title: 'Make your account public?',
                    body: 'Everyone waiting to follow you will be accepted.',
                    action: 'Make public',
                  )) {
                return;
              }
              await db.from('profiles').update({'is_private': v}).eq('id', me.id);
              await n.refresh();
            }),
          ),
          const Divider(),
          const SizedBox(height: 8),
          _Choice(
            title: 'New activities are visible to',
            value: visibility,
            options: {for (final v in ActivityVisibility.values) v: v.label},
            onChanged: (v) => n.saveSettings({'default_visibility': v.name}),
          ),
          note('${visibility.help} You can change this for each activity.'),
          const Divider(),
          const SizedBox(height: 8),
          _Choice(
            title: 'Hide the start and end of your routes',
            value: me.hideRadius,
            options: {
              0: 'Off',
              200: imperial ? '650 ft' : '200 m',
              400: imperial ? '¼ mi' : '400 m',
              800: imperial ? '½ mi' : '800 m',
              1600: imperial ? '1 mi' : '1.6 km',
            },
            onChanged: (v) async {
              if (v == 0 &&
                  !await confirm(
                    context,
                    title: 'Show full routes?',
                    body: 'Anyone who can see your activities will see exactly where they start and end, which may be your home.',
                    action: 'Show full routes',
                  )) {
                return;
              }
              await db.rpc('set_hidden_radius', params: {'p_radius': v});
              await n.refresh();
              ref.read(activityRevision.notifier).bump();
              if (context.mounted) showMessage(context, 'All your activities were updated');
            },
          ),
          note(
            'This applies to every activity you have, past and future. You always see the full route yourself. Routes you already shared in Explore keep the setting they had.',
          ),
        ],
      ),
    );
  }
}

class NotificationSettingsScreen extends ConsumerWidget {
  const NotificationSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider).value;
    if (me == null) return const Scaffold(body: SkeletonList());
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: ListView(
        children: [
          for (final (key, title, sub) in const [
            ('notify_follows', 'Followers', 'New followers, requests and accepted requests'),
            ('notify_kudos', 'Kudos', 'When someone gives kudos to your activity'),
            ('notify_comments', 'Comments', 'When someone comments on your activity'),
            ('notify_challenges', 'Challenges', 'When you complete a challenge'),
            ('notify_achievements', 'Achievements', 'When you unlock an achievement'),
          ])
            SwitchListTile(
              title: Text(title),
              subtitle: Text(sub),
              value: me.settings[key] as bool,
              onChanged: (v) => attempt(context, () => ref.read(meProvider.notifier).saveSettings({key: v})),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('Notifications appear inside Paceon.', style: context.text.bodySmall),
          ),
        ],
      ),
    );
  }
}
