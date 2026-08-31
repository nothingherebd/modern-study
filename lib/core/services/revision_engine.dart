import 'package:uuid/uuid.dart';
import '../../data/models/revision_history.dart';
import '../../data/models/revision_schedule.dart';
import '../../data/models/topic.dart';
import '../../data/repositories/revision_repository.dart';
import 'mastery_service.dart';

/// Turns "study this topic, then revise it on this cadence" into concrete
/// scheduled dates. Kept separate from the repository so the scheduling
/// math (which is the part likely to grow adaptive/SRS logic later) isn't
/// tangled up with SQL.
///
/// Two kinds of schedule live here side by side (spec §22):
/// - one whole-topic schedule per main topic (scope == topic)
/// - zero or more weak-section schedules per topic (scope == subtopic),
///   one per subtopic that's earned focused/intensive/rigorous attention
/// Completing/advancing one never touches the other.
class RevisionEngine {
  final RevisionRepository repository;
  final MasteryService masteryService;
  final _uuid = const Uuid();

  RevisionEngine(this.repository, this.masteryService);

  static const defaultStages = [1, 3, 7, 14, 30, 60, 120];

  /// Creates a new schedule for a topic starting from [firstRevisionDate].
  Future<RevisionSchedule> createSchedule({
    required String topicId,
    required DateTime firstRevisionDate,
    List<int> intervalStages = defaultStages,
    String intervalType = 'custom',
  }) async {
    final stages = intervalStages.where((d) => d > 0).toList();
    final safeStages = stages.isEmpty ? defaultStages : stages;

    final schedule = RevisionSchedule(
      id: _uuid.v4(),
      topicId: topicId,
      scope: RevisionScope.topic,
      intervalType: intervalType,
      intervalStages: safeStages,
      currentStage: 0,
      nextRevisionAt: firstRevisionDate,
      enabled: true,
    );
    return repository.create(schedule);
  }

  /// Preview of upcoming revision dates for display in the Study editor
  /// (e.g. "30 Aug -> 2 Sep -> 5 Sep -> 8 Sep"), without touching the
  /// database.
  List<DateTime> previewDates(DateTime start, List<int> stages, {int count = 4}) {
    final dates = <DateTime>[];
    var cursor = DateTime(start.year, start.month, start.day);
    dates.add(cursor);
    for (var i = 0; i < count - 1 && i < stages.length; i++) {
      cursor = cursor.add(Duration(days: stages[i]));
      dates.add(cursor);
    }
    return dates;
  }

  Future<void> completeRevision({
    required RevisionSchedule schedule,
    required String topicId,
    String? taskId,
    RevisionResult? result,
    int? correctCount,
    int? totalCount,
    int durationSeconds = 0,
    String? notes,
  }) {
    return repository.completeRevision(
      schedule: schedule,
      topicId: topicId,
      taskId: taskId,
      result: result,
      correctCount: correctCount,
      totalCount: totalCount,
      durationSeconds: durationSeconds,
      notes: notes,
    );
  }

  Future<void> pause(RevisionSchedule schedule) =>
      repository.update(schedule.copyWith(enabled: false));

  Future<void> resume(RevisionSchedule schedule) =>
      repository.update(schedule.copyWith(enabled: true));

  // --- Whole-topic revision (spec §13-14) ---

  /// Call once every required subtopic under a topic is completed. Creates
  /// the single whole-topic schedule if one doesn't already exist; returns
  /// the existing one otherwise (idempotent — safe to call repeatedly as
  /// subtopics get marked done).
  Future<RevisionSchedule> ensureWholeTopicRevision({
    required String topicId,
    DateTime? firstRevisionDate,
    List<int> intervalStages = defaultStages,
  }) async {
    final existing = await repository.getWholeTopicSchedule(topicId);
    if (existing != null) return existing;
    return createSchedule(
      topicId: topicId,
      firstRevisionDate: firstRevisionDate ?? DateTime.now(),
      intervalStages: intervalStages,
    );
  }

  /// Strong / Needs Attention / Unassessed groupings for whole-topic
  /// revision (§14), generated live from performance data.
  Future<RevisionGroups> revisionGroups(String topicId) =>
      masteryService.revisionGroupsForTopic(topicId);

  // --- Weak-section (focused/intensive/rigorous) schedules (§18, §22-23) ---

  List<int> intervalsForIntensity(RevisionIntensity intensity) => switch (intensity) {
        RevisionIntensity.normal => defaultStages,
        RevisionIntensity.focused => const [1, 2, 4, 8, 16, 30],
        RevisionIntensity.intensive => const [1, 1, 2, 4, 8, 16],
        RevisionIntensity.rigorous => const [1, 1, 1, 2, 4, 8],
      };

  /// Creates or re-tunes the standalone schedule for one weak subtopic.
  /// Runs independently of the topic's whole-topic schedule (§22) — never
  /// deletes or resets it.
  Future<RevisionSchedule> ensureWeakSectionSchedule({
    required String topicId,
    required String subtopicId,
    required RevisionIntensity intensity,
  }) async {
    final existing = await repository.getScheduleForSubtopic(subtopicId);
    final stages = intervalsForIntensity(intensity);
    if (existing != null) {
      final updated = existing.copyWith(
        intensity: intensity,
        intervalStages: stages,
      );
      await repository.update(updated);
      return updated;
    }
    final schedule = RevisionSchedule(
      id: _uuid.v4(),
      topicId: topicId,
      subtopicId: subtopicId,
      scope: RevisionScope.subtopic,
      intensity: intensity,
      intervalStages: stages,
      currentStage: 0,
      nextRevisionAt: DateTime.now(),
      enabled: true,
    );
    return repository.create(schedule);
  }

  /// A weak subtopic no longer needs its own focused schedule (recovered
  /// to strong) — disable rather than delete, so its revision history
  /// survives.
  Future<void> retireWeakSectionSchedule(String subtopicId) async {
    final existing = await repository.getScheduleForSubtopic(subtopicId);
    if (existing == null) return;
    await repository.update(existing.copyWith(enabled: false));
  }

  // --- Adaptive next-date (spec §20) ---

  /// Combines mastery, failure history, consecutive success, recency and
  /// exam priority into a revision intensity and a next date. Poor
  /// performance shortens the interval; strong, consistent recall
  /// lengthens it.
  ({RevisionIntensity intensity, DateTime nextDate}) computeAdaptiveNext({
    required RevisionSchedule schedule,
    required MasterySummary mastery,
    TopicPriority priority = TopicPriority.medium,
    bool wasOverdue = false,
  }) {
    RevisionIntensity intensity;
    if (mastery.failureCount >= 3 || mastery.forgettingRisk == ForgettingRisk.high) {
      intensity = RevisionIntensity.rigorous;
    } else if (mastery.isWeak) {
      intensity = RevisionIntensity.intensive;
    } else if (mastery.trend == TrendDirection.declining) {
      intensity = RevisionIntensity.focused;
    } else {
      intensity = RevisionIntensity.normal;
    }

    final stages = intervalsForIntensity(intensity);
    final stageIndex = schedule.currentStage.clamp(0, stages.length - 1).toInt();
    var days = stages[stageIndex];

    // Higher exam priority and a just-missed schedule both argue for
    // pulling the next date a bit earlier, without collapsing to zero.
    if (priority == TopicPriority.critical) {
      days = (days * 0.5).ceil();
    } else if (priority == TopicPriority.high) {
      days = (days * 0.75).ceil();
    }
    if (wasOverdue) {
      days = (days * 0.85).ceil();
    }
    days = days < 1 ? 1 : days;

    final today = DateTime.now();
    final next = DateTime(today.year, today.month, today.day).add(Duration(days: days));
    return (intensity: intensity, nextDate: next);
  }

  /// Completes a whole-topic revision with either a quantitative score or a
  /// qualitative rating (§15), then re-derives the schedule's intensity and
  /// next date from fresh mastery data (§20) — early/on-time/overdue
  /// completions are all handled the same way since [RevisionRepository]
  /// preserves both the originally scheduled date and the actual
  /// completion date (§25-26).
  Future<void> completeWholeTopicRevision({
    required RevisionSchedule schedule,
    required String topicId,
    RevisionResult? qualitativeResult,
    int? correctCount,
    int? totalCount,
    int durationSeconds = 0,
    String? notes,
    TopicPriority priority = TopicPriority.medium,
  }) async {
    final wasOverdue = schedule.nextRevisionAt != null &&
        DateTime.now().isAfter(schedule.nextRevisionAt!);

    await repository.completeRevision(
      schedule: schedule,
      topicId: topicId,
      result: qualitativeResult,
      correctCount: correctCount,
      totalCount: totalCount,
      durationSeconds: durationSeconds,
      notes: notes,
    );

    final topicMastery = await masteryService.summarizeTopic(topicId);
    final refreshed = await repository.getWholeTopicSchedule(topicId);
    if (refreshed == null) return;

    final adaptive = computeAdaptiveNext(
      schedule: refreshed,
      mastery: topicMastery,
      priority: priority,
      wasOverdue: wasOverdue,
    );
    await repository.update(refreshed.copyWith(
      intensity: adaptive.intensity,
      nextRevisionAt: adaptive.nextDate,
    ));
  }

  // --- Partial (interrupted) whole-topic revision (spec §27) ---

  /// Starts a new whole-topic revision pass, or returns the already-open
  /// one if the student left mid-way through last time.
  Future<RevisionProgress> startOrResumeWholeTopicRevision({
    required String topicId,
    required int totalSections,
    String? scheduleId,
  }) async {
    final open = await repository.getOpenProgress(topicId);
    if (open != null) return open;
    final progress = RevisionProgress(
      id: _uuid.v4(),
      topicId: topicId,
      scheduleId: scheduleId,
      totalSections: totalSections,
      startedAt: DateTime.now(),
    );
    return repository.startProgress(progress);
  }

  /// Records how many sections have been covered so far in an open
  /// revision pass. Never marks it complete until every section is done.
  Future<RevisionProgress> markSectionsProgress({
    required RevisionProgress progress,
    required int completedSections,
  }) async {
    final clamped = completedSections.clamp(0, progress.totalSections).toInt();
    final updated = progress.copyWith(
      completedSections: clamped,
      completedAt: clamped >= progress.totalSections ? DateTime.now() : null,
    );
    await repository.updateProgress(updated);
    return updated;
  }
}
