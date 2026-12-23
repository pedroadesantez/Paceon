/// Build-time configuration, supplied with `--dart-define-from-file=env/dev.json`.
///
/// Only the publishable key belongs here. It is safe to ship because row level security
/// decides what it can reach. Never put a service-role key in the app.
abstract final class Config {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseKey = String.fromEnvironment('SUPABASE_KEY');
  static const mapStyleLight = String.fromEnvironment(
    'MAP_STYLE_LIGHT',
    defaultValue: 'https://tiles.openfreemap.org/styles/positron',
  );
  static const mapStyleDark = String.fromEnvironment(
    'MAP_STYLE_DARK',
    defaultValue: 'https://tiles.openfreemap.org/styles/dark',
  );

  static bool get isComplete => supabaseUrl.startsWith('http') && supabaseKey.isNotEmpty;
}
