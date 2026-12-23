/// Sports Paceon records. [name] matches the `sport` enum in PostgreSQL.
enum Sport {
  run('Run', maxSpeed: 12.5),
  walk('Walk', maxSpeed: 5),
  ride('Ride', maxSpeed: 33),
  hike('Hike', maxSpeed: 7);

  const Sport(this.label, {required this.maxSpeed});

  final String label;

  /// Metres per second above which movement cannot be this sport.
  final double maxSpeed;

  /// Cyclists think in speed, everyone else in pace.
  bool get usesPace => this != Sport.ride;

  static Sport parse(Object? value) => Sport.values.firstWhere((s) => s.name == value, orElse: () => Sport.run);
}
