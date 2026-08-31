import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/mastery_service.dart';
import '../../core/services/revision_engine.dart';
import '../../data/models/subject.dart';
import '../../data/models/subtopic.dart';
import '../../data/models/topic.dart';
import '../../data/repositories/subtopic_repository.dart';
import '../../data/repositories/topic_repository.dart';
import '../scoring/score_entry_screen.dart';
import 'revision_session_screen.dart';
import 'subtopic_dialog.dart';
import 'topic_editor.dart';

class TopicDetailScreen extends StatefulWidget {
  final Subject subject;
  final Topic topic;

  const TopicDetailScreen({super.key, required this.subject, required this.topic});

  @override
  State<TopicDetailScreen> createState() => _TopicDetailScreenState();
}

class _TopicDetailScreenState extends State<TopicDetailScreen> {
  late Topic _topic;
  List<Subtopic> _subtopics = [];
  TopicProgress _progress = TopicProgress.empty;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _topic = widget.topic;
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final subtopicRepo = context.read<SubtopicRepository>();
    final topicRepo = context.read<TopicRepository>();

    final subtopics = await subtopicRepo.getByTopic(_topic.id);
    final progress = await topicRepo.computeProgress(_topic.id);

    // A topic that just became fully completed always gets a whole-topic
    // revision waiting for it (§13) — idempotent, so safe to call on every
    // load.
    if (progress.isFullyCompleted) {
      await context.read<RevisionEngine>().ensureWholeTopicRevision(topicId: _topic.id);
    }

    final refreshedTopic = await topicRepo.getById(_topic.id);

    if (!mounted) return;
    setState(() {
      _subtopics = subtopics;
      _progress = progress;
      if (refreshedTopic != null) _topic = refreshedTopic;
      _loading = false;
    });
  }

  Future<void> _addSubtopic() async {
    final result = await showSubtopicDialog(context);
    if (result == null) return;
    final repo = context.read<SubtopicRepository>();
    final now = DateTime.now();
    await repo.create(Subtopic(
      id: repo.newId(),
      topicId: _topic.id,
      title: result.title,
      description: result.description.isEmpty ? null : result.description,
      required: result.required,
      sortOrder: _subtopics.length,
      createdAt: now,
      updatedAt: now,
    ));
    await context.read<TopicRepository>().syncStatusFromSubtopics(_topic.id);
    await _load();
  }

  Future<void> _editSubtopic(Subtopic subtopic) async {
    final result = await showSubtopicDialog(context, existing: subtopic);
    if (result == null) return;
    final repo = context.read<SubtopicRepository>();
    await repo.update(subtopic.copyWith(
      title: result.title,
      description: result.description.isEmpty ? null : result.description,
      required: result.required,
    ));
    await context.read<TopicRepository>().syncStatusFromSubtopics(_topic.id);
    await _load();
  }

  Future<void> _deleteSubtopic(Subtopic subtopic) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete subtopic?'),
        content: Text('This removes "${subtopic.title}" and its performance history.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await context.read<SubtopicRepository>().deleteCascade(subtopic.id);
    await context.read<TopicRepository>().syncStatusFromSubtopics(_topic.id);
    await _load();
  }

  Future<void> _toggleStudyStatus(Subtopic subtopic) async {
    final repo = context.read<SubtopicRepository>();
    final next = switch (subtopic.status) {
      SubtopicStatus.notStarted => SubtopicStatus.inProgress,
      SubtopicStatus.inProgress => SubtopicStatus.completed,
      _ => subtopic.status, // once studied/assessed, status is driven by mastery, not this toggle
    };
    if (next == subtopic.status) return;
    await repo.update(subtopic.copyWith(status: next));
    await context.read<TopicRepository>().syncStatusFromSubtopics(_topic.id);
    await _load();
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    final list = List<Subtopic>.from(_subtopics);
    if (newIndex > oldIndex) newIndex -= 1;
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    setState(() => _subtopics = list);
    await context.read<SubtopicRepository>().reorder(list.map((s) => s.id).toList());
  }

  void _openScoreEntry({Subtopic? subtopic}) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ScoreEntryScreen(subject: widget.subject, topic: _topic, presetSubtopic: subtopic),
    )).then((_) => _load());
  }

  void _openRevision() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => RevisionSessionScreen(subject: widget.subject, topic: _topic),
    )).then((_) => _load());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_topic.title),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: 'Edit topic & schedule',
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => TopicEditor(subject: widget.subject, existing: _topic),
              ));
              _load();
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addSubtopic,
        icon: const Icon(Icons.add),
        label: const Text('Subtopic'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                children: [
                  if (_topic.description != null && _topic.description!.isNotEmpty) ...[
                    Text(_topic.description!, style: Theme.of(context).textTheme.bodyMedium),
                    const SizedBox(height: 16),
                  ],
                  _ProgressCard(progress: _progress),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _openScoreEntry(),
                          icon: const Icon(Icons.checklist_rtl),
                          label: const Text('Log score'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _progress.isFullyCompleted ? _openRevision : null,
                          icon: const Icon(Icons.replay),
                          label: const Text('Revise'),
                        ),
                      ),
                    ],
                  ),
                  if (!_progress.isFullyCompleted && _progress.totalRequired > 0) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Whole-topic revision unlocks once every required subtopic is completed.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 24),
                  Text('Subtopics', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  if (_subtopics.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        'No subtopics yet. Break this topic into sections to track progress and get targeted revision.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    )
                  else
                    ReorderableListView(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      onReorder: _reorder,
                      children: [
                        for (final s in _subtopics)
                          _SubtopicTile(
                            key: ValueKey(s.id),
                            subtopic: s,
                            onTap: () => _toggleStudyStatus(s),
                            onEdit: () => _editSubtopic(s),
                            onDelete: () => _deleteSubtopic(s),
                            onLogScore: () => _openScoreEntry(subtopic: s),
                          ),
                      ],
                    ),
                ],
              ),
            ),
    );
  }
}

class _ProgressCard extends StatelessWidget {
  final TopicProgress progress;
  const _ProgressCard({required this.progress});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Study Progress', style: Theme.of(context).textTheme.labelLarge),
                Text('${progress.percent}%', style: Theme.of(context).textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(value: progress.fraction, minHeight: 8),
            ),
            const SizedBox(height: 8),
            Text(
              progress.totalRequired == 0
                  ? 'No required subtopics yet'
                  : '${progress.completedRequired} / ${progress.totalRequired} completed'
                      '${progress.inProgress > 0 ? ' · ${progress.inProgress} in progress' : ''}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _SubtopicTile extends StatelessWidget {
  final Subtopic subtopic;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onLogScore;

  const _SubtopicTile({
    super.key,
    required this.subtopic,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
    required this.onLogScore,
  });

  Color _statusColor(BuildContext context) => switch (subtopic.status) {
        SubtopicStatus.mastered => Colors.green,
        SubtopicStatus.completed => Colors.blue,
        SubtopicStatus.inProgress => Colors.orange,
        SubtopicStatus.needsReview => Colors.amber.shade800,
        SubtopicStatus.weak => Colors.deepOrange,
        SubtopicStatus.intensive => Colors.deepOrange.shade700,
        SubtopicStatus.rigorous => Colors.red,
        SubtopicStatus.archived => Colors.grey,
        SubtopicStatus.notStarted => Colors.grey.shade400,
      };

  IconData _statusIcon() => switch (subtopic.status) {
        SubtopicStatus.mastered => Icons.verified,
        SubtopicStatus.completed => Icons.check_circle,
        SubtopicStatus.inProgress => Icons.hourglass_bottom,
        SubtopicStatus.needsReview => Icons.error_outline,
        SubtopicStatus.weak => Icons.warning_amber,
        SubtopicStatus.intensive => Icons.local_fire_department,
        SubtopicStatus.rigorous => Icons.whatshot,
        SubtopicStatus.archived => Icons.archive_outlined,
        SubtopicStatus.notStarted => Icons.circle_outlined,
      };

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: onTap,
        leading: Icon(_statusIcon(), color: _statusColor(context)),
        title: Text(subtopic.title, style: !subtopic.required ? const TextStyle(fontStyle: FontStyle.italic) : null),
        subtitle: Text(
          subtopic.status.label + (subtopic.consecutiveSuccesses > 0 ? ' · streak ${subtopic.consecutiveSuccesses}' : ''),
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (v) {
            switch (v) {
              case 'score':
                onLogScore();
              case 'edit':
                onEdit();
              case 'delete':
                onDelete();
            }
          },
          itemBuilder: (ctx) => const [
            PopupMenuItem(value: 'score', child: Text('Log score')),
            PopupMenuItem(value: 'edit', child: Text('Edit')),
            PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ),
    );
  }
}
