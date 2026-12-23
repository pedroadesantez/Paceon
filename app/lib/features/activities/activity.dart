import '../../core/sport.dart';

enum ActivityVisibility {
  public('Everyone', 'Any athlete can see this. It counts on leaderboards.'),
  followers('Followers', 'Only people who follow you. It counts in challenges and friends rankings.'),
  private('Only you', 'Nobody else can see this. It does not count in rankings or challenges.');

  const ActivityVisibility(this.label, this.help);
  final String label, help;

  static ActivityVisibility parse(Object? v) => values.firstWhere((e) => e.name == v, orElse: () => followers);
}

/// One row of the `activity_cards` view.
class Activity {
  const Activity({
    required this.id,
    required this.userId,
    required this.sport,
    required this.title,
    required this.description,
    required this.startedAt,
    required this.durationS,
    required this.elapsedS,
    required this.distanceM,
    required this.avgSpeed,
    required this.maxSpeed,
    required this.elevationGain,
    required this.profile,
    required this.splitsKm,
    required this.splitsMi,
    required this.polylines,
    required this.visibility,
    required this.ineligibleReason,
    required this.updatedAt,
    required this.username,
    required this.displayName,
    required this.avatarPath,
    required this.kudos,
    required this.comments,
    required this.gaveKudos,
    required this.photos,
  });

  final String id, userId, title, description, updatedAt, username, displayName;
  final Sport sport;
  final DateTime startedAt;
  final int durationS, elapsedS, kudos, comments;
  final double distanceM, avgSpeed, maxSpeed;
  final double? elevationGain;
  final List<({double metres, double altitude})> profile;
  final List<({double metres, double seconds})> splitsKm, splitsMi;
  final List<String> polylines, photos;
  final ActivityVisibility visibility;
  final String? ineligibleReason, avatarPath;
  final bool gaveKudos;

  factory Activity.fromJson(Map<String, dynamic> j) => Activity(
    id: j['id'],
    userId: j['user_id'],
    sport: Sport.parse(j['sport']),
    title: j['title'],
    description: j['description'] ?? '',
    startedAt: DateTime.parse(j['started_at']),
    durationS: (j['duration_s'] as num).toInt(),
    elapsedS: (j['elapsed_s'] as num).toInt(),
    distanceM: (j['distance_m'] as num).toDouble(),
    avgSpeed: (j['avg_speed_mps'] as num).toDouble(),
    maxSpeed: (j['max_speed_mps'] as num).toDouble(),
    elevationGain: (j['elevation_gain_m'] as num?)?.toDouble(),
    profile: [
      for (final p in j['elevation_profile'] ?? const [])
        (metres: (p[0] as num).toDouble(), altitude: (p[1] as num).toDouble()),
    ],
    splitsKm: _splits(j['splits_km']),
    splitsMi: _splits(j['splits_mi']),
    polylines: List<String>.from(j['public_polylines'] ?? const []),
    visibility: ActivityVisibility.parse(j['visibility']),
    ineligibleReason: j['ineligible_reason'],
    updatedAt: j['updated_at'],
    username: j['username'] ?? '',
    displayName: j['display_name'] ?? '',
    avatarPath: j['avatar_path'],
    kudos: (j['kudos_count'] as num? ?? 0).toInt(),
    comments: (j['comment_count'] as num? ?? 0).toInt(),
    gaveKudos: j['i_gave_kudos'] ?? false,
    photos: List<String>.from(j['photos'] ?? const []),
  );

  static List<({double metres, double seconds})> _splits(dynamic v) => [
    for (final s in v ?? const []) (metres: (s['m'] as num).toDouble(), seconds: (s['s'] as num).toDouble()),
  ];
}
