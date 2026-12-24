import 'dart:io';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Removes metadata from a JPEG or PNG. Camera photos carry exact GPS coordinates, which
/// would undo the hidden start and end of a route. Returns null for any other format.
Uint8List? stripMetadata(Uint8List b) {
  if (b.length > 4 && b[0] == 0xFF && b[1] == 0xD8) return _stripJpeg(b);
  const sig = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  if (b.length > 20 && Iterable.generate(8).every((i) => b[i] == sig[i])) return _stripPng(b);
  return null;
}

Uint8List? _stripJpeg(Uint8List b) {
  final out = BytesBuilder()..add([0xFF, 0xD8]);
  var i = 2, orientation = 1;
  final keep = <Uint8List>[];
  while (i + 4 <= b.length) {
    if (b[i] != 0xFF) return null;
    final marker = b[i + 1];
    if (marker == 0xFF) {
      i++;
      continue;
    }
    final length = b[i + 2] << 8 | b[i + 3], end = i + 2 + length;
    if (length < 2 || end > b.length) return null;
    if (marker == 0xE1) {
      orientation = _exifOrientation(Uint8List.sublistView(b, i + 4, end)) ?? orientation;
    } else if (!(marker >= 0xE3 && marker <= 0xED) && marker != 0xEF && marker != 0xFE) {
      // Keep JFIF, colour profile, Adobe and image tables. Drop EXIF, XMP, IPTC and comments.
      keep.add(Uint8List.sublistView(b, i, end));
    }
    i = end;
    if (marker == 0xDA) {
      // Image data. Stop at the end marker so nothing appended after it survives.
      var e = i;
      while (e + 1 < b.length && !(b[e] == 0xFF && b[e + 1] == 0xD9)) {
        e++;
      }
      if (orientation != 1) out.add(_orientationOnly(orientation));
      keep.forEach(out.add);
      out
        ..add(Uint8List.sublistView(b, i, e))
        ..add([0xFF, 0xD9]);
      return out.takeBytes();
    }
  }
  return null;
}

/// Without this one tag, portrait photos would appear sideways.
int? _exifOrientation(Uint8List d) {
  if (d.length < 14 || String.fromCharCodes(d.sublist(0, 4)) != 'Exif') return null;
  final view = ByteData.sublistView(d, 6), e = view.getUint8(0) == 0x49 ? Endian.little : Endian.big;
  final ifd = view.getUint32(4, e);
  if (ifd + 2 > view.lengthInBytes) return null;
  for (var k = 0; k < view.getUint16(ifd, e); k++) {
    final at = ifd + 2 + k * 12;
    if (at + 12 > view.lengthInBytes) return null;
    if (view.getUint16(at, e) == 0x0112) {
      final v = view.getUint16(at + 8, e);
      return v >= 1 && v <= 8 ? v : null;
    }
  }
  return null;
}

List<int> _orientationOnly(int v) => [
  0xFF, 0xE1, 0, 34, 0x45, 0x78, 0x69, 0x66, 0, 0, 0x4D, 0x4D, 0, 42, 0, 0, 0, 8, //
  0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, v, 0, 0, 0, 0, 0, 0,
];

Uint8List? _stripPng(Uint8List b) {
  final out = BytesBuilder()..add(b.sublist(0, 8));
  for (var i = 8; i + 12 <= b.length;) {
    final end = i + 12 + ByteData.sublistView(b, i, i + 4).getUint32(0);
    if (end > b.length) return null;
    final type = String.fromCharCodes(b.sublist(i + 4, i + 8));
    if (!const {'eXIf', 'tEXt', 'zTXt', 'iTXt', 'tIME'}.contains(type)) out.add(b.sublist(i, end));
    if (type == 'IEND') return out.takeBytes();
    i = end;
  }
  return null;
}

/// Opens the camera and saves a clean copy. Null when the athlete backs out.
Future<File?> takePhoto(String id) async {
  final shot = await ImagePicker().pickImage(
    source: ImageSource.camera,
    maxWidth: 2048,
    maxHeight: 2048,
    imageQuality: 85,
  );
  return shot == null ? null : _keep(shot, id);
}

/// Android may close the app to make room for the camera. This returns the photo taken meanwhile.
Future<File?> lostPhoto(String id) async {
  if (!Platform.isAndroid) return null;
  final lost = (await ImagePicker().retrieveLostData()).files?.firstOrNull;
  return lost == null ? null : _keep(lost, id);
}

/// Saves a copy without metadata in the app's own storage. Null if the format is not supported.
Future<File?> _keep(XFile x, String id) async {
  final clean = stripMetadata(await x.readAsBytes());
  if (clean == null) return null;
  final dir = Directory(p.join((await getApplicationDocumentsDirectory()).path, 'photos'))..createSync(recursive: true);
  return File(p.join(dir.path, '$id.${clean[0] == 0x89 ? 'png' : 'jpg'}')).writeAsBytes(clean, flush: true);
}

/// Lets the athlete choose photos and saves clean copies the app controls.
Future<({List<File> files, int skipped})> pickPhotos({
  int limit = 8,
  bool avatar = false,
  required String Function() newId,
}) async {
  final size = avatar ? 512.0 : 2048.0;
  final picker = ImagePicker();
  final picked = avatar || limit < 2
      ? [?await picker.pickImage(source: ImageSource.gallery, maxWidth: size, maxHeight: size, imageQuality: 85)]
      : await picker.pickMultiImage(maxWidth: size, maxHeight: size, imageQuality: 85, limit: limit);
  final files = <File>[];
  var skipped = 0;
  for (final x in picked.take(limit)) {
    final file = await _keep(x, newId());
    file == null ? skipped++ : files.add(file);
  }
  return (files: files, skipped: skipped);
}
