/// A single immutable aggregate result — "32 correct out of 50" — for a
/// subject/topic and optionally a subtopic. This is the raw event the
/// entire mastery/revision/analytics system is derived from (spec §59).
/// Once created it is never edited; a mis-entry is deleted and re-entered,
/// never overwritten, so history stays honest.
class PerformanceRecord {
  final String id;
  final String subjectId;
  final String topicId;
  final String? subtopicId;
  final int correctCount;
  final int totalCount;
  final double accuracy; // 0..1, correctCount / totalCount at insert time
  final DateTime occurredAt;
  final String? source; // e.g. "BCS Question Bank", "Model Test"
  final String? sessionId; // groups a multi-topic question session (§7)
  final String? difficulty;
  final String? notes;
  final DateTime createdAt;

  PerformanceRecord({
    required this.id,
    required this.subjectId,
    required this.topicId,
    this.subtopicId,
    required this.correctCount,
    required this.totalCount,
    required this.accuracy,
    required this.occurredAt,
    this.source,
    this.sessionId,
    this.difficulty,
    this.notes,
    required this.createdAt,
  });

  /// Builds a record from raw counts, computing accuracy once at creation.
  /// Rejects nonsensical values (§57: correct=0, correct=total, negative,
  /// correct>total, total=0 all need to fail loudly rather than silently
  /// produce garbage analytics).
  factory PerformanceRecord.fromCounts({
    required String id,
    required String subjectId,
    required String topicId,
    String? subtopicId,
    required int correctCount,
    required int totalCount,
    DateTime? occurredAt,
    String? source,
    String? sessionId,
    String? difficulty,
    String? notes,
    DateTime? createdAt,
  }) {
    if (totalCount <= 0) {
      throw ArgumentError('total must be greater than zero');
    }
    if (correctCount < 0 || correctCount > totalCount) {
      throw ArgumentError('correct must be between 0 and total');
    }
    final now = DateTime.now();
    return PerformanceRecord(
      id: id,
      subjectId: subjectId,
      topicId: topicId,
      subtopicId: subtopicId,
      correctCount: correctCount,
      totalCount: totalCount,
      accuracy: correctCount / totalCount,
      occurredAt: occurredAt ?? now,
      source: source,
      sessionId: sessionId,
      difficulty: difficulty,
      notes: notes,
      createdAt: createdAt ?? now,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'subject_id': subjectId,
        'topic_id': topicId,
        'subtopic_id': subtopicId,
        'correct_count': correctCount,
        'total_count': totalCount,
        'accuracy': accuracy,
        'occurred_at': occurredAt.millisecondsSinceEpoch,
        'source': source,
        'session_id': sessionId,
        'difficulty': difficulty,
        'notes': notes,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  factory PerformanceRecord.fromMap(Map<String, Object?> map) =>
      PerformanceRecord(
        id: map['id'] as String,
        subjectId: map['subject_id'] as String,
        topicId: map['topic_id'] as String,
        subtopicId: map['subtopic_id'] as String?,
        correctCount: map['correct_count'] as int,
        totalCount: map['total_count'] as int,
        accuracy: (map['accuracy'] as num).toDouble(),
        occurredAt:
            DateTime.fromMillisecondsSinceEpoch(map['occurred_at'] as int),
        source: map['source'] as String?,
        sessionId: map['session_id'] as String?,
        difficulty: map['difficulty'] as String?,
        notes: map['notes'] as String?,
        createdAt:
            DateTime.fromMillisecondsSinceEpoch(map['created_at'] as int),
      );
}

/// A lightweight wrapper grouping several [PerformanceRecord]s entered in
/// one sitting (spec §7 "Question Session"), e.g. a 100-question mixed
/// paper logged as four topic-level splits.
class ScoreSession {
  final String id;
  final DateTime createdAt;
  final String? source;
  final String? notes;

  ScoreSession({
    required this.id,
    required this.createdAt,
    this.source,
    this.notes,
  });

  Map<String, Object?> toMap() => {
        'id': id,
        'created_at': createdAt.millisecondsSinceEpoch,
        'source': source,
        'notes': notes,
      };

  factory ScoreSession.fromMap(Map<String, Object?> map) => ScoreSession(
        id: map['id'] as String,
        createdAt:
            DateTime.fromMillisecondsSinceEpoch(map['created_at'] as int),
        source: map['source'] as String?,
        notes: map['notes'] as String?,
      );
}

/// Weighted aggregate over a set of [PerformanceRecord]s — always
/// SUM(correct)/SUM(total), never an average of per-record percentages
/// (spec §7, §57).
class AggregateAccuracy {
  final int correctCount;
  final int totalCount;
  final int attemptCount;

  const AggregateAccuracy({
    required this.correctCount,
    required this.totalCount,
    required this.attemptCount,
  });

  double get accuracy => totalCount == 0 ? 0 : correctCount / totalCount;

  static AggregateAccuracy fromRecords(List<PerformanceRecord> records) {
    var correct = 0;
    var total = 0;
    for (final r in records) {
      correct += r.correctCount;
      total += r.totalCount;
    }
    return AggregateAccuracy(
      correctCount: correct,
      totalCount: total,
      attemptCount: records.length,
    );
  }
}
