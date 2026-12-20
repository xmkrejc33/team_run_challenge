import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../services/background_sync.dart';
import '../services/supabase_service.dart';
import '../utils/health_consent.dart';
import '../utils/health_helper.dart';
import '../widgets/background_sync_prompt.dart';
import '../widgets/runner_header.dart';
import 'app_menu.dart';
import 'auth_screen.dart';

/// Nastavení účtu: avatar, jméno, tým, sdílení běhů a smazání účtu.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _supabase = SupabaseService.client;
  final _imagePicker = ImagePicker();
  final TextEditingController _nameController = TextEditingController();
  String? _avatarBase64;
  ImageProvider? _avatar;
  List<Map<String, dynamic>> _availableTeams = [];
  int? _selectedTeamId;
  bool? _healthSharingConsent;
  bool _isLoading = true;
  bool _isSavingProfile = false;
  bool _isDeletingAccount = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    final profile = await SupabaseService.loadCurrentProfile();
    final teams = await SupabaseService.loadTeamsSafe();
    final healthSharingConsent = HealthHelper.isSupported
        ? await HealthConsent.get(profile['user_id'].toString())
        : null;

    if (!mounted) return;
    setState(() {
      _nameController.text = (profile['runner_name'] ?? '').toString().trim();
      _avatarBase64 = profile['avatar_base64']?.toString();
      _avatar = decodeAvatar(_avatarBase64);
      _selectedTeamId = int.tryParse(profile['team_id']?.toString() ?? '');
      _availableTeams = teams;
      _healthSharingConsent = healthSharingConsent;
      _isLoading = false;
    });
  }

  Future<void> _saveProfile() async {
    setState(() => _isSavingProfile = true);
    try {
      final selectedTeam =
          _availableTeams.where((t) => t['id'] == _selectedTeamId).firstOrNull;
      if (selectedTeam == null) throw Exception('Vyberte tým.');
      await SupabaseService.saveCurrentProfile(
        runnerName: _nameController.text.trim(),
        teamId: _selectedTeamId,
        teamName: selectedTeam['name'].toString(),
        avatarBase64: _avatarBase64,
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Nastavení uloženo.')));
      }
    } catch (e) {
      debugPrint('Uložení nastavení selhalo: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Uložení se nezdařilo: $e')),
        );
      }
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
      setState(() {
        _avatarBase64 = base64Encode(imageBytes);
        _avatar = MemoryImage(imageBytes);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Fotografii se nepodařilo načíst: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Nastavení'),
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildSection('Osobní údaje', _buildPersonalFields()),
                  if (HealthHelper.isSupported)
                    _buildSection(
                      'Sdílení',
                      Column(
                        children: [
                          SwitchListTile(
                            secondary: const Icon(Icons.favorite_outline),
                            title: const Text('Sdílet běhy s týmem'),
                            subtitle: Text(
                              'Odesílá čas a vzdálenost běhů z '
                              '${HealthHelper.providerName} do týmových výzev.',
                            ),
                            value: _healthSharingConsent == true,
                            onChanged: _setHealthSharingConsent,
                          ),
                          if (BackgroundSync.isSupported)
                            BackgroundSyncTiles(
                              // Po změně souhlasu se stav načte znovu.
                              key: ValueKey(_healthSharingConsent),
                              sharingEnabled: _healthSharingConsent == true,
                            ),
                        ],
                      ),
                    ),
                  _buildSection(
                    'Účet',
                    ListTile(
                      iconColor: Colors.red,
                      textColor: Colors.red,
                      leading: _isDeletingAccount
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.delete_forever),
                      title: const Text('Smazat účet'),
                      subtitle: const Text(
                          'Nevratně smaže účet, profil a všechny vaše běhy.'),
                      onTap: _isDeletingAccount ? null : _confirmDeleteAccount,
                    ),
                  ),
                  FilledButton(
                    onPressed: _isSavingProfile ? null : _saveProfile,
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.orange,
                      minimumSize: const Size.fromHeight(48),
                    ),
                    child: const Text('Uložit změny'),
                  ),
                ],
              ),
            ),
    );
  }

  /// Nadpis a pod ním karta; všechny části nastavení vypadají stejně.
  Widget _buildSection(String title, Widget child) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              title,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
          ),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: SizedBox(width: double.infinity, child: child),
          ),
        ],
      ),
    );
  }

  Widget _buildPersonalFields() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          GestureDetector(
            onTap: _pickProfileImage,
            child: Stack(
              alignment: Alignment.bottomRight,
              children: [
                CircleAvatar(
                  radius: 46,
                  backgroundImage: _avatar,
                  child: _avatar == null
                      ? const Icon(Icons.person, size: 46)
                      : null,
                ),
                Container(
                  decoration: const BoxDecoration(
                    color: Colors.orange,
                    shape: BoxShape.circle,
                  ),
                  padding: const EdgeInsets.all(7),
                  child: const Icon(Icons.edit, color: Colors.white, size: 18),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _nameController,
            decoration: const InputDecoration(
                labelText: 'Jméno', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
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
        ],
      ),
    );
  }

  Future<void> _setHealthSharingConsent(bool enable) async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) return;
    if (enable && !await HealthConsent.showDialogFor(context)) return;
    await HealthConsent.set(userId, enable);
    if (!enable) await BackgroundSync.disable();
    if (!mounted) return;
    setState(() => _healthSharingConsent = enable);
    if (!enable) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Nové běhy se už nebudou odesílat. Dříve odeslané běhy '
            'můžete smazat v Profilu přes Upravit aktivity.',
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
}
