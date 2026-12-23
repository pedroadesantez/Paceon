import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/sport.dart';
import '../../core/theme.dart';
import '../../core/widgets/charts.dart';
import '../../core/widgets/ui.dart';
import 'progress_repository.dart';

/// Reads "12.5" and "12,5". Null when it is not a positive number.
double? parseAmount(String? s) {
  final v = double.tryParse((s ?? '').trim().replaceAll(',', '.'));
  return v != null && v > 0 && v.isFinite ? v : null;
}

/// What is left after the amount shown as done, so the two add up to the target.
double _left(Goal g, Units u) {
  if (g.metric != 'distance') return g.target - g.value;
  final tenth = u.distanceUnit / 10;
  return ((g.target / tenth).round() - (g.value / tenth).floor()) * tenth + 1e-6;
}

String _amount(String metric, double v, Units u) => switch (metric) {
  'distance' => u.distanceWithUnit(v, digits: 1),
  'duration' => formatLongDuration(v),
  _ => '${v.toInt()}',
};

class GoalSection extends ConsumerWidget {
  const GoalSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final u = ref.watch(unitsProvider);
    void add() =>
        showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (_) => const _GoalSheet());
    return Column(
      children: [
        SectionTitle('Goals', action: 'Add goal', onAction: add),
        AsyncView(
          ref.watch(goalsProvider),
          onRetry: () => ref.invalidate(goalsProvider),
          loading: const Skeleton(height: 72, radius: 14),
          builder: (goals) => goals.isEmpty
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Set a weekly or monthly target and follow it here.',
                    style: context.text.bodyMedium!.copyWith(color: context.colors.muted),
                  ),
                )
              : Column(
                  children: [
                    for (final g in goals)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${g.sport?.label ?? 'All sports'}, ${_amount(g.metric, g.target, u)}${g.metric == 'count' ? ' activities' : ''} a ${g.period}',
                                    style: context.text.titleSmall,
                                  ),
                                ),
                                if (g.value >= g.target)
                                  Icon(
                                    Icons.check_circle_rounded,
                                    size: 18,
                                    color: context.colors.voltInk,
                                    semanticLabel: 'Reached',
                                  ),
                                IconButton(
                                  tooltip: 'Remove goal',
                                  icon: Icon(Icons.close_rounded, size: 18, color: context.colors.muted),
                                  onPressed: () => attempt(context, () async {
                                    if (!await confirm(
                                      context,
                                      title: 'Remove this goal?',
                                      body: 'Your activities are not affected.',
                                      action: 'Remove',
                                    )) {
                                      return;
                                    }
                                    await ref.read(supabaseProvider).from('goals').delete().eq('id', g.id);
                                    ref.invalidate(goalsProvider);
                                  }),
                                ),
                              ],
                            ),
                            ProgressBar(g.value / g.target, label: 'Goal'),
                            const SizedBox(height: 6),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                g.value >= g.target
                                    ? '${_amount(g.metric, g.value, u)} done'
                                    : '${_amount(g.metric, g.value, u)} done, ${_amount(g.metric, _left(g, u), u)} to go',
                                style: context.text.labelMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _GoalSheet extends ConsumerStatefulWidget {
  const _GoalSheet();
  @override
  ConsumerState<_GoalSheet> createState() => _GoalSheetState();
}

class _GoalSheetState extends ConsumerState<_GoalSheet> {
  String _metric = 'distance', _period = 'week';
  Sport? _sport;
  final _target = TextEditingController(), _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final v = parseAmount(_target.text)!, u = ref.read(unitsProvider);
    try {
      await ref.read(supabaseProvider).from('goals').insert({
        'metric': _metric,
        'period': _period,
        'sport': _sport?.name,
        'target': switch (_metric) {
          'distance' => v * u.distanceUnit,
          'duration' => v * 3600,
          _ => v.roundToDouble(),
        },
      });
    } on PostgrestException catch (e) {
      if (e.code != '23505') rethrow;
      if (mounted) showMessage(context, 'You already have a goal like this. Remove it first.');
      return;
    }
    ref.invalidate(goalsProvider);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final u = ref.watch(unitsProvider);
    Widget choices<T>(Map<T, String> options, T value, ValueChanged<T> set) => Wrap(
      spacing: 8,
      children: [
        for (final o in options.entries)
          ChoiceChip(label: Text(o.value), selected: o.key == value, onSelected: (_) => setState(() => set(o.key))),
      ],
    );
    return SafeArea(
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('New goal', style: context.text.titleLarge),
              const SizedBox(height: 12),
              choices({'distance': 'Distance', 'duration': 'Time', 'count': 'Activities'}, _metric, (v) => _metric = v),
              const SizedBox(height: 12),
              choices({'week': 'Every week', 'month': 'Every month'}, _period, (v) => _period = v),
              const SizedBox(height: 12),
              choices<Sport?>(
                {null: 'All sports', for (final s in Sport.values) s: s.label},
                _sport,
                (v) => _sport = v,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _target,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                validator: (v) =>
                    parseAmount(v) == null || parseAmount(v)! > 9999 || (_metric == 'count' && parseAmount(v)! < 1)
                    ? 'Enter a number, such as 20'
                    : null,
                decoration: InputDecoration(
                  labelText: 'Target',
                  suffixText: switch (_metric) {
                    'distance' => u.distanceLabel,
                    'duration' => 'hours',
                    _ => 'activities',
                  },
                ),
              ),
              const SizedBox(height: 16),
              ActionButton('Save goal', onPressed: _save),
            ],
          ),
        ),
      ),
    );
  }
}
