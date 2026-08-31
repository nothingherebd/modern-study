/// A subtopic is the smallest unit the student actually studies and gets
/// assessed on. Its states are deliberately richer than a plain
/// not-started/done pair — "Completed" (finished studying) is not the same
/// claim as "Mastered" (reliably recalls it), per spec §1/§4/§5.
enum SubtopicStatus {
  notStarted,
  inProgress,
  completed,
  needsReview,
  weak,
  intensive,
  rigorous,
  mastered,
  archived,
}

extension SubtopicStatusX on SubtopicStatus {
  String get value => switch (this) {
        SubtopicStatus.notStarted => 'not_started',
        SubtopicStatus.inProgress => 'in_progress',
        SubtopicStatus.completed => 'completed',
        SubtopicStatus.needsReview => 'needs_review',
        SubtopicStatus.weak => 'weak',
        SubtopicStatus.intensive => 'intensive',
        SubtopicStatus.rigorous => 'rigorous',
        SubtopicStatus.mastered => 'mastered',
        SubtopicStatus.archived => 'archived',
      };

  String get label => switch (this) {
        SubtopicStatus.notStarted => 'Not Started',
        SubtopicStatus.inProgress => 'In Progress',
        SubtopicStatus.completed => 'Completed',
        SubtopicStatus.needsReview => 'Needs Review',
        SubtopicStatus.weak => 'Weak',
        SubtopicStatus.intensive => 'Intensive',
        SubtopicStatus.rigorous => 'Rigorous',
        SubtopicStatus.mastered => 'Mastered',
        SubtopicStatus.archived => 'Archived',
      };

  /// Whether this status counts as "finished studying" for the purpose of
  /// main-topic progress (spec §3). Weak/intensive/rigorous/needs-review
  /// are all post-completion mastery states, not "still studying" states —
  /// completing a topic doesn't get undone by a bad quiz result.
  bool get countsAsCompleted => this != SubtopicStatus.notStarted &&
      this != SubtopicStatus.inProgress &&
      this != SubtopicStatus.archived;

  static SubtopicStatus fromValue(String v) => SubtopicStatus.values.firstWhere(
        (e) => e.value == v,
        orElse: () => SubtopicStatus.notStarted,
      );
}

class Subtopic {
  final String id;
  final String topicId;
  final String title;
  final String? description;
  final String? notes;
  final int sortOrder;

  /// Whether this subtopic counts toward the parent topic's required
  /// progress denominator (spec §2 "required subtopics"). Optional deeper
  /// sections can be added without moving the completion goalposts.
  final bool required;

  final SubtopicStatus status;
  final int consecutiveSuccesses;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool archived;

  Subtopic({
    required this.id,
    required this.topicId,
    required this.title,
    this.description,
    this.notes,
    this.sortOrder = 0,
    this.required = true,
    this.status = SubtopicStatus.notStarted,
    this.consecutiveSuccesses = 0,
    required this.createdAt,
    required this.updatedAt,
    this.archived = false,
  });

  Subtopic copyWith({
    String? title,
    String? description,
    String? notes,
    int? sortOrder,
    bool? required,
    SubtopicStatus? status,
    int? consecutiveSuccesses,
    DateTime? updatedAt,
    bool? archived,
  }) {
    return Subtopic(
      id: id,
      topicId: topicId,
      title: title ?? this.title,
      description: description ?? this.description,
      notes: notes ?? this.notes,
      sortOrder: sortOrder ?? this.sortOrder,
      required: required ?? this.required,
      status: status ?? this.status,
      consecutiveSuccesses: consecutiveSuccesses ?? this.consecutiveSuccesses,
      createdAt: createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
      archived: archived ?? this.archived,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'topic_id': topicId,
        'title': title,
        'description': description,
        'notes': notes,
        'sort_order': sortOrder,
        'required': required ? 1 : 0,
        'status': status.value,
        'consecutive_successes': consecutiveSuccesses,
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
        'archived': archived ? 1 : 0,
      };

  factory Subtopic.fromMap(Map<String, Object?> map) => Subtopic(
        id: map['id'] as String,
        topicId: map['topic_id'] as String,
        title: map['title'] as String,
        description: map['description'] as String?,
        notes: map['notes'] as String?,
        sortOrder: map['sort_order'] as int? ?? 0,
        required: (map['required'] as int? ?? 1) == 1,
        status: SubtopicStatusX.fromValue(map['status'] as String),
        consecutiveSuccesses: map['consecutive_successes'] as int? ?? 0,
        createdAt:
            DateTime.fromMillisecondsSinceEpoch(map['created_at'] as int),
        updatedAt:
            DateTime.fromMillisecondsSinceEpoch(map['updated_at'] as int),
        archived: (map['archived'] as int) == 1,
      );
}
