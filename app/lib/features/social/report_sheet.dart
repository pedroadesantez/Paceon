import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme.dart';
import '../../core/widgets/ui.dart';
import '../activities/activity_repository.dart';

const _reasons = {
  'spam': 'Spam',
  'harassment': 'Harassment or hate',
  'inappropriate': 'Inappropriate photo or text',
  'cheating': 'Wrong sport or faked activity',
  'privacy': 'Shares private information',
  'other': 'Something else',
};

Future<void> showReportSheet(BuildContext context, {required String type, required String id}) =>
    showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (_) => _ReportSheet(type, id));

class _ReportSheet extends ConsumerStatefulWidget {
  const _ReportSheet(this.type, this.id);
  final String type, id;
  @override
  ConsumerState<_ReportSheet> createState() => _ReportState();
}

class _ReportState extends ConsumerState<_ReportSheet> {
  String? _reason;
  final _details = TextEditingController();

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    try {
      await ref.read(activityRepository).report(widget.type, widget.id, _reason!, _details.text);
    } on PostgrestException catch (e) {
      if (e.code != '23505') rethrow; // already reported by this person: same outcome
    }
    if (!mounted) return;
    Navigator.pop(context);
    showMessage(context, 'Report sent. A moderator will look at it.');
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('What is wrong?', style: context.text.titleLarge),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in _reasons.entries)
                ChoiceChip(
                  label: Text(e.value),
                  selected: _reason == e.key,
                  onSelected: (_) => setState(() => _reason = e.key),
                ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _details,
            maxLength: 1000,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Details (optional)'),
          ),
          const SizedBox(height: 8),
          ActionButton('Send report', onPressed: _reason == null ? null : _send),
        ],
      ),
    ),
  );
}
