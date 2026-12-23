import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/ui.dart';
import '../activities/activity_screen.dart' show shareFile;
import '../auth/auth_screens.dart';
import '../auth/auth_service.dart';
import '../social/athlete_tile.dart';
import '../social/social_repository.dart';

class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({super.key});
  @override
  ConsumerState<ChangePasswordScreen> createState() => _ChangePasswordState();
}

class _ChangePasswordState extends ConsumerState<ChangePasswordScreen> {
  final _form = GlobalKey<FormState>(), _old = TextEditingController(), _new = TextEditingController();

  @override
  void dispose() {
    _old.dispose();
    _new.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Change password')),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          PasswordField(controller: _old, label: 'Current password'),
          const SizedBox(height: 16),
          PasswordField(controller: _new, label: 'New password', isNew: true),
          const SizedBox(height: 24),
          ActionButton(
            'Change password',
            onPressed: () async {
              if (!_form.currentState!.validate()) return;
              await ref.read(authServiceProvider).changePassword(_old.text, _new.text);
              if (context.mounted) {
                showMessage(context, 'Password changed');
                context.pop();
              }
            },
          ),
        ],
      ),
    ),
  );
}

class BlockedScreen extends ConsumerWidget {
  const BlockedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: const Text('Blocked accounts')),
    body: AsyncView(
      ref.watch(blockedProvider),
      onRetry: () => ref.invalidate(blockedProvider),
      builder: (list) => list.isEmpty
          ? const Notice(
              icon: Icons.block_rounded,
              title: 'Nobody is blocked',
              body: 'You can block someone from the menu on their profile.',
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (final a in list)
                  AthleteTile(
                    a,
                    trailing: ActionButton(
                      'Unblock',
                      expand: false,
                      outlined: true,
                      onPressed: () async {
                        await ref.read(socialRepository).unblock(a.id);
                        ref.invalidate(blockedProvider);
                      },
                    ),
                  ),
              ],
            ),
    ),
  );
}

class ExportScreen extends ConsumerWidget {
  const ExportScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: const Text('Export your data')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'You get one JSON file with your profile, settings, activities and full routes, comments, messages, follows, challenges and everything else Paceon holds about you.',
          style: context.text.bodyLarge,
        ),
        const SizedBox(height: 12),
        Text(
          'It contains exact locations. Keep it somewhere safe. For a single activity, use Export GPX in its menu.',
          style: context.text.bodyMedium!.copyWith(color: context.colors.muted),
        ),
        const SizedBox(height: 24),
        ActionButton(
          'Export data',
          onPressed: () async {
            final data = await ref.read(supabaseProvider).rpc('export_my_data');
            await shareFile('paceon-export.json', const JsonEncoder.withIndent('  ').convert(data), 'application/json');
          },
        ),
      ],
    ),
  );
}

class DeleteAccountScreen extends ConsumerStatefulWidget {
  const DeleteAccountScreen({super.key});
  @override
  ConsumerState<DeleteAccountScreen> createState() => _DeleteAccountState();
}

class _DeleteAccountState extends ConsumerState<DeleteAccountScreen> {
  final _form = GlobalKey<FormState>(), _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    if (!_form.currentState!.validate()) return;
    if (!await confirm(
      context,
      title: 'Delete your account for good?',
      body: 'There is no way to get it back.',
      action: 'Delete account',
    )) {
      return;
    }
    final db = ref.read(supabaseProvider),
        store = ref.read(storeProvider),
        uid = ref.read(userIdProvider)!,
        auth = ref.read(authServiceProvider);
    try {
      await db.functions.invoke('delete-account', body: {'password': _password.text});
    } on FunctionException catch (e) {
      if (mounted) {
        showMessage(
          context,
          e.details is Map
              ? e.details['error'] ?? 'Your account could not be deleted. Try again.'
              : 'Your account could not be deleted. Try again.',
        );
      }
      return;
    }
    await ref.read(recorderProvider).discard();
    await store.wipe(uid);
    await auth.signOut();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Delete account')),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'This permanently deletes your profile, activities, routes, photos, comments, messages and communities you own, from our servers and this phone.',
            style: context.text.bodyLarge,
          ),
          const SizedBox(height: 8),
          TextButton(onPressed: () => context.push('/settings/export'), child: const Text('Export your data first')),
          const SizedBox(height: 16),
          PasswordField(controller: _password, label: 'Your password'),
          const SizedBox(height: 24),
          ActionButton('Delete account', danger: true, onPressed: _delete),
        ],
      ),
    ),
  );
}
