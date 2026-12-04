import 'package:xml/xml.dart';

import '../../models/data_models/activity.dart';
import 'calories.dart';
import 'geo.dart';

/// Nhập tệp GPX/TCX (hàm thuần, không I/O). Chỉ dùng dữ liệu có trong tệp: điểm thiếu giờ hoặc tọa độ sai bị bỏ,
/// không nội suy, không bịa pace/calo (calo chỉ ước tính khi có cân nặng, ghi rõ model).

/// Lỗi đọc tệp. [code] là khóa để UI chọn chuỗi dịch.
class TrackImportException implements Exception {
  const TrackImportException(this.code);
  final TrackImportError code;
  @override
  String toString() => 'TrackImportException(${code.name})';
}

enum TrackImportError { notXml, unsupported, noPoints, tooShort, tooLarge }

class ImportPoint {
  const ImportPoint({required this.t, required this.lat, required this.lon, this.altitudeM});
  final int t;
  final double lat;
  final double lon;
  final double? altitudeM;
}

class ImportedTrack {
  const ImportedTrack({required this.type, required this.segments, this.name});
  final ActivityType type;
  final String? name;

  /// Mỗi segment là một đoạn liên tục (`trkseg` / `Track`), điểm đã sắp theo thời gian.
  final List<List<ImportPoint>> segments;

  int get pointCount => segments.fold(0, (n, s) => n + s.length);
}

/// Giới hạn chống tệp quá lớn làm treo máy (≈ 24 giờ ở 1 điểm/giây).
const maxImportPoints = 100000;

/// Khoảng trống giữa hai điểm liên tiếp lớn hơn mức này coi là tạm dừng (không tính vào moving time).
const importPauseGapMs = 60000;

/// Quãng đường tối thiểu để lưu thành hoạt động (khớp ngưỡng hiển thị pace).
const importMinDistanceM = 10.0;

ImportedTrack parseTrackFile(String content) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(content);
  } on XmlException {
    throw const TrackImportException(TrackImportError.notXml);
  }
  final root = doc.rootElement.name.local.toLowerCase();
  final track = switch (root) {
    'gpx' => _parseGpx(doc.rootElement),
    'trainingcenterdatabase' => _parseTcx(doc.rootElement),
    _ => throw const TrackImportException(TrackImportError.unsupported),
  };
  if (track.pointCount == 0) throw const TrackImportException(TrackImportError.noPoints);
  if (track.pointCount > maxImportPoints) throw const TrackImportException(TrackImportError.tooLarge);
  return track;
}

Iterable<XmlElement> _children(XmlElement e, String name) => e.childElements.where((c) => c.name.local == name);

XmlElement? _child(XmlElement e, String name) {
  for (final c in e.childElements) {
    if (c.name.local == name) return c;
  }
  return null;
}

String? _text(XmlElement e, String name) => _child(e, name)?.innerText.trim();

int? _parseTime(String? s) {
  if (s == null || s.isEmpty) return null;
  final d = DateTime.tryParse(s);
  return d?.toUtc().millisecondsSinceEpoch;
}

bool _validCoord(double? lat, double? lon) => lat != null && lon != null && lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180 && !(lat == 0 && lon == 0);

ImportPoint? _point({required double? lat, required double? lon, required String? time, required String? ele}) {
  final t = _parseTime(time);
  if (t == null || !_validCoord(lat, lon)) return null;
  return ImportPoint(t: t, lat: lat!, lon: lon!, altitudeM: ele == null ? null : double.tryParse(ele));
}

List<ImportPoint> _sorted(List<ImportPoint> pts) {
  final out = [...pts]..sort((a, b) => a.t.compareTo(b.t));
  // Bỏ điểm trùng thời điểm (giữ điểm đầu tiên) để không có khoảng thời gian 0.
  final dedup = <ImportPoint>[];
  for (final p in out) {
    if (dedup.isEmpty || p.t != dedup.last.t) dedup.add(p);
  }
  return dedup;
}

ActivityType _gpxType(String? raw) {
  final t = (raw ?? '').toLowerCase();
  if (t.contains('walk') || t.contains('hik')) return ActivityType.walk;
  if (t.contains('bik') || t.contains('cycl') || t.contains('ride')) return ActivityType.bike;
  return ActivityType.run;
}

ImportedTrack _parseGpx(XmlElement gpx) {
  final segments = <List<ImportPoint>>[];
  String? name;
  String? type;
  for (final trk in _children(gpx, 'trk')) {
    name ??= _text(trk, 'name');
    type ??= _text(trk, 'type');
    for (final seg in _children(trk, 'trkseg')) {
      final pts = <ImportPoint>[];
      for (final pt in _children(seg, 'trkpt')) {
        final p = _point(
          lat: double.tryParse(pt.getAttribute('lat') ?? ''),
          lon: double.tryParse(pt.getAttribute('lon') ?? ''),
          time: _text(pt, 'time'),
          ele: _text(pt, 'ele'),
        );
        if (p != null) pts.add(p);
      }
      final s = _sorted(pts);
      if (s.isNotEmpty) segments.add(s);
    }
  }
  final meta = _child(gpx, 'metadata');
  name ??= meta == null ? null : _text(meta, 'name');
  return ImportedTrack(type: _gpxType(type), name: (name == null || name.isEmpty) ? null : name, segments: segments);
}

ImportedTrack _parseTcx(XmlElement tcx) {
  final segments = <List<ImportPoint>>[];
  String? sport;
  for (final activities in _children(tcx, 'Activities')) {
    for (final act in _children(activities, 'Activity')) {
      sport ??= act.getAttribute('Sport');
      for (final lap in _children(act, 'Lap')) {
        for (final track in _children(lap, 'Track')) {
          final pts = <ImportPoint>[];
          for (final tp in _children(track, 'Trackpoint')) {
            final pos = _child(tp, 'Position');
            if (pos == null) continue; // điểm không có vị trí (chỉ nhịp tim...) bỏ qua
            final p = _point(
              lat: double.tryParse(_text(pos, 'LatitudeDegrees') ?? ''),
              lon: double.tryParse(_text(pos, 'LongitudeDegrees') ?? ''),
              time: _text(tp, 'Time'),
              ele: _text(tp, 'AltitudeMeters'),
            );
            if (p != null) pts.add(p);
          }
          final s = _sorted(pts);
          if (s.isNotEmpty) segments.add(s);
        }
      }
    }
  }
  return ImportedTrack(type: _gpxType(sport), segments: segments);
}

/// Hoạt động + segment + điểm dựng từ [track]; chưa ghi DB. Ném [TrackImportException.tooShort] nếu quãng quá ngắn.
class ImportedActivity {
  const ImportedActivity({required this.activity, required this.segments, required this.points});
  final Activity activity;
  final List<TrackSegment> segments;
  final List<TrackPoint> points;
}

ImportedActivity buildImportedActivity({
  required ImportedTrack track,
  required String ownerId,
  required String activityId,
  required String Function() newSegmentId,
  required String tzId,
  required int tzOffsetMin,
  required int nowMs,
  required String fallbackTitle,
  double? weightKg,
}) {
  var distance = 0.0;
  var moving = 0;
  final segments = <TrackSegment>[];
  final points = <TrackPoint>[];
  var seq = 0;
  for (var si = 0; si < track.segments.length; si++) {
    final pts = track.segments[si];
    final segId = newSegmentId();
    segments.add(
      TrackSegment(
        id: segId,
        activityId: activityId,
        seq: si,
        startedAt: pts.first.t,
        endedAt: pts.last.t,
        reason: si == 0 ? SegmentReason.start : SegmentReason.gpsGap,
      ),
    );
    for (var i = 0; i < pts.length; i++) {
      final p = pts[i];
      if (i > 0) {
        final q = pts[i - 1];
        final dt = p.t - q.t;
        distance += haversineM(q.lat, q.lon, p.lat, p.lon);
        if (dt <= importPauseGapMs) moving += dt;
      }
      points.add(TrackPoint(activityId: activityId, segmentId: segId, seq: seq++, t: p.t, lat: p.lat, lon: p.lon, altitudeM: p.altitudeM));
    }
  }
  if (distance < importMinDistanceM || moving <= 0) throw const TrackImportException(TrackImportError.tooShort);
  final startedAt = track.segments.first.first.t;
  final endedAt = track.segments.last.last.t;
  final kcal = estimateCalories(type: track.type, weightKg: weightKg, movingMs: moving, distanceM: distance);
  final activity = Activity(
    id: activityId,
    ownerId: ownerId,
    type: track.type,
    status: ActivityStatus.saved,
    startedAt: startedAt,
    endedAt: endedAt,
    tzId: tzId,
    tzOffsetMin: tzOffsetMin,
    distanceM: distance,
    movingMs: moving,
    elapsedMs: endedAt - startedAt,
    avgPaceSecPerKm: (moving / 1000) / (distance / 1000),
    caloriesKcal: kcal,
    calorieModel: kcal == null ? null : calorieModelId,
    weightKgUsed: kcal == null ? null : weightKg,
    title: (track.name == null || track.name!.trim().isEmpty) ? fallbackTitle : track.name!.trim(),
    hasGps: true,
    distanceSource: DistanceSource.imported,
    createdAt: nowMs,
    updatedAt: nowMs,
  );
  return ImportedActivity(activity: activity, segments: segments, points: points);
}
