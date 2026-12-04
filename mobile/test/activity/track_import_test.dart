import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:stride/models/data_models/activity.dart';
import 'package:stride/repository/activity_repository.dart';
import 'package:stride/services/storage/app_database.dart';
import 'package:stride/utils/calc/group_eligibility.dart';
import 'package:stride/utils/calc/track_import.dart';
import 'package:stride/utils/clock.dart';

String _gpx({String type = 'running', String body = ''}) =>
    '''<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="x" xmlns="http://www.topografix.com/GPX/1/1">
  <metadata><name>Sáng chạy</name></metadata>
  <trk><name>Sáng chạy</name><type>$type</type>$body</trk>
</gpx>''';

// ~111 m mỗi 0,001° vĩ độ, mỗi điểm cách nhau 30 giây.
String _seg(int count, {int startSec = 0, double lat0 = 21.0, String? skipTimeAt}) {
  final b = StringBuffer('<trkseg>');
  for (var i = 0; i < count; i++) {
    final t = DateTime.utc(2026, 11, 1, 6, 0, 0).add(Duration(seconds: startSec + i * 30)).toIso8601String();
    final lat = (lat0 + i * 0.001).toStringAsFixed(6);
    b.write('<trkpt lat="$lat" lon="105.800000"><ele>12.5</ele>${skipTimeAt == '$i' ? '' : '<time>$t</time>'}</trkpt>');
  }
  b.write('</trkseg>');
  return b.toString();
}

void main() {
  sqfliteFfiInit();

  group('parseTrackFile GPX', () {
    test('đọc điểm, loại chạy, tên', () {
      final t = parseTrackFile(_gpx(body: _seg(5)));
      expect(t.type, ActivityType.run);
      expect(t.name, 'Sáng chạy');
      expect(t.segments, hasLength(1));
      expect(t.pointCount, 5);
      expect(t.segments.first.first.altitudeM, 12.5);
    });

    test('loại đi bộ và xe đạp theo <type>', () {
      expect(parseTrackFile(_gpx(type: 'walking', body: _seg(3))).type, ActivityType.walk);
      expect(parseTrackFile(_gpx(type: 'hiking', body: _seg(3))).type, ActivityType.walk);
      expect(parseTrackFile(_gpx(type: 'cycling', body: _seg(3))).type, ActivityType.bike);
    });

    test('điểm thiếu giờ bị bỏ, không bịa giờ', () {
      final t = parseTrackFile(_gpx(body: _seg(5, skipTimeAt: '2')));
      expect(t.pointCount, 4);
    });

    test('tọa độ sai (ngoài miền, 0/0) bị bỏ', () {
      final body =
          '<trkseg><trkpt lat="95" lon="10"><time>2026-11-01T06:00:00Z</time></trkpt>'
          '<trkpt lat="0" lon="0"><time>2026-11-01T06:00:10Z</time></trkpt>'
          '<trkpt lat="21" lon="105"><time>2026-11-01T06:00:20Z</time></trkpt></trkseg>';
      expect(parseTrackFile(_gpx(body: body)).pointCount, 1);
    });

    test('điểm sai thứ tự được sắp lại, trùng giờ chỉ giữ một', () {
      final body =
          '<trkseg><trkpt lat="21.001" lon="105"><time>2026-11-01T06:00:30Z</time></trkpt>'
          '<trkpt lat="21.000" lon="105"><time>2026-11-01T06:00:00Z</time></trkpt>'
          '<trkpt lat="21.002" lon="105"><time>2026-11-01T06:00:30Z</time></trkpt></trkseg>';
      final s = parseTrackFile(_gpx(body: body)).segments.single;
      expect(s, hasLength(2));
      expect(s.first.t < s.last.t, isTrue);
    });

    test('hai trkseg thành hai segment', () {
      final t = parseTrackFile(_gpx(body: _seg(3) + _seg(3, startSec: 600, lat0: 21.01)));
      expect(t.segments, hasLength(2));
    });

    test('lỗi: không phải XML, sai định dạng, không có điểm', () {
      expect(() => parseTrackFile('không phải xml'), throwsA(isA<TrackImportException>().having((e) => e.code, 'code', TrackImportError.notXml)));
      expect(() => parseTrackFile('<html></html>'), throwsA(isA<TrackImportException>().having((e) => e.code, 'code', TrackImportError.unsupported)));
      expect(() => parseTrackFile(_gpx()), throwsA(isA<TrackImportException>().having((e) => e.code, 'code', TrackImportError.noPoints)));
    });

    test('mọi lỗi có khóa chuỗi riêng', () {
      // importErrorKey nằm ở controller; ở đây chỉ bảo đảm enum không bị thêm mà quên chuỗi (kiểm ở strings_xml_test).
      expect(TrackImportError.values, hasLength(5));
    });
  });

  group('parseTrackFile TCX', () {
    const tcx = '''<?xml version="1.0" encoding="UTF-8"?>
<TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenter/v2">
  <Activities><Activity Sport="Biking"><Id>2026-11-01T06:00:00Z</Id>
    <Lap StartTime="2026-11-01T06:00:00Z"><Track>
      <Trackpoint><Time>2026-11-01T06:00:00Z</Time><Position><LatitudeDegrees>21.000</LatitudeDegrees><LongitudeDegrees>105.8</LongitudeDegrees></Position><AltitudeMeters>10</AltitudeMeters></Trackpoint>
      <Trackpoint><Time>2026-11-01T06:00:10Z</Time><HeartRateBpm><Value>120</Value></HeartRateBpm></Trackpoint>
      <Trackpoint><Time>2026-11-01T06:00:30Z</Time><Position><LatitudeDegrees>21.001</LatitudeDegrees><LongitudeDegrees>105.8</LongitudeDegrees></Position></Trackpoint>
    </Track></Lap>
  </Activity></Activities>
</TrainingCenterDatabase>''';

    test('đọc Sport và bỏ điểm không có vị trí', () {
      final t = parseTrackFile(tcx);
      expect(t.type, ActivityType.bike);
      expect(t.pointCount, 2);
      expect(t.segments.single.first.altitudeM, 10);
    });
  });

  group('buildImportedActivity', () {
    var n = 0;
    ImportedActivity build(ImportedTrack t, {double? weight}) => buildImportedActivity(
      track: t,
      ownerId: 'o',
      activityId: 'a1',
      newSegmentId: () => 's${n++}',
      tzId: 'UTC',
      tzOffsetMin: 0,
      nowMs: 1000,
      fallbackTitle: 'file',
      weightKg: weight,
    );

    test('tính quãng đường, moving time và pace từ chính các điểm', () {
      final r = build(parseTrackFile(_gpx(body: _seg(11))), weight: 70);
      // 10 đoạn x ~111 m, 10 x 30 s = 300 s.
      expect(r.activity.distanceM, closeTo(1112, 5));
      expect(r.activity.movingMs, 300000);
      expect(r.activity.elapsedMs, 300000);
      expect(r.activity.avgPaceSecPerKm, closeTo(300 / 1.112, 2));
      expect(r.activity.hasGps, isTrue);
      expect(r.activity.status, ActivityStatus.saved);
      expect(r.activity.privacy, Privacy.onlyMe);
      expect(r.activity.caloriesKcal, isNotNull);
      expect(r.points.map((p) => p.seq), List.generate(11, (i) => i));
    });

    test('không có cân nặng thì không ước tính calo (không dùng cân nặng mẫu)', () {
      final r = build(parseTrackFile(_gpx(body: _seg(11))));
      expect(r.activity.caloriesKcal, isNull);
      expect(r.activity.weightKgUsed, isNull);
      expect(r.activity.calorieModel, isNull);
    });

    test('khoảng trống > 60 s là tạm dừng, không cộng vào moving time và không nối quãng đường giữa segment', () {
      final t = parseTrackFile(_gpx(body: _seg(6) + _seg(6, startSec: 3600, lat0: 21.5)));
      final r = build(t);
      expect(r.segments, hasLength(2));
      expect(r.segments[1].reason, SegmentReason.gpsGap);
      expect(r.activity.movingMs, 2 * 5 * 30000);
      expect(r.activity.distanceM, closeTo(2 * 5 * 111.2, 10));
      expect(r.activity.elapsedMs, greaterThan(3600000));
    });

    test('quãng quá ngắn bị từ chối', () {
      final t = parseTrackFile(
        _gpx(
          body: '<trkseg><trkpt lat="21" lon="105"><time>2026-11-01T06:00:00Z</time></trkpt><trkpt lat="21.00001" lon="105"><time>2026-11-01T06:00:30Z</time></trkpt></trkseg>',
        ),
      );
      expect(() => build(t), throwsA(isA<TrackImportException>().having((e) => e.code, 'code', TrackImportError.tooShort)));
    });

    test('nguồn imported: không tính cho chuỗi/nhóm/thử thách (không xác minh được GPS thật), kể cả khi công khai', () {
      final a = build(parseTrackFile(_gpx(body: _seg(40)))).activity;
      expect(a.distanceSource, DistanceSource.imported);
      expect(a.distanceM, greaterThan(1000));
      expect(streakIneligibility(a), IneligibleReason.noGps);
      expect(groupIneligibility(a.copyWith(privacy: Privacy.public)), IneligibleReason.noGps);
    });

    test('tiêu đề dùng tên trong tệp, thiếu thì dùng tên dự phòng', () {
      final withName = build(parseTrackFile(_gpx(body: _seg(5))));
      expect(withName.activity.title, 'Sáng chạy');
      const noName =
          '<gpx version="1.1"><trk><trkseg><trkpt lat="21" lon="105"><time>2026-11-01T06:00:00Z</time></trkpt><trkpt lat="21.001" lon="105"><time>2026-11-01T06:00:30Z</time></trkpt></trkseg></trk></gpx>';
      expect(build(parseTrackFile(noName)).activity.title, 'file');
    });
  });

  group('ActivityRepository.importActivity', () {
    late AppDatabase db;
    late ActivityRepository repo;

    setUp(() async {
      db = await AppDatabase.open(name: inMemoryDatabasePath, factory: databaseFactoryFfi);
      repo = ActivityRepository(db, FakeClock(DateTime(2026, 11, 2).millisecondsSinceEpoch));
    });
    tearDown(() => db.close());

    ImportedActivity make() => buildImportedActivity(
      track: parseTrackFile(_gpx(body: _seg(11))),
      ownerId: 'o',
      activityId: 'imp1',
      newSegmentId: () => 'seg${DateTime.now().microsecondsSinceEpoch}',
      tzId: 'UTC',
      tzOffsetMin: 0,
      nowMs: 1,
      fallbackTitle: 'f',
    );

    test('ghi activity + segment + điểm + một outbox upsert trong một lần', () async {
      final m = make();
      final saved = await repo.importActivity(m.activity, m.segments, m.points);
      expect(saved.syncState, SyncState.pending);
      expect((await db.db.query('activities')).single['id'], 'imp1');
      expect(await db.db.query('track_points'), hasLength(11));
      expect(await db.db.query('track_segments'), hasLength(1));
      final ops = await db.db.query('sync_outbox');
      expect(ops, hasLength(1));
      expect(ops.single['entity_id'], 'imp1');
    });

    test('phát hiện nhập trùng theo thời điểm bắt đầu; hoạt động đã xóa thì không tính', () async {
      final m = make();
      expect(await repo.hasActivityStartedAt('o', m.activity.startedAt), isFalse);
      await repo.importActivity(m.activity, m.segments, m.points);
      expect(await repo.hasActivityStartedAt('o', m.activity.startedAt), isTrue);
      expect(await repo.hasActivityStartedAt('khac', m.activity.startedAt), isFalse);
      await repo.deleteActivity('o', 'imp1');
      expect(await repo.hasActivityStartedAt('o', m.activity.startedAt), isFalse);
    });

    test('lỗi giữa chừng không để lại bản ghi dở (rollback)', () async {
      final m = make();
      final dupSeg = [m.segments.first, m.segments.first]; // trùng khóa chính → ném lỗi
      await expectLater(repo.importActivity(m.activity, dupSeg, m.points), throwsA(anything));
      expect(await db.db.query('activities'), isEmpty);
      expect(await db.db.query('track_points'), isEmpty);
      expect(await db.db.query('sync_outbox'), isEmpty);
    });
  });
}
