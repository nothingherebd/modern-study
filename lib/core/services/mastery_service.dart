import 'dart:math' as math;
import '../../data/models/performance_record.dart';
import '../../data/models/revision_history.dart';
import '../../data/models/subtopic.dart';
import '../../data/repositories/performance_repository.dart';
import '../../data/repositories/revision_repository.dart';
import '../../data/repositories/subtopic_repository.dart';

enum TrendDirection { improving, stable, declining, insufficientData }

enum ForgettingRisk { low, medium, high, unknown }

/// The full mastery picture for one subtopic (or a whole topic treated as
/// one unit), kept explicit rather than a single number because the spec
/// insists study-progress, accuracy and mastery stay distinct (§4, §34).
class MasterySummary {
  final double recentAccuracy; // last few attempts, weighted
  final double longTermAccuracy; // all-time, weighted
  final double mastery; // 0..1, the derived headline number
  final int attemptCount;
  final int failureCount;
  final int consecutiveSuccesses;
  final TrendDirection trend;
  final ForgettingRisk forgettingRisk;
  final DateTime? lastAttemptAt;
  final DateTime? lastSuccessAt;
  final bool isWeak;

  const MasterySummary({
    required this.recentAccuracy,
    required this.longTermAccuracy,
    required this.mastery,
    required this.attemptCount,
    required this.failureCount,
    required this.consecutiveSuccesses,
    required this.trend,
    required this.forgettingRisk,
    this.lastAttemptAt,
    this.lastSuccessAt,
    required this.isWeak,
  });

  static const empty = MasterySummary(
    recentAccuracy: 0,
    longTermAccuracy: 0,
    mastery: 0,
    attemptCount: 0,
    failureCount: 0,
    consecutiveSuccesses: 0,
    trend: TrendDirection.insufficientData,
    forgettingRisk: ForgettingRisk.unknown,
    isWeak: false,
  );
}

/// Every threshold the mastery engine uses, in one place and configurable
/// (spec §19 "the number of required successes must be configurable"),
/// rather than scattered magic numbers through the codebase.
class MasteryConfig {
  /// Consecutive successful assessments needed to move toward mastered.
  final int requiredConsecutiveSuccesses;

  /// A single attempt below this accuracy counts as a "failure".
  final double failureThreshold;

  /// Below this accuracy a topic/subtopic is a weak-area candidate.
  final double weakAccuracyThreshold;

  /// Minimum attempts before something can be flagged weak — one bad
  /// result is never enough (§16).
  final int minAttemptsBeforeWeakFlag;

  /// How quickly mastery decays with no successful reinforcement, in days
  /// to fall to ~37% (1 half-life ~= 30% decay) of its post-review value
  /// (§35).
  final double decayHalfLifeDays;

  /// Recent-attempt window size for "recent accuracy".
  final int recentWindow;

  const MasteryConfig({
    this.requiredConsecutiveSuccesses = 3,
    this.failureThreshold = 0.5,
    this.weakAccuracyThreshold = 0.6,
    this.minAttemptsBeforeWeakFlag = 2,
    this.decayHalfLifeDays = 30,
    this.recentWindow = 5,
  });
}

class MasteryService {
  final PerformanceRepository performanceRepository;
  final RevisionRepository revisionRepository;
  final SubtopicRepository subtopicRepository;
  final MasteryConfig config;

  MasteryService({
    required this.performanceRepository,
    required this.revisionRepository,
    required this.subtopicRepository,
    this.config = const MasteryConfig(),
  });

  /// Builds the full mastery picture for a subtopic from its raw
  /// performance records plus any quantitative revision results — never
  /// from a single stored percentage (§59).
  Future<MasterySummary> summarizeSubtopic(String subtopicId) async {
    final records = await performanceRepository.getBySubtopic(subtopicId);
    final revisionHistory =
        await revisionRepository.getHistoryForSubtopic(subtopicId);
    final subtopic = await subtopicRepository.getById(subtopicId);
    return _summarize(
      records: records,
      revisionHistory: revisionHistory,
      consecutiveSuccesses: subtopic?.consecutiveSuccesses ?? 0,
    );
  }

  /// Same, but rolled up for an entire main topic (all its own records
  /// plus every subtopic's records) — used when a topic has no subtopics
  /// broken out, or for the topic-level headline number (§12, §40).
  Future<MasterySummary> summarizeTopic(String topicId) async {
    final records = await performanceRepository.getByTopic(topicId);
    final revisionHistory = await revisionRepository.getHistoryForTopic(topicId);
    return _summarize(
      records: records,
      revisionHistory: revisionHistory,
      consecutiveSuccesses: 0,
    );
  }

  MasterySummary _summarize({
    required List<PerformanceRecord> records,
    required List<RevisionHistoryEntry> revisionHistory,
    required int consecutiveSuccesses,
  }) {
    // Merge performance records and quantitative revision results into one
    // chronological accuracy timeline — both are legitimate assessment
    // events.
    final events = <(DateTime, double, int, int)>[]; // date, acc, correct, total
    for (final r in records) {
      events.add((r.occurredAt, r.accuracy, r.correctCount, r.totalCount));
    }
    for (final h in revisionHistory) {
      if (h.accuracy != null && h.completedAt != null) {
        events.add(
            (h.completedAt!, h.accuracy!, h.correctCount!, h.totalCount!));
      }
    }
    events.sort((a, b) => a.$1.compareTo(b.$1));

    if (events.isEmpty) return MasterySummary.empty;

    final attemptCount = events.length;
    final failureCount =
        events.where((e) => e.$2 < config.failureThreshold).length;
    final lastAttemptAt = events.last.$1;
    DateTime? lastSuccessAt;
    for (final e in events.reversed) {
      if (e.$2 >= config.failureThreshold) {
        lastSuccessAt = e.$1;
        break;
      }
    }

    // Long-term: weighted (SUM correct / SUM total) across everything.
    final totalCorrect = events.fold<int>(0, (s, e) => s + e.$3);
    final totalCount = events.fold<int>(0, (s, e) => s + e.$4);
    final longTermAccuracy = totalCount == 0 ? 0.0 : totalCorrect / totalCount;

    // Recent: weighted over the last N attempts only.
    final recentEvents = events.length <= config.recentWindow
        ? events
        : events.sublist(events.length - config.recentWindow);
    final recentCorrect = recentEvents.fold<int>(0, (s, e) => s + e.$3);
    final recentTotal = recentEvents.fold<int>(0, (s, e) => s + e.$4);
    final recentAccuracy = recentTotal == 0 ? 0.0 : recentCorrect / recentTotal;

    // Decay: mastery erodes the longer it's been since a successful recall.
    final daysSinceSuccess = lastSuccessAt == null
        ? config.decayHalfLifeDays * 3 // never succeeded -> heavy decay
        : DateTime.now().difference(lastSuccessAt).inHours / 24.0;
    final recencyFactor = _decay(daysSinceSuccess, config.decayHalfLifeDays);

    final consecutiveFactor = (consecutiveSuccesses /
            config.requiredConsecutiveSuccesses)
        .clamp(0.0, 1.0)
        .toDouble();

    final mastery = (recentAccuracy * 0.5 +
            consecutiveFactor * 0.3 +
            recencyFactor * 0.2)
        .clamp(0.0, 1.0)
        .toDouble();

    final trend = _trend(events.map((e) => e.$2).toList());
    final risk = _forgettingRisk(
      mastery: mastery,
      daysSinceSuccess: daysSinceSuccess,
      failureCount: failureCount,
    );

    // Never flag weak off a single result (§16).
    final isWeak = attemptCount >= config.minAttemptsBeforeWeakFlag &&
        (recentAccuracy < config.weakAccuracyThreshold || failureCount >= 2);

    return MasterySummary(
      recentAccuracy: recentAccuracy,
      longTermAccuracy: longTermAccuracy,
      mastery: mastery,
      attemptCount: attemptCount,
      failureCount: failureCount,
      consecutiveSuccesses: consecutiveSuccesses,
      trend: trend,
      forgettingRisk: risk,
      lastAttemptAt: lastAttemptAt,
      lastSuccessAt: lastSuccessAt,
      isWeak: isWeak,
    );
  }

  double _decay(double daysSince, double halfLifeDays) {
    if (halfLifeDays <= 0) return 0;
    // 2^(-t/halfLife): 1.0 at t=0, 0.5 at one half-life, etc.
    final value = math.pow(2, -(daysSince / halfLifeDays)).toDouble();
    return value.clamp(0.0, 1.0).toDouble();
  }

  /// Classifies a chronological accuracy sequence as improving/declining/
  /// stable, refusing to guess from too few points (§33).
  TrendDirection _trend(List<double> chronologicalAccuracies) {
    if (chronologicalAccuracies.length < 3) {
      return TrendDirection.insufficientData;
    }
    final mid = chronologicalAccuracies.length ~/ 2;
    final firstHalf = chronologicalAccuracies.sublist(0, mid);
    final secondHalf = chronologicalAccuracies.sublist(mid);
    final firstAvg = firstHalf.reduce((a, b) => a + b) / firstHalf.length;
    final secondAvg = secondHalf.reduce((a, b) => a + b) / secondHalf.length;
    final delta = secondAvg - firstAvg;
    if (delta > 0.05) return TrendDirection.improving;
    if (delta < -0.05) return TrendDirection.declining;
    return TrendDirection.stable;
  }

  ForgettingRisk _forgettingRisk({
    required double mastery,
    required double daysSinceSuccess,
    required int failureCount,
  }) {
    if (mastery <= 0 && daysSinceSuccess >= config.decayHalfLifeDays * 3) {
      return ForgettingRisk.unknown;
    }
    final recencyRisk =
        (daysSinceSuccess / (config.decayHalfLifeDays * 2)).clamp(0.0, 1.0);
    final failureRisk = (failureCount / 5).clamp(0.0, 1.0);
    final score = (1 - mastery) * 0.6 + recencyRisk * 0.3 + failureRisk * 0.1;
    if (score >= 0.6) return ForgettingRisk.high;
    if (score >= 0.3) return ForgettingRisk.medium;
    return ForgettingRisk.low;
  }

  /// Applies one assessment outcome to a subtopic's consecutive-success
  /// counter (§19) and derives its new status. A success increments toward
  /// [MasteryConfig.requiredConsecutiveSuccesses]; a failure resets to
  /// zero. Once the threshold is reached the subtopic can move to
  /// [SubtopicStatus.mastered]; persistent failure escalates it toward
  /// intensive/rigorous instead.
  Future<Subtopic> recordAssessmentOutcome({
    required Subtopic subtopic,
    required double accuracy,
  }) async {
    final success = accuracy >= config.failureThreshold;
    final newStreak = success ? subtopic.consecutiveSuccesses + 1 : 0;

    final summary = await summarizeSubtopic(subtopic.id);
    SubtopicStatus newStatus;
    if (newStreak >= config.requiredConsecutiveSuccesses) {
      newStatus = SubtopicStatus.mastered;
    } else if (summary.failureCount >= 3 || subtopic.status == SubtopicStatus.rigorous) {
      newStatus = success && newStreak >= 2
          ? SubtopicStatus.intensive
          : SubtopicStatus.rigorous;
    } else if (summary.isWeak) {
      newStatus = SubtopicStatus.intensive;
    } else if (!success) {
      newStatus = SubtopicStatus.needsReview;
    } else {
      newStatus = SubtopicStatus.completed;
    }

    final updated = subtopic.copyWith(
      consecutiveSuccesses: newStreak,
      status: newStatus,
    );
    await subtopicRepository.update(updated);
    return updated;
  }

  /// Groups a topic's subtopics into Strong / Needs Attention / Unassessed
  /// for whole-topic revision (§14), generated from live performance data
  /// rather than a stored label.
  Future<RevisionGroups> revisionGroupsForTopic(String topicId) async {
    final subtopics = await subtopicRepository.getByTopic(topicId);
    final strong = <Subtopic>[];
    final needsAttention = <Subtopic>[];
    final unassessed = <Subtopic>[];

    for (final s in subtopics) {
      final summary = await summarizeSubtopic(s.id);
      if (summary.attemptCount == 0) {
        unassessed.add(s);
      } else if (summary.isWeak) {
        needsAttention.add(s);
      } else {
        strong.add(s);
      }
    }
    return RevisionGroups(
        strong: strong, needsAttention: needsAttention, unassessed: unassessed);
  }
}

class RevisionGroups {
  final List<Subtopic> strong;
  final List<Subtopic> needsAttention;
  final List<Subtopic> unassessed;

  const RevisionGroups({
    required this.strong,
    required this.needsAttention,
    required this.unassessed,
  });

  int get sectionCount => strong.length + needsAttention.length + unassessed.length;
}
