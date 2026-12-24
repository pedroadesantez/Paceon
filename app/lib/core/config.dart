/// Build-time configuration, supplied with `--dart-define-from-file=env/dev.json`.
///
/// Only the publishable key belongs here. It is safe to ship because row level security
/// decides what it can reach. Never put a service-role key in the app.
abstract final class Config {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseKey = String.fromEnvironment('SUPABASE_KEY');
  // The detailed street map is used in both themes: the dark styles hide roads and buildings.
  static const mapStyleLight = String.fromEnvironment('MAP_STYLE_LIGHT', defaultValue: 'assets/map/street.json');
  static const mapStyleDark = String.fromEnvironment('MAP_STYLE_DARK', defaultValue: 'assets/map/street.json');
  static const mapStyleSatellite = String.fromEnvironment(
    'MAP_STYLE_SATELLITE',
    defaultValue: 'assets/map/satellite.json',
  );
  static const mapStyleTerrain = String.fromEnvironment('MAP_STYLE_TERRAIN', defaultValue: 'assets/map/terrain.json');

  static bool get isComplete => supabaseUrl.startsWith('http') && supabaseKey.isNotEmpty;
}
