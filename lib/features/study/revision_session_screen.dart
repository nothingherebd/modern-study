import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/mastery_service.dart';
import '../../core/services/revision_engine.dart';
import '../../data/models/revision_history.dart';
import '../../data/models/revision_schedule.dart';
import '../../data/models/subject.dart';
import '../../data/models/subtopic.dart';
import '../../data/models/topic.dart';
import '../../data/repositories/revision_repository.dart';

/// Walks the student through a whole-topic revision (§13): the topic's
/// subtopics grouped Strong / Needs Attention / Unassessed (§14), a check-
/// off for each as it's covered — persisted so leaving mid-way and coming
/// back resumes instead of restarting (§27) — then a single finishing
/// score, quantitative or qualitative (§15).
class RevisionSessionScreen extends StatefulWidget {
  final Subject subject;
  final Topic topic;

  const RevisionSessionScreen({super.key, required this.subject, required this.topic});

  @override
  State<RevisionSessionScreen> createState() => _RevisionSessionScreenState();
}

class _RevisionSessionScreenState extends State<RevisionSessionScreen> {
  bool _loading = true;
  RevisionGroups? _groups;
  RevisionSchedule? _schedule;
  RevisionProgress? _progress;
  final Set<String> _checkedOff = {};

  final _correctCtrl = TextEditingController();
  final _totalCtrl = TextEditingController();
  bool _useQuantitative = true;
  bool _finishing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final engine = context.read<RevisionEngine>();
    final revisionRepo = context.read<RevisionRepository>();

    final groups = await engine.revisionGroups(widget.topic.id);
    var schedule = await revisionRepo.getWholeTopicSchedule(widget.topic.id);
    schedule ??= await engine.ensureWholeTopicRevision(topicId: widget.topic.id);

    final progress = await engine.startOrResumeWholeTopicRevision(
      topicId: widget.topic.id,
      totalSections: groups.sectionCount,
      scheduleId: schedule.id,
    );

    if (!mounted) return;
    setState(() {
      _groups = groups;
      _schedule = schedule;
      _progress = progress;
      _loading = false;
    });
  }

  Future<void> _toggleSection(String subtopicId) async {
    setState(() {
      if (_checkedOff.contains(subtopicId)) {
        _checkedOff.remove(subtopicId);
      } else {
        _checkedOff.add(subtopicId);
      }
    });
    final progress = _progress;
    if (progress == null) return;
    final updated = await context.read<RevisionEngine>().markSectionsProgress(
          progress: progress,
          completedSections: _checkedOff.length,
        );
    if (mounted) setState(() => _progress = updated);
  }

  Future<void> _finish({RevisionResult? qualitative}) async {
    if (_schedule == null || _finishing) return;
    final correct = int.tryParse(_correctCtrl.text.trim());
    final total = int.tryParse(_totalCtrl.text.trim());
    final hasQuant = _useQuantitative && total != null && total > 0 && correct != null && correct >= 0 && correct <= total;

    if (!hasQuant && qualitative == null) return;

    setState(() => _finishing = true);
    await context.read<RevisionEngine>().completeWholeTopicRevision(
          schedule: _schedule!,
          topicId: widget.topic.id,
          qualitativeResult: qualitative,
          correctCount: hasQuant ? correct : null,
          totalCount: hasQuant ? total : null,
          priority: widget.topic.priority,
        );
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _correctCtrl.dispose();
    _totalCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _groups == null) {
      return Scaffold(
        appBar: AppBar(title: Text('Revise: ${widget.topic.title}')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final groups = _groups!;
    final total = _progress?.totalSections ?? groups.sectionCount;
    final done = _progress?.completedSections ?? 0;

    return Scaffold(
      appBar: AppBar(title: Text('Revise: ${widget.topic.title}')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Text('Entire Topic · $total section${total == 1 ? '' : 's'}',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(value: total == 0 ? 0 : done / total, minHeight: 8),
          ),
          const SizedBox(height: 4),
          Text('$done / $total covered', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 20),
          if (groups.strong.isNotEmpty) _GroupSection(
            title: 'Strong',
            color: Colors.green,
            subtopics: groups.strong,
            checkedOff: _checkedOff,
            onToggle: _toggleSection,
          ),
          if (groups.needsAttention.isNotEmpty) _GroupSection(
            title: 'Needs Attention',
            color: Colors.deepOrange,
            subtopics: groups.needsAttention,
            checkedOff: _checkedOff,
            onToggle: _toggleSection,
          ),
          if (groups.unassessed.isNotEmpty) _GroupSection(
            title: 'Unassessed',
            color: Colors.grey,
            subtopics: groups.unassessed,
            checkedOff: _checkedOff,
            onToggle: _toggleSection,
          ),
          const SizedBox(height: 24),
          Text('Finish revision', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('Score')),
              ButtonSegment(value: false, label: Text('Quick rating')),
            ],
            selected: {_useQuantitative},
            onSelectionChanged: (s) => setState(() => _useQuantitative = s.first),
          ),
          const SizedBox(height: 16),
          if (_useQuantitative)
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _correctCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Correct'),
                  ),
                ),
                const SizedBox(width: 12),
                const Text('/'),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _totalCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Total'),
                  ),
                ),
              ],
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _ratingButton('Again', RevisionResult.forgotten, Colors.red),
                _ratingButton('Difficult', RevisionResult.difficult, Colors.orange),
                _ratingButton('Good', RevisionResult.good, Colors.blue),
                _ratingButton('Easy', RevisionResult.easy, Colors.green),
              ],
            ),
          if (_useQuantitative) ...[
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _finishing ? null : () => _finish(),
              child: _finishing
                  ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Save & finish'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _ratingButton(String label, RevisionResult result, Color color) {
    return OutlinedButton(
      onPressed: _finishing ? null : () => _finish(qualitative: result),
      style: OutlinedButton.styleFrom(foregroundColor: color, side: BorderSide(color: color)),
      child: Text(label),
    );
  }
}

class _GroupSection extends StatelessWidget {
  final String title;
  final Color color;
  final List<Subtopic> subtopics;
  final Set<String> checkedOff;
  final void Function(String subtopicId) onToggle;

  const _GroupSection({
    required this.title,
    required this.color,
    required this.subtopics,
    required this.checkedOff,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: color)),
          const SizedBox(height: 4),
          for (final s in subtopics)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: checkedOff.contains(s.id),
              onChanged: (_) => onToggle(s.id),
              title: Text(s.title),
            ),
        ],
      ),
    );
  }
}
