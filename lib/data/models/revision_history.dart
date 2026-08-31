enum RevisionResult { easy, good, difficult, forgotten }

extension RevisionResultX on RevisionResult {
  String get value => name;
  static RevisionResult? fromValue(String? v) {
    if (v == null) return null;
    return RevisionResult.values.where((e) => e.value == v).firstOrNull;
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

class RevisionHistoryEntry {
  final String id;
  final String topicId;
  final String? subtopicId;
  final String? scheduleId;
  final DateTime? scheduledAt;
  final DateTime? completedAt;
  final RevisionResult? result;

  /// Quantitative performance during this revision, if the student logged
  /// correct/total instead of (or alongside) a qualitative rating (§15).
  final int? correctCount;
  final int? totalCount;
  final String? intensity;
  final int durationSeconds;
  final String? notes;

  RevisionHistoryEntry({
    required this.id,
    required this.topicId,
    this.subtopicId,
    this.scheduleId,
    this.scheduledAt,
    this.completedAt,
    this.result,
    this.correctCount,
    this.totalCount,
    this.intensity,
    this.durationSeconds = 0,
    this.notes,
  });

  double? get accuracy =>
      (correctCount != null && totalCount != null && totalCount! > 0)
          ? correctCount! / totalCount!
          : null;

  Map<String, Object?> toMap() => {
        'id': id,
        'topic_id': topicId,
        'subtopic_id': subtopicId,
        'schedule_id': scheduleId,
        'scheduled_at': scheduledAt?.millisecondsSinceEpoch,
        'completed_at': completedAt?.millisecondsSinceEpoch,
        'result': result?.value,
        'correct_count': correctCount,
        'total_count': totalCount,
        'intensity': intensity,
        'duration_seconds': durationSeconds,
        'notes': notes,
      };

  factory RevisionHistoryEntry.fromMap(Map<String, Object?> map) =>
      RevisionHistoryEntry(
        id: map['id'] as String,
        topicId: map['topic_id'] as String,
        subtopicId: map['subtopic_id'] as String?,
        scheduleId: map['schedule_id'] as String?,
        scheduledAt: map['scheduled_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(map['scheduled_at'] as int),
        completedAt: map['completed_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(map['completed_at'] as int),
        result: RevisionResultX.fromValue(map['result'] as String?),
        correctCount: map['correct_count'] as int?,
        totalCount: map['total_count'] as int?,
        intensity: map['intensity'] as String?,
        durationSeconds: map['duration_seconds'] as int? ?? 0,
        notes: map['notes'] as String?,
      );
}

/// An in-progress whole-topic revision that was interrupted before every
/// section was covered (§27). One open row (completedAt == null) at a time
/// per topic; resuming continues it instead of starting over.
class RevisionProgress {
  final String id;
  final String topicId;
  final String? scheduleId;
  final int totalSections;
  final int completedSections;
  final DateTime startedAt;
  final DateTime? completedAt;

  RevisionProgress({
    required this.id,
    required this.topicId,
    this.scheduleId,
    required this.totalSections,
    this.completedSections = 0,
    required this.startedAt,
    this.completedAt,
  });

  bool get isComplete => completedSections >= totalSections;

  RevisionProgress copyWith({
    int? completedSections,
    DateTime? completedAt,
  }) =>
      RevisionProgress(
        id: id,
        topicId: topicId,
        scheduleId: scheduleId,
        totalSections: totalSections,
        completedSections: completedSections ?? this.completedSections,
        startedAt: startedAt,
        completedAt: completedAt ?? this.completedAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'topic_id': topicId,
        'schedule_id': scheduleId,
        'total_sections': totalSections,
        'completed_sections': completedSections,
        'started_at': startedAt.millisecondsSinceEpoch,
        'completed_at': completedAt?.millisecondsSinceEpoch,
      };

  factory RevisionProgress.fromMap(Map<String, Object?> map) =>
      RevisionProgress(
        id: map['id'] as String,
        topicId: map['topic_id'] as String,
        scheduleId: map['schedule_id'] as String?,
        totalSections: map['total_sections'] as int,
        completedSections: map['completed_sections'] as int? ?? 0,
        startedAt:
            DateTime.fromMillisecondsSinceEpoch(map['started_at'] as int),
        completedAt: map['completed_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(map['completed_at'] as int),
      );
}
