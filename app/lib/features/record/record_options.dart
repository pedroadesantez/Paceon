import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/theme.dart';

typedef RecordOptions = ({bool autoPause, bool voice});

/// How to record, remembered on this phone. Everything is on until switched off.
class RecordOptionsNotifier extends AsyncNotifier<RecordOptions> {
  static const _key = 'record_options';
  static const defaults = (autoPause: true, voice: true);

  @override
  Future<RecordOptions> build() async {
    try {
      final saved = await ref.watch(storeProvider).get(_key);
      if (saved is Map) return (autoPause: saved['auto_pause'] != false, voice: saved['voice'] != false);
    } catch (e) {
      debugPrint('Recording options not read: $e');
    }
    return defaults;
  }

  Future<void> change({bool? autoPause, bool? voice}) async {
    final old = state.value ?? defaults;
    final next = (autoPause: autoPause ?? old.autoPause, voice: voice ?? old.voice);
    state = AsyncData(next);
    try {
      await ref.read(storeProvider).put(_key, {'auto_pause': next.autoPause, 'voice': next.voice});
    } catch (e) {
      debugPrint('Recording options not saved: $e');
    }
  }
}

final recordOptionsProvider = AsyncNotifierProvider<RecordOptionsNotifier, RecordOptions>(RecordOptionsNotifier.new);

/// The switches, shown in Settings and on the record screen.
class RecordOptionSwitches extends ConsumerWidget {
  const RecordOptionSwitches({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final o = ref.watch(recordOptionsProvider).value ?? RecordOptionsNotifier.defaults;
    final change = ref.read(recordOptionsProvider.notifier).change;
    return Column(
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.motion_photos_paused_outlined),
          title: const Text('Auto-pause'),
          subtitle: const Text('Stops the clock while you stand still'),
          value: o.autoPause,
          onChanged: (v) => change(autoPause: v),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.volume_up_outlined),
          title: const Text('Voice updates'),
          subtitle: const Text('Speaks your time and pace at every kilometre or mile'),
          value: o.voice,
          onChanged: (v) => change(voice: v),
        ),
      ],
    );
  }
}

Future<void> showRecordOptions(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Semantics(header: true, child: Text('Recording', style: context.text.titleLarge)),
          ),
          const RecordOptionSwitches(),
        ],
      ),
    ),
  ),
);
