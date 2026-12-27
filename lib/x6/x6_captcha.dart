/// GoCaptcha click-order challenge used before domestic SMS send.
///
/// The main image coordinate space is 300 × 220. Widget tap coordinates
/// are mapped with `x = tapX × 300 / displayWidth` (same for y / 220).
library;

import 'dart:convert';
import 'dart:typed_data';

/// Native GoCaptcha image size.
const int x6CaptchaImageWidth = 300;
const int x6CaptchaImageHeight = 220;

/// One challenge from `GET /x6h/challenge`.
class X6CaptchaChallenge {
  const X6CaptchaChallenge({
    required this.key,
    required this.image,
    required this.thumb,
    required this.n,
  });

  final String key;
  final String image;
  final String thumb;
  final int n;

  static X6CaptchaChallenge? fromJson(Object? json) {
    if (json is! Map) return null;
    final key = json['key'];
    final image = json['image'];
    final thumb = json['thumb'];
    final n = json['n'];
    if (key is! String || key.isEmpty) return null;
    if (image is! String || image.isEmpty) return null;
    if (thumb is! String || thumb.isEmpty) return null;
    final count = n is num ? n.toInt() : int.tryParse('$n');
    if (count == null || count <= 0) return null;
    return X6CaptchaChallenge(
      key: key,
      image: image,
      thumb: thumb,
      n: count,
    );
  }
}

/// Map a tap on the rendered main image into the 300 × 220 space.
/// [displayWidth] / [displayHeight] are the laid-out widget size.
({int x, int y}) x6MapCaptchaTap({
  required double tapX,
  required double tapY,
  required double displayWidth,
  required double displayHeight,
}) {
  if (displayWidth <= 0 || displayHeight <= 0) {
    return (x: 0, y: 0);
  }
  final x = (tapX * x6CaptchaImageWidth / displayWidth).round();
  final y = (tapY * x6CaptchaImageHeight / displayHeight).round();
  return (x: x, y: y);
}

/// Flatten tap points to `[x1, y1, x2, y2, …]` as `/x6h/verify` expects.
List<int> x6CaptchaDots(List<({int x, int y})> points) => [
  for (final p in points) ...[p.x, p.y],
];

/// Decode a `data:image/…;base64,…` URI (or a raw base64 payload).
Uint8List? x6DecodeDataUri(String raw) {
  var payload = raw.trim();
  final comma = payload.indexOf(',');
  if (payload.startsWith('data:') && comma >= 0) {
    payload = payload.substring(comma + 1);
  }
  try {
    return base64Decode(payload);
  } on FormatException {
    return null;
  }
}
