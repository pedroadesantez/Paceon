import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import '../theme.dart';

class Avatar extends ConsumerWidget {
  const Avatar({super.key, required this.name, required this.path, this.size = 40});
  final String name;
  final String? path;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final initial = Center(
      child: Text(
        name.isEmpty ? '?' : name.characters.first.toUpperCase(),
        style: display(size * .5, color: context.colors.ink),
      ),
    );
    return ExcludeSemantics(
      child: ClipOval(
        child: Container(
          width: size,
          height: size,
          color: context.colors.raised,
          child: path == null
              ? initial
              : Image.network(
                  ref.watch(supabaseProvider).storage.from('avatars').getPublicUrl(path!),
                  fit: BoxFit.cover,
                  cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
                  errorBuilder: (_, _, _) => initial,
                ),
        ),
      ),
    );
  }
}
