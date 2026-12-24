import 'dart:io';

import 'package:geolocator/geolocator.dart';

import '../../core/sport.dart';
import 'engine/geo.dart';
import 'engine/track.dart';
import 'recorder.dart';

enum LocationAccess { granted, serviceOff, denied, blocked, approximate }

/// The phone's GPS.
class DeviceLocation implements LocationSource {
  /// Checks without prompting unless [request] is set.
  static Future<LocationAccess> access({bool request = false}) async {
    if (!await Geolocator.isLocationServiceEnabled()) return LocationAccess.serviceOff;
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied && request) p = await Geolocator.requestPermission();
    if (p == LocationPermission.deniedForever) return LocationAccess.blocked;
    if (p == LocationPermission.denied || p == LocationPermission.unableToDetermine) return LocationAccess.denied;
    // A city-block position cannot measure a run.
    if (await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.reduced) return LocationAccess.approximate;
    return LocationAccess.granted;
  }

  /// Roughly where the phone was last seen, to show the map before GPS is ready. Never recorded.
  static Future<LatLngPoint?> lastSeen() async {
    try {
      final p = await Geolocator.getLastKnownPosition();
      return p == null ? null : (lat: p.latitude, lng: p.longitude);
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<Fix> watch(Sport sport, {required bool recording}) {
    // Hikers move slowly and stay out for hours, so sample less and save battery.
    final interval = Duration(seconds: sport == Sport.hike || sport == Sport.walk ? 2 : 1);
    final settings = Platform.isAndroid
        ? AndroidSettings(
            accuracy: LocationAccuracy.best,
            intervalDuration: interval,
            foregroundNotificationConfig: recording
                ? const ForegroundNotificationConfig(
                    notificationTitle: 'Recording your activity',
                    notificationText: 'Paceon is using GPS. Open the app to pause or finish.',
                    notificationChannelName: 'Activity recording',
                    enableWakeLock: true,
                    setOngoing: true,
                  )
                : null,
          )
        : AppleSettings(
            accuracy: LocationAccuracy.best,
            activityType: ActivityType.fitness,
            pauseLocationUpdatesAutomatically: false,
            allowBackgroundLocationUpdates: recording,
            showBackgroundLocationIndicator: recording,
          );
    return Geolocator.getPositionStream(locationSettings: settings).map(
      (p) => Fix(
        timeMs: p.timestamp.millisecondsSinceEpoch,
        lat: p.latitude,
        lng: p.longitude,
        accuracy: p.accuracy,
        // Both platforms report 0 when they have no altitude or speed.
        altitude: p.altitudeAccuracy > 0 && p.altitudeAccuracy < 30 ? p.altitude : null,
        speed: p.speedAccuracy > 0 && p.speed >= 0 ? p.speed : null,
        mocked: p.isMocked,
      ),
    );
  }
}
