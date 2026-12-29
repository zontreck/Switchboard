import 'package:flutter/foundation.dart';

enum JobState { waiting, running, done }

/// One part of a [Job].
class JobStep {
  final Job _job;
  final String title;
  JobState state = JobState.waiting;

  /// What is going on now, or what came of it.
  String detail = "";

  /// How far along it is, from 0 to 1, if that is known.
  double? done;

  JobStep._(this._job, this.title);

  void update(String detail, [double? done]) {
    this.detail = detail;
    this.done = done?.clamp(0, 1).toDouble();
    _job._changed();
  }

  /// [n] of [all] things.
  void count(int n, int all, [String more = ""]) =>
      update("$n of $all$more", all == 0 ? null : n / all);
}

/// Something that takes a while, step by step, so that people can see what is
/// done, what is going on and what is still to come.
class Job extends ChangeNotifier {
  late final List<JobStep> steps;
  bool _over = false;

  /// [plan] has the steps that are known already. Others go to the end.
  Job([List<String> plan = const []]) {
    steps = [for (final title in plan) JobStep._(this, title)];
  }

  int get finished => steps.where((s) => s.state == JobState.done).length;

  /// Of all steps, from 0 to 1.
  double get done => steps.isEmpty
      ? 0
      : steps.fold(
              0.0,
              (sum, s) =>
                  sum +
                  switch (s.state) {
                    JobState.waiting => 0,
                    JobState.running => s.done ?? 0,
                    JobState.done => 1,
                  },
            ) /
            steps.length;

  /// Changes what is still to come, once more is known about it.
  void plan(List<String> titles) {
    steps
      ..removeWhere((s) => s.state == JobState.waiting)
      ..addAll([for (final title in titles) JobStep._(this, title)]);
    _changed();
  }

  /// Does the step called [title]. The last thing it says stays there.
  Future<T> step<T>(String title, Future<T> Function(JobStep step) work) async {
    var step = steps
        .where((s) => s.title == title && s.state == JobState.waiting)
        .firstOrNull;
    if (step == null) steps.add(step = JobStep._(this, title));
    step.state = JobState.running;
    _changed();
    final result = await work(step);
    step.state = JobState.done;
    _changed();
    return result;
  }

  void _changed() {
    if (!_over) notifyListeners();
  }

  @override
  void dispose() {
    _over = true;
    super.dispose();
  }
}
