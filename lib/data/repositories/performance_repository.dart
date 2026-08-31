import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/app_database.dart';
import '../models/performance_record.dart';

class PerformanceRepository {
  final _uuid = const Uuid();
  Future<Database> get _db async => AppDatabase.instance.database;

  String newId() => _uuid.v4();

  Future<PerformanceRecord> create(PerformanceRecord record) async {
    final db = await _db;
    await db.insert('performance_records', record.toMap());
    return record;
  }

  /// Inserts several records as one atomic write — the "Question Session"
  /// / batch-logging flow (spec §7, §45) where one sitting produces scores
  /// for several topics at once.
  Future<List<PerformanceRecord>> createBatch(
      List<PerformanceRecord> records) async {
    await AppDatabase.instance.transaction((txn) async {
      for (final r in records) {
        await txn.insert('performance_records', r.toMap());
      }
    });
    return records;
  }

  Future<ScoreSession> createSession(ScoreSession session) async {
    final db = await _db;
    await db.insert('score_sessions', session.toMap());
    return session;
  }

  /// A mis-entry correction — deletes rather than edits, since records are
  /// immutable by design (spec §10).
  Future<void> delete(String id) async {
    final db = await _db;
    await db.delete('performance_records', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<PerformanceRecord>> getByTopic(String topicId,
      {int? limit}) async {
    final db = await _db;
    final rows = await db.query(
      'performance_records',
      where: 'topic_id = ?',
      whereArgs: [topicId],
      orderBy: 'occurred_at DESC',
      limit: limit,
    );
    return rows.map(PerformanceRecord.fromMap).toList();
  }

  Future<List<PerformanceRecord>> getBySubtopic(String subtopicId,
      {int? limit}) async {
    final db = await _db;
    final rows = await db.query(
      'performance_records',
      where: 'subtopic_id = ?',
      whereArgs: [subtopicId],
      orderBy: 'occurred_at DESC',
      limit: limit,
    );
    return rows.map(PerformanceRecord.fromMap).toList();
  }

  Future<List<PerformanceRecord>> getBySubject(String subjectId,
      {int? limit}) async {
    final db = await _db;
    final rows = await db.query(
      'performance_records',
      where: 'subject_id = ?',
      whereArgs: [subjectId],
      orderBy: 'occurred_at DESC',
      limit: limit,
    );
    return rows.map(PerformanceRecord.fromMap).toList();
  }

  Future<List<PerformanceRecord>> getBySession(String sessionId) async {
    final db = await _db;
    final rows = await db.query('performance_records',
        where: 'session_id = ?', whereArgs: [sessionId]);
    return rows.map(PerformanceRecord.fromMap).toList();
  }

  /// Weighted aggregate — SUM(correct)/SUM(total), never an average of
  /// per-record percentages (spec §7, §12, §57).
  Future<AggregateAccuracy> aggregateForTopic(String topicId) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT SUM(correct_count) c, SUM(total_count) t, COUNT(*) n '
      'FROM performance_records WHERE topic_id = ?',
      [topicId],
    );
    return _aggregateFromRow(rows.first);
  }

  Future<AggregateAccuracy> aggregateForSubtopic(String subtopicId) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT SUM(correct_count) c, SUM(total_count) t, COUNT(*) n '
      'FROM performance_records WHERE subtopic_id = ?',
      [subtopicId],
    );
    return _aggregateFromRow(rows.first);
  }

  Future<AggregateAccuracy> aggregateForSubject(String subjectId) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT SUM(correct_count) c, SUM(total_count) t, COUNT(*) n '
      'FROM performance_records WHERE subject_id = ?',
      [subjectId],
    );
    return _aggregateFromRow(rows.first);
  }

  /// The last [n] records for a topic or subtopic, oldest first — the
  /// shape trend analysis and "recent accuracy" need (spec §33, §34).
  Future<List<PerformanceRecord>> recentFor({
    String? topicId,
    String? subtopicId,
    int n = 10,
  }) async {
    assert(topicId != null || subtopicId != null);
    final db = await _db;
    final rows = await db.query(
      'performance_records',
      where: subtopicId != null ? 'subtopic_id = ?' : 'topic_id = ?',
      whereArgs: [subtopicId ?? topicId],
      orderBy: 'occurred_at DESC',
      limit: n,
    );
    return rows.map(PerformanceRecord.fromMap).toList().reversed.toList();
  }

  /// "Where you're losing marks" (spec §32) — every topic ranked by
  /// incorrect-answer volume, weighted-aggregated across all its records.
  Future<List<Map<String, Object?>>> weakestTopicsBySubject(
      String subjectId) async {
    final db = await _db;
    return db.rawQuery('''
      SELECT topic_id,
             SUM(correct_count) correct,
             SUM(total_count) total,
             SUM(total_count) - SUM(correct_count) incorrect,
             CAST(SUM(correct_count) AS REAL) / SUM(total_count) accuracy
      FROM performance_records
      WHERE subject_id = ?
      GROUP BY topic_id
      ORDER BY incorrect DESC
    ''', [subjectId]);
  }

  AggregateAccuracy _aggregateFromRow(Map<String, Object?> row) {
    return AggregateAccuracy(
      correctCount: (row['c'] as num?)?.toInt() ?? 0,
      totalCount: (row['t'] as num?)?.toInt() ?? 0,
      attemptCount: (row['n'] as num?)?.toInt() ?? 0,
    );
  }
}
