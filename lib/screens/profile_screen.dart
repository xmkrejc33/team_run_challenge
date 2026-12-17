import 'package:flutter/material.dart';
import '../services/supabase_service.dart';
import '../utils/helpers.dart';
import '../widgets/runner_header.dart';
import '../widgets/runs_overview.dart';
import 'app_menu.dart';
import 'debug_screen.dart';

/// Vlastní profil: totéž co profil ostatních běžců a navíc úprava aktivit.
/// Jméno, avatar, tým a účet se mění v Nastavení.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  ImageProvider? _avatar;
  String _runnerName = '';
  String _teamName = '';
  bool _isLoading = true;
  List<Map<String, dynamic>> _userActivities = [];
  List<Map<String, dynamic>> _allChallenges = [];
  int? _selectedChallengeId; // null = všechny běhy
  Map<int, bool> _activityKeptById = {};
  bool _isEditingActivities = false;
  bool _isLoadingActivityEdit = false;
  bool _isSavingActivities = false;
  bool _showAllActivities = false;

  bool _isActivityKept(Map<String, dynamic> activity) =>
      _activityKeptById[activity['id']] ?? true;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  /// Volá se i po návratu z jiné stránky, kde se mohl profil změnit.
  Future<void> _loadData() async {
    final profile = await SupabaseService.loadCurrentProfile();
    final activities = await SupabaseService.loadActivitiesSafe(
      userId: profile['user_id'].toString(),
      ascending: false,
    );

    // Bez výzev se jen nenabídne výběr, zbytek profilu funguje dál.
    var challenges = <Map<String, dynamic>>[];
    try {
      challenges = await SupabaseService.loadChallengesSafe();
    } catch (e) {
      debugPrint('Načtení výzev pro profil selhalo: $e');
    }

    if (!mounted) return;
    setState(() {
      _avatar = decodeAvatar(profile['avatar_base64']?.toString());
      _runnerName = (profile['runner_name'] ?? '').toString().trim();
      _teamName = (profile['team_name'] ?? '').toString().trim();
      // Rozdělané úpravy pracují i se smazanými běhy, seznam nepřepisovat.
      if (!_isEditingActivities) _userActivities = activities;
      _allChallenges = challenges;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final challenges = challengesForRunner(
      challenges: _allChallenges,
      activities: _userActivities,
      teamName: _teamName,
    );
    final selectedChallenge =
        challenges.where((c) => c['id'] == _selectedChallengeId).firstOrNull;
    final activities = selectedChallenge == null
        ? _userActivities
        : _userActivities
            .where((a) => isActivityInChallenge(a, selectedChallenge))
            .toList();
    final visibleActivityCount = _isEditingActivities || _showAllActivities
        ? activities.length
        : activities.length.clamp(0, collapsedRunCount);

    return Scaffold(
      appBar: AppBar(
        // Dlouhé podržení nadpisu otevře skrytou diagnostiku (pro testery).
        title: GestureDetector(
          onLongPress: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const DebugScreen()),
          ),
          child: const Text('Profil'),
        ),
        backgroundColor: Colors.orange,
        foregroundColor: Colors.white,
        leading: buildBackToDashboardButton(context),
        actions: [buildAppMenu(context, onReturn: _loadData)],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              // Keep the last item clear of the system navigation bar.
              padding: EdgeInsets.fromLTRB(
                  16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
              child: Column(children: [
                RunnerHeader(
                  avatar: _avatar,
                  runnerName: _runnerName,
                  teamName: _teamName,
                ),
                const SizedBox(height: 20),
                ChallengePicker(
                  challenges: challenges,
                  selectedId: selectedChallenge?['id'] as int?,
                  onChanged: (value) =>
                      setState(() => _selectedChallengeId = value),
                ),
                const SizedBox(height: 12),
                RunTotalCard(
                  // Při úpravách se odškrtnuté běhy nepočítají.
                  activities: activities.where(_isActivityKept),
                  inChallenge: selectedChallenge != null,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Moje aktivity',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ),
                    if (!_isEditingActivities)
                      TextButton.icon(
                        onPressed: _isLoadingActivityEdit
                            ? null
                            : _startEditingActivities,
                        icon: _isLoadingActivityEdit
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.edit),
                        label: const Text('Upravit aktivity'),
                      )
                    else ...[
                      TextButton(
                        onPressed: _isSavingActivities
                            ? null
                            : _cancelEditingActivities,
                        child: const Text('Zrušit'),
                      ),
                      const SizedBox(width: 4),
                      ElevatedButton(
                        onPressed:
                            _isSavingActivities ? null : _saveActivityChanges,
                        style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.orange),
                        child: _isSavingActivities
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : const Text('Uložit'),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                if (activities.isEmpty)
                  Text(selectedChallenge == null
                      ? 'Zatím nemáte žádné aktivity.'
                      : 'V této výzvě zatím nemáte žádné aktivity.')
                else
                  ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: visibleActivityCount,
                    itemBuilder: (context, index) {
                      final activity = activities[index];
                      final id = activity['id'];
                      return RunTile(
                        activity: activity,
                        isKept: _isActivityKept(activity),
                        onKeptChanged: _isEditingActivities && id is int
                            ? (kept) =>
                                setState(() => _activityKeptById[id] = kept)
                            : null,
                      );
                    },
                  ),
                if (!_isEditingActivities &&
                    activities.length > collapsedRunCount)
                  ShowAllRunsButton(
                    showAll: _showAllActivities,
                    totalCount: activities.length,
                    onPressed: () => setState(
                        () => _showAllActivities = !_showAllActivities),
                  ),
              ]),
            ),
    );
  }

  Future<void> _startEditingActivities() async {
    setState(() => _isLoadingActivityEdit = true);

    try {
      final profile = await SupabaseService.loadCurrentProfile();
      final userId = (profile['user_id'] ?? '').toString();
      final allActivities = await SupabaseService.loadActivitiesSafe(
        userId: userId,
        ascending: false,
        includeDeleted: true,
      );

      if (!mounted) return;
      if (allActivities.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Zatím nemáte žádné aktivity.')),
        );
        setState(() => _isLoadingActivityEdit = false);
        return;
      }

      final keptById = <int, bool>{
        for (final activity in allActivities)
          if (activity['id'] is int)
            activity['id'] as int: activity['deleted'] != true,
      };

      setState(() {
        _userActivities = allActivities;
        _activityKeptById = keptById;
        _isEditingActivities = true;
        _isLoadingActivityEdit = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoadingActivityEdit = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Aktivity se nepodařilo načíst: $e')),
      );
    }
  }

  Future<void> _cancelEditingActivities() async {
    setState(() {
      _isEditingActivities = false;
      _activityKeptById = {};
    });
    await _loadData();
  }

  Future<void> _saveActivityChanges() async {
    setState(() => _isSavingActivities = true);
    try {
      final profile = await SupabaseService.loadCurrentProfile();
      final userId = (profile['user_id'] ?? '').toString();
      final toDelete = <int>[];
      final toRestore = <int>[];

      for (final activity in _userActivities) {
        final id = activity['id'];
        if (id is! int) continue;
        final wasDeleted = activity['deleted'] == true;
        final staysKept = _activityKeptById[id] ?? true;
        if (wasDeleted && staysKept) {
          toRestore.add(id);
        } else if (!wasDeleted && !staysKept) {
          toDelete.add(id);
        }
      }

      if (toDelete.isNotEmpty) {
        await SupabaseService.deleteActivitiesByIds(toDelete);
      }
      if (toRestore.isNotEmpty) {
        await SupabaseService.restoreActivitiesByIds(toRestore);
      }

      final refreshed = await SupabaseService.loadActivitiesSafe(
        userId: userId,
        ascending: false,
      );
      if (!mounted) return;
      setState(() {
        _userActivities = refreshed;
        _activityKeptById = {};
        _isEditingActivities = false;
        _isSavingActivities = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Aktivity byly aktualizovány.')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSavingActivities = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Uložení se nezdařilo: $e')));
    }
  }
}
