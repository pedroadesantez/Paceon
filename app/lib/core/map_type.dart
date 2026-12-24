import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'config.dart';
import 'providers.dart';
import 'theme.dart';

/// The kinds of map a person can choose. The styles are built by `tool/map_styles.py`.
enum MapType {
  street('Map', Icons.map_outlined, 'OpenFreeMap © OpenMapTiles, data © OpenStreetMap'),
  satellite(
    'Satellite',
    Icons.satellite_alt_outlined,
    'Esri, Vantor, Earthstar Geographics, GIS User Community | OpenFreeMap © OpenMapTiles, data © OpenStreetMap',
  ),
  terrain(
    'Terrain',
    Icons.terrain_rounded,
    'Hills: Mapzen Terrain Tiles | OpenFreeMap © OpenMapTiles, data © OpenStreetMap',
  );

  const MapType(this.label, this.icon, this.credit);
  final String label;
  final IconData icon;

  /// Has to stay visible on the map.
  final String credit;

  String style({required bool dark}) => switch (this) {
    street => dark ? Config.mapStyleDark : Config.mapStyleLight,
    satellite => Config.mapStyleSatellite,
    terrain => Config.mapStyleTerrain,
  };
}

/// The chosen map, remembered on this phone and shared by every map in the app.
class MapTypeNotifier extends AsyncNotifier<MapType> {
  static const _key = 'map_type';

  @override
  Future<MapType> build() async {
    try {
      final saved = await ref.watch(storeProvider).get(_key);
      return MapType.values.asNameMap()[saved] ?? MapType.street;
    } catch (e) {
      debugPrint('Map choice not read: $e');
      return MapType.street;
    }
  }

  Future<void> choose(MapType type) async {
    state = AsyncData(type);
    try {
      await ref.read(storeProvider).put(_key, type.name);
    } catch (e) {
      // The map still changes. Only the memory of it is lost.
      debugPrint('Map choice not saved: $e');
    }
  }
}

final mapTypeProvider = AsyncNotifierProvider<MapTypeNotifier, MapType>(MapTypeNotifier.new);

Future<void> showMapTypes(BuildContext context) =>
    showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (_) => const MapTypeSheet());

class MapTypeSheet extends ConsumerWidget {
  const MapTypeSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors, chosen = ref.watch(mapTypeProvider).value;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Map type', style: context.text.titleLarge),
            const SizedBox(height: 12),
            Row(
              children: [
                for (final t in MapType.values)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: t == chosen,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () {
                          ref.read(mapTypeProvider.notifier).choose(t);
                          Navigator.pop(context);
                        },
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          decoration: BoxDecoration(
                            color: t == chosen ? c.raised : null,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: t == chosen ? c.voltInk : c.line, width: t == chosen ? 2 : 1),
                          ),
                          child: Column(
                            children: [
                              Icon(t.icon, size: 28, color: t == chosen ? c.voltInk : c.muted),
                              const SizedBox(height: 6),
                              Text(t.label, style: context.text.titleSmall, textAlign: TextAlign.center),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
