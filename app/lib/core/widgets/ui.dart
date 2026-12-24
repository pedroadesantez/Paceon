import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../errors.dart';
import '../sport.dart';
import '../theme.dart';

IconData sportIcon(Sport s) => switch (s) {
  Sport.run => Icons.directions_run_rounded,
  Sport.walk => Icons.directions_walk_rounded,
  Sport.ride => Icons.directions_bike_rounded,
  Sport.hike => Icons.terrain_rounded,
};

void showMessage(BuildContext context, String text, {SnackBarAction? action}) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text), action: action));

/// Runs [action], shows any failure, and returns whether it worked.
Future<bool> attempt(BuildContext context, Future<void> Function() action, {String? success}) async {
  try {
    await action();
    if (context.mounted && success != null) showMessage(context, success);
    return true;
  } catch (e) {
    if (context.mounted) showMessage(context, describeError(e));
    return false;
  }
}

/// Shows one photo over the screen. Tap to close, pinch to zoom.
void showPhoto(BuildContext context, ImageProvider image, String label, {VoidCallback? onRemove}) => unawaited(
  showDialog<void>(
    context: context,
    builder: (c) => Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: () => Navigator.pop(c),
            child: InteractiveViewer(
              child: Image(
                image: image,
                semanticLabel: label,
                errorBuilder: (_, _, _) => const Center(child: Icon(Icons.broken_image_outlined, size: 48)),
              ),
            ),
          ),
        ),
        if (onRemove != null)
          Align(
            alignment: Alignment.bottomCenter,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(c);
                    onRemove();
                  },
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Remove photo'),
                ),
              ),
            ),
          ),
      ],
    ),
  ),
);

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
  bool destructive = true,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            style: TextButton.styleFrom(foregroundColor: c.colors.ink),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            style: TextButton.styleFrom(foregroundColor: destructive ? c.colors.danger : c.colors.voltInk),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// A button that shows its own progress and cannot be pressed twice.
class ActionButton extends StatefulWidget {
  const ActionButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.outlined = false,
    this.icon,
    this.expand = true,
    this.danger = false,
  });
  final String label;
  final Future<void> Function()? onPressed;
  final bool outlined, expand, danger;
  final IconData? icon;

  @override
  State<ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<ActionButton> {
  bool _busy = false;

  Future<void> _run() async {
    setState(() => _busy = true);
    try {
      await widget.onPressed!();
    } catch (e) {
      if (mounted) showMessage(context, describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final onPressed = _busy || widget.onPressed == null ? null : _run;
    final child = _busy
        ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[Icon(widget.icon, size: 20), const SizedBox(width: 8)],
              Flexible(child: Text(widget.label, overflow: TextOverflow.ellipsis)),
            ],
          );
    final button = widget.outlined || widget.danger
        ? OutlinedButton(
            onPressed: onPressed,
            style: widget.danger ? OutlinedButton.styleFrom(foregroundColor: context.colors.danger) : null,
            child: child,
          )
        : FilledButton(onPressed: onPressed, child: child);
    return Semantics(
      label: _busy ? '${widget.label}, working' : null,
      child: widget.expand ? SizedBox(width: double.infinity, child: button) : button,
    );
  }
}

/// Bordered surface. Tappable when [onTap] is given.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.onTap, this.color});
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => Material(
    color: color ?? context.colors.surface,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(color: context.colors.line),
    ),
    child: InkWell(
      onTap: onTap,
      child: Padding(padding: padding, child: child),
    ),
  );
}

/// A figure with its label underneath, read aloud as one item.
class Stat extends StatelessWidget {
  const Stat(this.label, this.value, {super.key, this.unit, this.size = 26, this.align = CrossAxisAlignment.start});
  final String label, value;
  final String? unit;
  final double size;
  final CrossAxisAlignment align;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Column(
      crossAxisAlignment: align,
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            TextSpan(
              text: value,
              style: display(size, color: context.colors.ink),
              children: [
                if (unit != null)
                  TextSpan(
                    text: ' $unit',
                    style: display(size * .58, color: context.colors.muted, weight: FontWeight.w600),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(label, style: context.text.labelMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
      ],
    ),
  );
}

/// Counts up to [value] when it first appears.
class CountUp extends StatelessWidget {
  const CountUp(this.value, {super.key, required this.format, required this.style});
  final double value;
  final String Function(double) format;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: value),
    duration: context.motion(600),
    curve: Curves.easeOutCubic,
    builder: (_, v, _) => Text(format(v), style: style, semanticsLabel: format(value)),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.action, this.onAction});
  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 8),
    child: Row(
      children: [
        Expanded(
          child: Semantics(header: true, child: Text(title, style: context.text.titleLarge)),
        ),
        if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
      ],
    ),
  );
}

/// Empty and error states share a shape: what is going on, then what to do.
class Notice extends StatelessWidget {
  const Notice({super.key, required this.icon, required this.title, required this.body, this.action, this.onAction});
  final IconData icon;
  final String title, body;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 36, color: context.colors.muted),
            const SizedBox(height: 12),
            Text(title, style: context.text.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(
              body,
              style: context.text.bodyMedium!.copyWith(color: context.colors.muted),
              textAlign: TextAlign.center,
            ),
            if (action != null) ...[
              const SizedBox(height: 20),
              FilledButton(onPressed: onAction, child: Text(action!)),
            ],
          ],
        ),
      ),
    ),
  );
}

class ErrorNotice extends StatelessWidget {
  const ErrorNotice(this.error, {super.key, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Notice(
    icon: isOffline(error) ? Icons.cloud_off_rounded : Icons.error_outline_rounded,
    title: isOffline(error) ? 'No connection' : 'This did not load',
    body: isOffline(error)
        ? 'Recording still works. Check your internet connection to load this.'
        : describeError(error),
    action: 'Try again',
    onAction: onRetry,
  );
}

/// Placeholder block that breathes while content loads.
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, this.height = 16, this.width = double.infinity, this.radius = 8});
  final double height, width, radius;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900), lowerBound: .45);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = .7;
    } else {
      unawaited(_c.repeat(reverse: true));
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: FadeTransition(
      opacity: _c,
      child: Container(
        height: widget.height,
        width: widget.width,
        decoration: BoxDecoration(color: context.colors.raised, borderRadius: BorderRadius.circular(widget.radius)),
      ),
    ),
  );
}

class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.itemHeight = 72, this.count = 6});
  final double itemHeight;
  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Loading',
    child: ListView.separated(
      physics: const NeverScrollableScrollPhysics(),
      shrinkWrap: true,
      padding: const EdgeInsets.all(16),
      itemCount: count,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (_, _) => Skeleton(height: itemHeight, radius: 14),
    ),
  );
}

/// Loading, error and data for one value. Keeps showing old data while refreshing.
class AsyncView<T> extends StatelessWidget {
  const AsyncView(this.value, {super.key, required this.onRetry, required this.builder, this.loading});
  final AsyncValue<T> value;
  final VoidCallback onRetry;
  final Widget Function(T data) builder;
  final Widget? loading;

  @override
  Widget build(BuildContext context) => value.when(
    skipLoadingOnReload: true,
    data: builder,
    error: (e, _) => ErrorNotice(e, onRetry: onRetry),
    loading: () => loading ?? const SkeletonList(),
  );
}

/// Infinite list with pull to refresh and its own loading, empty and error states.
class PagedList<T> extends StatefulWidget {
  const PagedList({
    super.key,
    required this.load,
    required this.itemBuilder,
    required this.empty,
    this.header,
    this.pageSize = 20,
    this.skeletonHeight = 72,
    this.gap = 12,
  });

  /// Returns the page after [loaded].
  final Future<List<T>> Function(List<T> loaded) load;
  final Widget Function(BuildContext, T) itemBuilder;
  final Widget empty;
  final Widget? header;
  final int pageSize;
  final double skeletonHeight, gap;

  @override
  State<PagedList<T>> createState() => PagedListState<T>();
}

class PagedListState<T> extends State<PagedList<T>> {
  final _items = <T>[];
  bool _loading = false, _done = false;
  Object? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_more());
  }

  Future<void> refresh() async {
    _generation++;
    _loading = false;
    await _more(reset: true);
  }

  Future<void> _more({bool reset = false}) async {
    if (_loading || (_done && !reset)) return;
    _loading = true;
    final generation = _generation;
    if (!reset) setState(() => _error = null);
    try {
      final page = await widget.load(reset ? [] : List.unmodifiable(_items));
      if (!mounted || generation != _generation) return;
      setState(() {
        if (reset) _items.clear();
        _items.addAll(page);
        _done = page.length < widget.pageSize;
        _error = null;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() => _error = e);
      if (_items.isNotEmpty) showMessage(context, describeError(e));
    } finally {
      if (generation == _generation) _loading = false;
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final head = widget.header == null ? 0 : 1;
    final Widget? body = _items.isNotEmpty
        ? null
        : _error != null
        ? ErrorNotice(_error!, onRetry: _more)
        : _done
        ? widget.empty
        : SkeletonList(itemHeight: widget.skeletonHeight);
    return RefreshIndicator(
      onRefresh: refresh,
      color: context.colors.voltInk,
      backgroundColor: context.colors.raised,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: head + (body != null ? 1 : _items.length + 1),
        itemBuilder: (context, i) {
          if (i < head) return widget.header!;
          if (body != null) return body;
          final n = i - head;
          if (n == _items.length) {
            if (_done) return const SizedBox.shrink();
            if (_error != null) return TextButton(onPressed: _more, child: const Text('Load more'));
            WidgetsBinding.instance.addPostFrameCallback((_) => _more());
            return const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, widget.gap),
            child: widget.itemBuilder(context, _items[n]),
          );
        },
      ),
    );
  }
}

/// Horizontal filter row. A null value means "all".
class SportFilter extends StatelessWidget {
  const SportFilter({
    super.key,
    required this.value,
    required this.onChanged,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
  });
  final Sport? value;
  final ValueChanged<Sport?> onChanged;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    heightFactor: 1,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: Row(
        children: [
          for (final s in <Sport?>[null, ...Sport.values])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(s?.label ?? 'All sports'),
                selected: value == s,
                onSelected: (_) => onChanged(s),
              ),
            ),
        ],
      ),
    ),
  );
}
