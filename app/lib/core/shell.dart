import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/record/engine/track_engine.dart';
import 'providers.dart';
import 'theme.dart';
import 'widgets/ui.dart';

/// Bottom navigation. Record sits in the middle and opens full screen.
class AppShell extends ConsumerStatefulWidget {
  const AppShell(this.shell, {super.key});
  final StatefulNavigationShell shell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  @override
  void initState() {
    super.initState();
    unawaited(_recover());
  }

  /// If the last recording was cut short, take the athlete straight back to it.
  Future<void> _recover() async {
    final uid = ref.read(userIdProvider);
    if (uid == null || !await ref.read(recorderProvider).recover(uid) || !mounted) return;
    unawaited(context.push('/record'));
    showMessage(context, 'Your last activity was interrupted. Everything recorded is here.');
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(syncProvider, (_, s) {
      if (s.conflicts.isNotEmpty) {
        showMessage(context, 'An edit was not saved: the activity changed on another device.');
      }
    });
    final shell = widget.shell;
    return Scaffold(
      body: Column(
        children: [
          Expanded(child: shell),
          const RecordingBar(),
        ],
      ),
      bottomNavigationBar: NavBar(
        current: shell.currentIndex,
        onSelect: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
        onRecord: () => context.push('/record'),
      ),
    );
  }
}

class NavBar extends StatelessWidget {
  const NavBar({super.key, required this.current, required this.onSelect, required this.onRecord});
  final int current;
  final ValueChanged<int> onSelect;
  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, i = current;
    Widget item(int branch, IconData icon, IconData selected, String label) => Expanded(
      child: Semantics(
        selected: i == branch,
        button: true,
        label: label,
        container: true,
        // The child's own tap action is excluded with its text, so it is given here.
        onTap: () => onSelect(branch),
        excludeSemantics: true,
        child: InkResponse(
          onTap: () => onSelect(branch),
          child: SizedBox(
            height: 60,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedSwitcher(
                  duration: context.motion(150),
                  child: Icon(
                    i == branch ? selected : icon,
                    key: ValueKey(i == branch),
                    color: i == branch ? c.ink : c.muted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: context.text.labelSmall!.copyWith(color: i == branch ? c.ink : c.muted),
                  maxLines: 1,
                ),
                AnimatedContainer(
                  duration: context.motion(200),
                  margin: const EdgeInsets.only(top: 3),
                  height: 3,
                  width: i == branch ? 18 : 0,
                  decoration: BoxDecoration(color: c.voltInk, borderRadius: BorderRadius.circular(2)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            item(0, Icons.home_outlined, Icons.home_rounded, 'Home'),
            item(1, Icons.explore_outlined, Icons.explore_rounded, 'Explore'),
            Expanded(
              child: Semantics(
                button: true,
                label: 'Record an activity',
                container: true,
                onTap: onRecord,
                excludeSemantics: true,
                child: Center(
                  heightFactor: 1,
                  child: Material(
                    color: Palette.volt,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: onRecord,
                      child: const SizedBox.square(
                        dimension: 52,
                        child: Icon(Icons.play_arrow_rounded, color: Palette.onVolt, size: 32),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            item(2, Icons.insights_outlined, Icons.insights_rounded, 'Progress'),
            item(3, Icons.person_outline_rounded, Icons.person_rounded, 'Profile'),
          ],
        ),
      ),
    );
  }
}

/// Visible on every tab while an activity is under way.
class RecordingBar extends ConsumerWidget {
  const RecordingBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = ref.watch(recorderProvider), units = ref.watch(unitsProvider);
    return StreamBuilder(
      stream: r.changes,
      builder: (context, _) => !r.active
          ? const SizedBox.shrink()
          : Material(
              color: Palette.volt,
              child: InkWell(
                onTap: () => context.push('/record'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(
                    children: [
                      Icon(sportIcon(r.engine.sport), color: Palette.onVolt),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          r.phase == RecordPhase.paused ? 'Paused' : 'Recording',
                          style: context.text.titleSmall!.copyWith(color: Palette.onVolt),
                        ),
                      ),
                      Text(units.distanceWithUnit(r.engine.distance), style: display(22, color: Palette.onVolt)),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
