import 'package:flutter/material.dart';

import '../services/supabase_service.dart';
import '../utils/helpers.dart';
import '../widgets/runner_header.dart';
import '../widgets/runs_overview.dart';

typedef MemberData = ({
  List<Map<String, dynamic>> activities,
  List<Map<String, dynamic>> challenges,
});

/// Profil člena týmu (jen pro čtení): avatar, naběhané kilometry a běhy,
/// celkově nebo ve vybrané výzvě.
class MemberScreen extends StatefulWidget {
  final String userId;
  final String runnerName;
  final String teamName;
  final String? avatarBase64;

  /// Nahrazuje načítání ze Supabase v testech.
  @visibleForTesting
  final Future<MemberData> Function()? loader;

  const MemberScreen({
    super.key,
    required this.userId,
    required this.runnerName,
    required this.teamName,
    this.avatarBase64,
    this.loader,
  });

  @override
  State<MemberScreen> createState() => _MemberScreenState();
}

class _MemberScreenState extends State<MemberScreen> {
  ImageProvider? _avatar;
  bool _isLoading = true;
  String? _error;
  List<Map<String, dynamic>> _activities = [];
  List<Map<String, dynamic>> _challenges = [];
  int? _selectedChallengeId; // null = všechny běhy
  bool _showAllActivities = false;

  @override
  void initState() {
    super.initState();
    _avatar = decodeAvatar(widget.avatarBase64);
    _loadData();
  }

  Future<MemberData> _loadFromBackend() async {
    final (activities, challenges) = await (
      SupabaseService.loadActivitiesSafe(userId: widget.userId),
      SupabaseService.loadChallengesSafe(),
    ).wait;
    return (activities: activities, challenges: challenges);
  }

  Future<void> _loadData() async {
    try {
      final data = await (widget.loader ?? _loadFromBackend)();
      if (!mounted) return;

      setState(() {
        _activities = data.activities;
        _challenges = challengesForRunner(
          challenges: data.challenges,
          activities: data.activities,
          teamName: widget.teamName,
        );
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('Načtení profilu člena selhalo: $e');
      if (!mounted) return;
      setState(() {
        _error = formatBackendError(e, context: 'Načtení běhů selhalo');
        _isLoading = false;
      });
    }
  }

  void _retry() {
    setState(() {
      _error = null;
      _isLoading = true;
    });
    _loadData();
  }

  List<Map<String, dynamic>> _visibleActivities() {
    if (_selectedChallengeId == null) return _activities;
    final challenge =
        _challenges.firstWhere((c) => c['id'] == _selectedChallengeId);
    return _activities
        .where((activity) => isActivityInChallenge(activity, challenge))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Profil člena'),
        backgroundColor: Colors.orange,
        foregroundColor: Colors.white,
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    final activities = _isLoading || _error != null
        ? const <Map<String, dynamic>>[]
        : _visibleActivities();
    final shown = _showAllActivities
        ? activities
        : activities.take(collapsedRunCount).toList();
    return ListView.builder(
      // Keep the last item clear of the system navigation bar.
      padding: EdgeInsets.fromLTRB(
          16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
      itemCount: shown.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) return _buildHeader(activities);
        if (index <= shown.length) return RunTile(activity: shown[index - 1]);
        if (activities.length <= collapsedRunCount) {
          return const SizedBox.shrink();
        }
        return ShowAllRunsButton(
          showAll: _showAllActivities,
          totalCount: activities.length,
          onPressed: () =>
              setState(() => _showAllActivities = !_showAllActivities),
        );
      },
    );
  }

  Widget _buildHeader(List<Map<String, dynamic>> activities) {
    return Column(
      children: [
        RunnerHeader(
          avatar: _avatar,
          runnerName: widget.runnerName,
          teamName: widget.teamName,
        ),
        const SizedBox(height: 20),
        if (_isLoading)
          const CircularProgressIndicator()
        else if (_error != null) ...[
          Text(_error!, textAlign: TextAlign.center),
          TextButton(onPressed: _retry, child: const Text('Zkusit znovu')),
        ] else ...[
          ChallengePicker(
            challenges: _challenges,
            selectedId: _selectedChallengeId,
            onChanged: (value) => setState(() => _selectedChallengeId = value),
          ),
          const SizedBox(height: 12),
          RunTotalCard(
            activities: activities,
            inChallenge: _selectedChallengeId != null,
          ),
          const SizedBox(height: 12),
          if (activities.isEmpty)
            Text(_selectedChallengeId == null
                ? 'Zatím žádné běhy.'
                : 'V této výzvě zatím žádné běhy.'),
        ],
      ],
    );
  }
}
