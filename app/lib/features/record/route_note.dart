import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import 'engine/geo.dart';
import 'engine/route_follower.dart';

/// What to tell someone about the route they follow. [here] is used before the start.
String routeText(RouteFollower f, Units u, {required bool recording, LatLngPoint? here}) {
  final name = f.route.name;
  if (!recording) {
    final length = '$name, ${u.nearby(f.length)}.';
    if (here == null) return length;
    final away = haversine(here.lat, here.lng, f.start.lat, f.start.lng);
    return away < RouteFollower.onM ? '$length You are at the start.' : '$length The start is ${u.nearby(away)} away.';
  }
  return switch (f.status) {
    RouteStatus.joining => f.away == null ? '$name. Waiting for GPS.' : '$name is ${u.nearby(f.away!)} away.',
    RouteStatus.on => '$name. ${u.nearby(f.left)} left.',
    RouteStatus.off => 'Off route. It is ${u.nearby(f.away!)} away.',
    RouteStatus.finished => '$name finished.',
  };
}

class RouteNote extends StatelessWidget {
  const RouteNote({super.key, required this.follower, required this.text, required this.onStop});
  final RouteFollower follower;
  final String text;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, off = follower.status == RouteStatus.off;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(
            off ? Icons.wrong_location_outlined : Icons.route_rounded,
            size: 20,
            color: off ? c.danger : plannedRouteColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              // Read out when it matters, not at every metre.
              liveRegion: off,
              child: Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: context.text.titleSmall!.copyWith(color: off ? c.danger : null),
              ),
            ),
          ),
          IconButton(tooltip: 'Stop following', onPressed: onStop, icon: const Icon(Icons.close_rounded, size: 20)),
        ],
      ),
    );
  }
}
