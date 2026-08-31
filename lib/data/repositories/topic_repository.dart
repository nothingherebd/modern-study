import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/app_database.dart';
import '../models/subtopic.dart';
import '../models/topic.dart';

/// Study-progress snapshot for a main topic, derived live from its
/// subtopics rather than stored (spec §3, §59). Clamped so a data race
/// (e.g. required flag flipped mid-count) can never show >100% or <0%.
class TopicProgress {
  final int totalRequired;
  final int completedRequired;
  final int inProgress;

  const TopicProgress({
    required this.totalRequired,
    required this.completedRequired,
    required this.inProgress,
  });

  int get remaining => (totalRequired - completedRequired).clamp(0, totalRequired).toInt();

  double get fraction =>
      totalRequired == 0 ? 0.0 : (completedRequired / totalRequired).clamp(0.0, 1.0).toDouble();

  int get percent => (fraction * 100).round();

  bool get isFullyCompleted => totalRequired > 0 && completedRequired >= totalRequired;

  static const empty = TopicProgress(totalRequired: 0, completedRequired: 0, inProgress: 0);
}

class TopicRepository {
  final _uuid = const Uuid();
  Future<Database> get _db async => AppDatabase.instance.database;

  Future<List<Topic>> getBySubject(String subjectId,
      {bool includeArchived = false}) async {
    final db = await _db;
    final rows = await db.query(
      'topics',
      where: includeArchived
          ? 'subject_id = ?'
          : 'subject_id = ? AND archived = 0',
      whereArgs: [subjectId],
      orderBy: 'priority DESC, created_at ASC',
    );
    return rows.map(Topic.fromMap).toList();
  }

  Future<List<Topic>> getAll({bool includeArchived = false}) async {
    final db = await _db;
    final rows = await db.query(
      'topics',
      where: includeArchived ? null : 'archived = 0',
      orderBy: 'priority DESC, created_at ASC',
    );
    return rows.map(Topic.fromMap).toList();
  }

  Future<Topic?> getById(String id) async {
    final db = await _db;
    final rows = await db.query('topics', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    return Topic.fromMap(rows.first);
  }

  Future<Topic> create(Topic topic) async {
    if (topic.title.trim().isEmpty) {
      throw ArgumentError('Topic title cannot be empty');
    }
    final db = await _db;
    await db.insert('topics', topic.toMap());
    return topic;
  }

  Future<void> update(Topic topic) async {
    if (topic.title.trim().isEmpty) {
      throw ArgumentError('Topic title cannot be empty');
    }
    final db = await _db;
    await db.update('topics', topic.toMap(),
        where: 'id = ?', whereArgs: [topic.id]);
  }

  Future<void> archive(String id, {bool archived = true}) async {
    final db = await _db;
    await db.update('topics', {'archived': archived ? 1 : 0},
        where: 'id = ?', whereArgs: [id]);
  }

  /// Deletes a topic and everything nested under it — subtopics,
  /// performance records, schedules/history/progress, tasks — in one
  /// transaction.
  Future<void> deleteCascade(String id) async {
    await AppDatabase.instance.transaction((txn) async {
      await txn.delete('performance_records', where: 'topic_id = ?', whereArgs: [id]);
      await txn.delete('revision_progress', where: 'topic_id = ?', whereArgs: [id]);
      await txn.delete('daily_tasks', where: 'topic_id = ?', whereArgs: [id]);
      await txn.delete('revision_history', where: 'topic_id = ?', whereArgs: [id]);
      await txn.delete('revision_schedules', where: 'topic_id = ?', whereArgs: [id]);
      await txn.delete('focus_sessions', where: 'topic_id = ?', whereArgs: [id]);
      await txn.delete('subtopics', where: 'topic_id = ?', whereArgs: [id]);
      await txn.delete('topics', where: 'id = ?', whereArgs: [id]);
    });
  }

  /// Live progress for a main topic: completed-required / total-required
  /// subtopics (spec §2–3). Non-required (optional deeper) subtopics never
  /// affect the denominator.
  Future<TopicProgress> computeProgress(String topicId) async {
    final db = await _db;
    final rows = await db.query('subtopics',
        where: 'topic_id = ? AND archived = 0', whereArgs: [topicId]);
    final subtopics = rows.map(Subtopic.fromMap).toList();
    final required = subtopics.where((s) => s.required).toList();
    if (required.isEmpty) return TopicProgress.empty;
    final completed = required.where((s) => s.status.countsAsCompleted).length;
    final inProgress =
        required.where((s) => s.status == SubtopicStatus.inProgress).length;
    return TopicProgress(
      totalRequired: required.length,
      completedRequired: completed,
      inProgress: inProgress,
    );
  }

  /// Re-derives a topic's own status from its subtopic progress and
  /// persists it if it changed. Call this after any subtopic is added,
  /// completed, or reopened — including the §51 case where adding a new
  /// required subtopic to an already-completed topic must pull it back to
  /// in_progress without touching its historical revisions/performance.
  Future<Topic?> syncStatusFromSubtopics(String topicId) async {
    final topic = await getById(topicId);
    if (topic == null) return null;
    final progress = await computeProgress(topicId);

    TopicStatus newStatus;
    if (progress.totalRequired == 0) {
      newStatus = topic.status; // no subtopics yet — leave manual status alone
    } else if (progress.isFullyCompleted) {
      newStatus = topic.status == TopicStatus.mastered
          ? TopicStatus.mastered
          : TopicStatus.learned;
    } else if (progress.completedRequired > 0 || progress.inProgress > 0) {
      newStatus = TopicStatus.inProgress;
    } else {
      newStatus = TopicStatus.notStarted;
    }

    if (newStatus == topic.status) return topic;
    final updated = topic.copyWith(status: newStatus);
    await update(updated);
    return updated;
  }

  String newId() => _uuid.v4();
}
