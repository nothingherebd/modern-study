import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/services/mastery_service.dart';
import '../../core/services/revision_engine.dart';
import '../../data/models/performance_record.dart';
import '../../data/models/revision_schedule.dart';
import '../../data/models/subject.dart';
import '../../data/models/subtopic.dart';
import '../../data/models/topic.dart';
import '../../data/repositories/performance_repository.dart';
import '../../data/repositories/subject_repository.dart';
import '../../data/repositories/subtopic_repository.dart';
import '../../data/repositories/topic_repository.dart';

/// The core "don't make me enter every question" workflow (spec §6, §44):
/// pick a subject/topic (subtopic optional), type correct and total, save.
/// Immediately shows the computed percentage — no confirmation screen.
class ScoreEntryScreen extends StatefulWidget {
  final Subject? subject;
  final Topic? topic;
  final Subtopic? presetSubtopic;

  const ScoreEntryScreen({super.key, this.subject, this.topic, this.presetSubtopic});

  @override
  State<ScoreEntryScreen> createState() => _ScoreEntryScreenState();
}

class _ScoreEntryScreenState extends State<ScoreEntryScreen> {
  final _correctCtrl = TextEditingController();
  final _totalCtrl = TextEditingController();
  final _sourceCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  Subject? _subject;
  Topic? _topic;
  Subtopic? _subtopic;
  bool _saving = false;
  double? _lastSavedAccuracy;

  List<Subject> _subjects = [];
  List<Topic> _topics = [];
  List<Subtopic> _subtopics = [];

  @override
  void initState() {
    super.initState();
    _subject = widget.subject;
    _topic = widget.topic;
    _loadSubjects();
    if (_topic != null) _loadSubtopics(_topic!.id);
  }

  Future<void> _loadSubjects() async {
    final subjects = await context.read<SubjectRepository>().getAll();
    setState(() => _subjects = subjects);
    if (_subject != null) await _loadTopics(_subject!.id);
  }

  Future<void> _loadTopics(String subjectId) async {
    final topics = await context.read<TopicRepository>().getBySubject(subjectId);
    setState(() => _topics = topics);
  }

  Future<void> _loadSubtopics(String topicId) async {
    final subtopics = await context.read<SubtopicRepository>().getByTopic(topicId);
    setState(() {
      _subtopics = subtopics;
      if (widget.presetSubtopic != null) {
        Subtopic? match;
        for (final s in subtopics) {
          if (s.id == widget.presetSubtopic!.id) {
            match = s;
            break;
          }
        }
        _subtopic = match ?? widget.presetSubtopic;
      }
    });
  }

  int? get _correct => int.tryParse(_correctCtrl.text.trim());
  int? get _total => int.tryParse(_totalCtrl.text.trim());

  bool get _canSave =>
      _subject != null &&
      _topic != null &&
      _total != null &&
      _total! > 0 &&
      _correct != null &&
      _correct! >= 0 &&
      _correct! <= _total!;

  Future<void> _save() async {
    if (!_canSave || _saving) return;
    setState(() => _saving = true);

    final perfRepo = context.read<PerformanceRepository>();
    final topicRepo = context.read<TopicRepository>();
    final subtopicRepo = context.read<SubtopicRepository>();
    final masteryService = context.read<MasteryService>();
    final revisionEngine = context.read<RevisionEngine>();

    final record = PerformanceRecord.fromCounts(
      id: perfRepo.newId(),
      subjectId: _subject!.id,
      topicId: _topic!.id,
      subtopicId: _subtopic?.id,
      correctCount: _correct!,
      totalCount: _total!,
      source: _sourceCtrl.text.trim().isEmpty ? null : _sourceCtrl.text.trim(),
      notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
    );
    await perfRepo.create(record);

    // If this score was tied to a specific subtopic, feed it into the
    // mastery engine right away — consecutive-success streak, status,
    // and (if it's now weak) a focused revision schedule (§16-19, §22).
    if (_subtopic != null) {
      final updated = await masteryService.recordAssessmentOutcome(
        subtopic: _subtopic!,
        accuracy: record.accuracy,
      );
      final summary = await masteryService.summarizeSubtopic(_subtopic!.id);
      if (summary.isWeak) {
        final intensity = summary.failureCount >= 3
            ? RevisionIntensity.rigorous
            : RevisionIntensity.intensive;
        await revisionEngine.ensureWeakSectionSchedule(
          topicId: _topic!.id,
          subtopicId: _subtopic!.id,
          intensity: intensity,
        );
      } else if (updated.status == SubtopicStatus.mastered) {
        await revisionEngine.retireWeakSectionSchedule(_subtopic!.id);
      }
    }

    // A score entry can also be the thing that finishes a subtopic's study
    // phase in the student's mind — recalculate the topic's progress either
    // way (§3, §51).
    await topicRepo.syncStatusFromSubtopics(_topic!.id);

    if (!mounted) return;
    setState(() {
      _saving = false;
      _lastSavedAccuracy = record.accuracy;
      _correctCtrl.clear();
      _totalCtrl.clear();
    });
  }

  @override
  void dispose() {
    _correctCtrl.dispose();
    _totalCtrl.dispose();
    _sourceCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Log Score')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          if (widget.subject == null) ...[
            DropdownButtonFormField<Subject>(
              initialValue: _subject,
              decoration: const InputDecoration(labelText: 'Subject'),
              items: _subjects
                  .map((s) => DropdownMenuItem(value: s, child: Text(s.name)))
                  .toList(),
              onChanged: (s) {
                setState(() {
                  _subject = s;
                  _topic = null;
                  _subtopic = null;
                  _topics = [];
                  _subtopics = [];
                });
                if (s != null) _loadTopics(s.id);
              },
            ),
            const SizedBox(height: 12),
          ],
          DropdownButtonFormField<Topic>(
            initialValue: _topic,
            decoration: const InputDecoration(labelText: 'Topic'),
            items: _topics
                .map((t) => DropdownMenuItem(value: t, child: Text(t.title)))
                .toList(),
            onChanged: _subject == null && widget.subject == null
                ? null
                : (t) {
                    setState(() {
                      _topic = t;
                      _subtopic = null;
                      _subtopics = [];
                    });
                    if (t != null) _loadSubtopics(t.id);
                  },
          ),
          const SizedBox(height: 12),
          if (_subtopics.isNotEmpty)
            DropdownButtonFormField<Subtopic?>(
              initialValue: _subtopic,
              decoration: const InputDecoration(labelText: 'Subtopic (optional)'),
              items: [
                const DropdownMenuItem<Subtopic?>(value: null, child: Text('— whole topic —')),
                ..._subtopics.map((s) => DropdownMenuItem(value: s, child: Text(s.title))),
              ],
              onChanged: (s) => setState(() => _subtopic = s),
            ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _correctCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Correct'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 12),
              const Text('/', style: TextStyle(fontSize: 20)),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _totalCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Total'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          if (_total != null && _total! > 0 && _correct != null && _correct! <= _total!) ...[
            const SizedBox(height: 8),
            Text(
              '${((_correct! / _total!) * 100).round()}%',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ],
          const SizedBox(height: 20),
          TextField(
            controller: _sourceCtrl,
            decoration: const InputDecoration(labelText: 'Source (optional)', hintText: 'BCS Question Bank, Model Test…'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _notesCtrl,
            decoration: const InputDecoration(labelText: 'Notes (optional)'),
            maxLines: 2,
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _canSave && !_saving ? _save : null,
            child: _saving
                ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Save'),
          ),
          if (_lastSavedAccuracy != null) ...[
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.check_circle, color: Colors.green, size: 20),
                const SizedBox(width: 8),
                Text('Saved — ${(_lastSavedAccuracy! * 100).round()}%'),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
