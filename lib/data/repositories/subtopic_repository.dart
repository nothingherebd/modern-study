import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/app_database.dart';
import '../models/subtopic.dart';

class SubtopicRepository {
  final _uuid = const Uuid();
  Future<Database> get _db async => AppDatabase.instance.database;

  Future<List<Subtopic>> getByTopic(String topicId,
      {bool includeArchived = false}) async {
    final db = await _db;
    final rows = await db.query(
      'subtopics',
      where: includeArchived ? 'topic_id = ?' : 'topic_id = ? AND archived = 0',
      whereArgs: [topicId],
      orderBy: 'sort_order ASC, created_at ASC',
    );
    return rows.map(Subtopic.fromMap).toList();
  }

  Future<Subtopic?> getById(String id) async {
    final db = await _db;
    final rows = await db.query('subtopics', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    return Subtopic.fromMap(rows.first);
  }

  Future<Subtopic> create(Subtopic subtopic) async {
    if (subtopic.title.trim().isEmpty) {
      throw ArgumentError('Subtopic title cannot be empty');
    }
    final db = await _db;
    await db.insert('subtopics', subtopic.toMap());
    return subtopic;
  }

  Future<void> update(Subtopic subtopic) async {
    if (subtopic.title.trim().isEmpty) {
      throw ArgumentError('Subtopic title cannot be empty');
    }
    final db = await _db;
    await db.update('subtopics', subtopic.toMap(),
        where: 'id = ?', whereArgs: [subtopic.id]);
  }

  Future<void> archive(String id, {bool archived = true}) async {
    final db = await _db;
    await db.update('subtopics', {'archived': archived ? 1 : 0},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteCascade(String id) async {
    await AppDatabase.instance.transaction((txn) async {
      await txn.delete('performance_records',
          where: 'subtopic_id = ?', whereArgs: [id]);
      await txn.delete('revision_history',
          where: 'subtopic_id = ?', whereArgs: [id]);
      await txn.delete('revision_schedules',
          where: 'subtopic_id = ?', whereArgs: [id]);
      await txn.delete('subtopics', where: 'id = ?', whereArgs: [id]);
    });
  }

  /// Persists a new order for a set of sibling subtopics (drag-to-reorder,
  /// spec §2). Runs as one transaction so a partial reorder can't leave
  /// duplicate/gapped sort_order values.
  Future<void> reorder(List<String> orderedIds) async {
    await AppDatabase.instance.transaction((txn) async {
      for (var i = 0; i < orderedIds.length; i++) {
        await txn.update('subtopics', {'sort_order': i},
            where: 'id = ?', whereArgs: [orderedIds[i]]);
      }
    });
  }

  String newId() => _uuid.v4();
}
