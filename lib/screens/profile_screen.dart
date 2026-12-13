import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/supabase_service.dart';
import '../utils/health_consent.dart';
import '../utils/health_helper.dart';
import 'app_menu.dart';
import 'auth_screen.dart';
import 'debug_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _supabase = Supabase.instance.client;
  final _imagePicker = ImagePicker();
  final TextEditingController _nameController = TextEditingController();
  String? _avatarBase64;
  bool _isLoading = true;
  bool _isSavingProfile = false;
  List<Map<String, dynamic>> _availableTeams = [];
  List<Map<String, dynamic>> _userActivities = [];
  Map<int, bool> _activityKeptById = {};
  int? _selectedTeamId;
  int? _initialTeamId;
  bool _isEditingActivities = false;
  bool _isLoadingActivityEdit = false;
  bool _isSavingActivities = false;
  bool _isDeletingAccount = false;
  bool? _healthSharingConsent;
  bool _showAllActivities = false;

  static const _collapsedActivityCount = 5;

  int get _visibleActivityCount =>
      _isEditingActivities || _showAllActivities
          ? _userActivities.length
          : _userActivities.length.clamp(0, _collapsedActivityCount);

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final user = _supabase.auth.currentUser;
    Map<String, dynamic>? profile;
    String? runnerName;
    if (user != null) {
      profile = await SupabaseService.loadCurrentProfile();
      runnerName = (profile['runner_name'] ?? '').toString().trim();
      _nameController.text = runnerName;
      _avatarBase64 = profile['avatar_base64']?.toString();
      _selectedTeamId = profile['team_id'] is int
          ? profile['team_id']
          : int.tryParse(profile['team_id']?.toString() ?? '');
      _initialTeamId = _selectedTeamId;
    }

    final teams = await SupabaseService.loadTeamsSafe();
    final activities = await SupabaseService.loadActivitiesSafe(
      runnerName: runnerName,
      userId: user?.id,
      ascending: false,
    );

    final healthSharingConsent = user != null && HealthHelper.isSupported
        ? await HealthConsent.get(user.id)
        : null;

    if (!mounted) return;
    setState(() {
      _healthSharingConsent = healthSharingConsent;
      _availableTeams = teams;
      _userActivities = activities;
      _isLoading = false;
    });
  }

  Future<void> _saveProfile() async {
    setState(() => _isSavingProfile = true);
    try {
      final selectedTeam =
          _availableTeams.firstWhere((t) => t['id'] == _selectedTeamId);
      await SupabaseService.saveCurrentProfile(
        runnerName: _nameController.text.trim(),
        teamId: _selectedTeamId,
        teamName: selectedTeam['name'].toString(),
        avatarBase64: _avatarBase64,
      );
      if (_selectedTeamId != _initialTeamId) _initialTeamId = _selectedTeamId;
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Profil uložen.')));
      }
    } catch (e) {
      debugPrint(e.toString());
    }
    if (mounted) setState(() => _isSavingProfile = false);
  }

  Future<void> _pickProfileImage() async {
    try {
      final image = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 75,
        maxWidth: 800,
        maxHeight: 800,
      );
      if (image == null) return;

      final imageBytes = await image.readAsBytes();
      if (!mounted) return;
      setState(() => _avatarBase64 = base64Encode(imageBytes));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Fotografii se nepodařilo načíst: $e')),
      );
    }
  }

  ImageProvider<Object>? _profileImage() {
    final avatar = _avatarBase64?.trim();
    if (avatar == null || avatar.isEmpty) return null;
    try {
      return MemoryImage(base64Decode(avatar));
    } on FormatException {
      debugPrint('Profilový obrázek má neplatný base64 formát.');
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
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
        actions: [buildAppMenu(context)],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              // Keep the last item clear of the system navigation bar.
              padding: EdgeInsets.fromLTRB(
                  16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
              child: Column(children: [
                GestureDetector(
                  onTap: _pickProfileImage,
                  child: Stack(
                    alignment: Alignment.bottomRight,
                    children: [
                      CircleAvatar(
                        radius: 46,
                        backgroundImage: _profileImage(),
                        child: _profileImage() == null
                            ? const Icon(Icons.person, size: 46)
                            : null,
                      ),
                      Container(
                        decoration: const BoxDecoration(
                          color: Colors.orange,
                          shape: BoxShape.circle,
                        ),
                        padding: const EdgeInsets.all(7),
                        child: const Icon(Icons.edit,
                            color: Colors.white, size: 18),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                    controller: _nameController,
                    decoration: const InputDecoration(
                        labelText: 'Jméno', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  isExpanded: true,
                  initialValue: _selectedTeamId,
                  items: _availableTeams
                      .map((t) => DropdownMenuItem<int>(
                          value: t['id'] as int, child: Text(t['name'])))
                      .toList(),
                  onChanged: (v) => setState(() => _selectedTeamId = v),
                  decoration: const InputDecoration(
                      labelText: 'Tým', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 20),
                ElevatedButton(
                  onPressed: _isSavingProfile ? null : _saveProfile,
                  style:
                      ElevatedButton.styleFrom(backgroundColor: Colors.orange),
                  child: const Text('Uložit změny'),
                ),
                if (HealthHelper.isSupported) ...[
                  const SizedBox(height: 16),
                  Card(
                    margin: EdgeInsets.zero,
                    child: SwitchListTile(
                      secondary: const Icon(Icons.favorite_outline),
                      title: const Text('Sdílet běhy s týmem'),
                      subtitle: Text(
                        'Odesílá čas a vzdálenost běhů z '
                        '${HealthHelper.providerName} do týmových výzev.',
                      ),
                      value: _healthSharingConsent == true,
                      onChanged: _setHealthSharingConsent,
                    ),
                  ),
                ],
                const SizedBox(height: 24),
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
                if (_userActivities.isEmpty && !_isEditingActivities)
                  const Text('Zatím nemáte žádné aktivity.')
                else
                  ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _visibleActivityCount,
                    itemBuilder: (context, index) {
                      final activity = _userActivities[index];
                      final id = activity['id'];
                      final isKept =
                          id is int ? (_activityKeptById[id] ?? true) : true;
                      final teamName =
                          (activity['team_name'] ?? 'Neznámý tým').toString();
                      final km = (activity['km'] as num?)?.toDouble() ?? 0.0;
                      final startTime = activity['start_time'] ??
                          activity['created_at'] ??
                          '';
                      final formattedDate =
                          _formatActivityDate(startTime.toString());

                      return Card(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        color: _isEditingActivities && !isKept
                            ? Colors.grey.shade200
                            : null,
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundImage: isKept ? _profileImage() : null,
                            backgroundColor:
                                isKept ? null : Colors.grey.shade400,
                            child: _profileImage() == null
                                ? const Icon(Icons.person)
                                : null,
                          ),
                          title: Text(
                            teamName,
                            style: TextStyle(
                              color: _isEditingActivities && !isKept
                                  ? Colors.grey.shade700
                                  : null,
                            ),
                          ),
                          subtitle: Text(
                            formattedDate,
                            style: TextStyle(
                              color: _isEditingActivities && !isKept
                                  ? Colors.grey
                                  : null,
                            ),
                          ),
                          trailing: _isEditingActivities
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '${km.toStringAsFixed(1)} km',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: !isKept
                                            ? Colors.grey
                                            : Colors.orange,
                                      ),
                                    ),
                                    Checkbox(
                                      value: isKept,
                                      onChanged: id is int
                                          ? (value) => setState(() =>
                                              _activityKeptById[id] =
                                                  value ?? false)
                                          : null,
                                    ),
                                  ],
                                )
                              : Text(
                                  '${km.toStringAsFixed(1)} km',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Colors.orange),
                                ),
                          onTap: _isEditingActivities && id is int
                              ? () => setState(
                                  () => _activityKeptById[id] = !isKept)
                              : null,
                        ),
                      );
                    },
                  ),
                if (!_isEditingActivities &&
                    _userActivities.length > _collapsedActivityCount)
                  TextButton.icon(
                    onPressed: () => setState(
                        () => _showAllActivities = !_showAllActivities),
                    icon: Icon(_showAllActivities
                        ? Icons.expand_less
                        : Icons.expand_more),
                    label: Text(_showAllActivities
                        ? 'Zobrazit méně'
                        : 'Zobrazit všechny (${_userActivities.length})'),
                  ),
                const SizedBox(height: 24),
                const Divider(),
                TextButton.icon(
                  onPressed: _isDeletingAccount ? null : _confirmDeleteAccount,
                  icon: _isDeletingAccount
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.delete_forever),
                  label: const Text('Smazat účet'),
                  style: TextButton.styleFrom(foregroundColor: Colors.red),
                ),
              ]),
            ),
    );
  }

  Future<void> _setHealthSharingConsent(bool enable) async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) return;
    if (enable && !await HealthConsent.showDialogFor(context)) return;
    await HealthConsent.set(userId, enable);
    if (!mounted) return;
    setState(() => _healthSharingConsent = enable);
    if (!enable) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Nové běhy se už nebudou odesílat. Dříve odeslané běhy '
            'můžete smazat v seznamu aktivit níže.',
          ),
        ),
      );
    }
  }

  Future<void> _confirmDeleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Smazat účet?'),
        content: const Text(
          'Účet, profil a všechny vaše aktivity budou nevratně smazány. '
          'Týmy a výzvy, které jste založili, zůstanou ostatním členům zachované.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Zrušit'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Smazat účet'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isDeletingAccount = true);
    try {
      await SupabaseService.deleteCurrentAccount();
      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const AuthScreen()),
        (route) => false,
      );
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Účet byl smazán.')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isDeletingAccount = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Účet se nepodařilo smazat: $e')),
      );
    }
  }

  Future<void> _startEditingActivities() async {
    setState(() => _isLoadingActivityEdit = true);

    try {
      final profile = await SupabaseService.loadCurrentProfile();
      final runnerName = (profile['runner_name'] ?? '').toString().trim();
      final userId = (profile['user_id'] ?? '').toString();
      final allActivities = await SupabaseService.loadActivitiesSafe(
        runnerName: runnerName,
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
      final runnerName = (profile['runner_name'] ?? '').toString().trim();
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
        runnerName: runnerName,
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

  String _formatActivityDate(String rawValue) {
    final parsed = DateTime.tryParse(rawValue)?.toLocal();
    if (parsed == null) return 'Neznámé datum';
    return '${parsed.day.toString().padLeft(2, '0')}.${parsed.month.toString().padLeft(2, '0')}.${parsed.year} ${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}';
  }
}
