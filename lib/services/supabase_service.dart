import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../utils/helpers.dart';
import '../utils/health_helper.dart';

const String kSupabaseUrl = 'https://xfnfzgragzlwhefniawp.supabase.co';
const String kSupabasePublishableKey =
  'sb_publishable_3BzkICJSF9v52DDBZwPcrg_Zyi_JgJi';

class SupabaseService {
  static final client = Supabase.instance.client;

  /// Smaže účet přihlášeného uživatele včetně jeho aktivit a profilu
  /// (edge funkce delete-account) a odhlásí ho.
  static Future<void> deleteCurrentAccount() async {
    Object? body;
    try {
      body = (await client.functions.invoke('delete-account')).data;
    } on FunctionException catch (e) {
      body = e.details;
    }
    final data = body is Map ? Map<String, dynamic>.from(body) : <String, dynamic>{};
    if (data['ok'] != true) {
      throw Exception(data['error']?.toString() ?? 'Účet se nepodařilo smazat.');
    }
    try {
      await client.auth.signOut(scope: SignOutScope.local);
    } catch (e) {
      debugPrint('Local sign-out after account deletion failed: $e');
    }
  }

  static Future<Map<String, dynamic>> loadCurrentProfile() async {
    final user = client.auth.currentUser;
    if (user == null) throw Exception('No authenticated user');

    final profile = await client.from('profiles').select(
      'user_id, runner_name, team_id, team_name, avatar_base64, last_sync_at',
    ).eq('user_id', user.id).maybeSingle();
    if (profile != null) return Map<String, dynamic>.from(profile);

    final metadata = user.userMetadata ?? {};
    final fallback = <String, dynamic>{
      'user_id': user.id,
      'runner_name': (metadata['runner_name'] ?? 'Anonymní běžec').toString(),
      'team_id': int.tryParse(metadata['team_id']?.toString() ?? ''),
      'team_name': metadata['team_name']?.toString(),
      'avatar_base64': metadata['avatar_base64']?.toString(),
    };
    await client.from('profiles').upsert(fallback, onConflict: 'user_id');
    return fallback;
  }

  static Future<void> saveCurrentProfile({
    required String runnerName,
    required int? teamId,
    required String? teamName,
    required String? avatarBase64,
  }) async {
    final userId = await requireAuthenticatedUserId();
    await client.from('profiles').upsert({
      'user_id': userId,
      'runner_name': runnerName,
      'team_id': teamId,
      'team_name': teamName,
      'avatar_base64': avatarBase64,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'user_id');
  }

  static Future<void> saveLastActivitySync(DateTime time) async {
    final userId = await requireAuthenticatedUserId();
    await client.from('profiles').update({
      'last_sync_at': time.toUtc().toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('user_id', userId);
  }

  static Future<DateTime?> loadLastActivityUploadAt({
    required String runnerName,
    required String teamName,
    required String userId,
  }) async {
    final activities = await loadActivitiesSafe(
      runnerName: runnerName,
      teamName: teamName,
      userId: userId,
      ascending: false,
    );
    DateTime? latestUploadAt;
    for (final activity in activities) {
      final uploadedAt = DateTime.tryParse(
        (activity['created_at'] ?? '').toString(),
      );
      if (uploadedAt != null &&
          (latestUploadAt == null || uploadedAt.isAfter(latestUploadAt))) {
        latestUploadAt = uploadedAt;
      }
    }
    return latestUploadAt;
  }

  // Aktivity se nemažou fyzicky, jen se označí jako deleted, aby je sync znovu neobnovil.
  static Future<void> deleteCurrentUserActivities({
    required String runnerName,
    required String teamName,
  }) async {
    final userId = await requireAuthenticatedUserId();
    await client
        .from('activities')
        .update({'deleted': true})
        .eq('user_id', userId)
        .eq('runner_name', runnerName.trim())
        .eq('team_name', teamName.trim());
  }

  static Future<void> deleteActivityById(int id) async {
    final userId = await requireAuthenticatedUserId();
    await client.from('activities').update({'deleted': true}).eq('id', id).eq('user_id', userId);
  }

  static Future<void> deleteActivitiesByIds(List<int> ids) async {
    if (ids.isEmpty) return;
    final userId = await requireAuthenticatedUserId();
    await client.from('activities').update({'deleted': true}).inFilter('id', ids).eq('user_id', userId);
  }

  static Future<void> restoreActivitiesByIds(List<int> ids) async {
    if (ids.isEmpty) return;
    final userId = await requireAuthenticatedUserId();
    await client.from('activities').update({'deleted': false}).inFilter('id', ids).eq('user_id', userId);
  }

  /// Smaže neukončenou výzvu, kterou založil přihlášený uživatel.
  static Future<void> deleteChallengeById(int id) async {
    final userId = await requireAuthenticatedUserId();
    // RLS nepovolené smazání tiše přeskočí, proto kontrolujeme vrácené řádky.
    final deleted = await client
        .from('challenges')
        .delete()
        .eq('id', id)
        .eq('originator_id', userId)
        .select('id');
    if (deleted.isEmpty) {
      throw Exception('Výzvu může smazat jen její zakladatel, dokud není ukončená.');
    }
  }

  static Future<String> requireAuthenticatedUserId() async {
    await client.auth.refreshSession();
    final user = client.auth.currentUser;
    final session = client.auth.currentSession;
    final accessToken = session?.accessToken;
    if (user == null || session == null || accessToken == null || accessToken.isEmpty) {
      throw Exception('Session missing (user/session/token)');
    }
    final payload = tryDecodeJwtPayload(accessToken);
    final role = (payload?['role'] ?? '').toString();
    final sub = (payload?['sub'] ?? '').toString();
    if (role != 'authenticated' || sub.isEmpty || sub != user.id) {
      throw Exception('Invalid auth token context (role=$role, sub=$sub, user=${user.id})');
    }
    return user.id;
  }

  static Future<List<Map<String, dynamic>>> fetchPublicRows({
    required String table,
    required String select,
    String? orderColumn,
    bool ascending = true,
    Map<String, String>? extraQuery,
  }) async {
    final query = <String, String>{'select': select};
    if (extraQuery != null) query.addAll(extraQuery);
    if (orderColumn != null && orderColumn.isNotEmpty) {
      query['order'] = '$orderColumn.${ascending ? 'asc' : 'desc'}';
    }

    final uri = Uri.parse('$kSupabaseUrl/rest/v1/$table').replace(queryParameters: query);
    final httpClient = HttpClient();
    try {
      final request = await httpClient.getUrl(uri);
      request.headers.set('apikey', kSupabasePublishableKey);
      request.headers.set('Authorization', 'Bearer $kSupabasePublishableKey');
      request.headers.set('Accept', 'application/json');

      final response = await request.close();
      final body = await utf8.decodeStream(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('public REST $table failed: HTTP ${response.statusCode}, body=$body');
      }
      return List<Map<String, dynamic>>.from(jsonDecode(body));
    } finally {
      httpClient.close(force: true);
    }
  }

  static Future<void> insertRowViaRestWithSession({
    required String table,
    required Map<String, dynamic> payload,
  }) async {
    final accessToken = client.auth.currentSession?.accessToken;
    if (accessToken == null || accessToken.isEmpty) {
      throw Exception('Missing authenticated session token for REST insert into $table');
    }

    final uri = Uri.parse('$kSupabaseUrl/rest/v1/$table');
    final httpClient = HttpClient();
    httpClient.userAgent = 'Mozilla/5.0 (Android 14; Mobile; rv:128.0) FlutterTeamRun/1.0';
    try {
      final request = await httpClient.postUrl(uri);
      request.headers.set('apikey', kSupabasePublishableKey);
      request.headers.set('Authorization', 'Bearer $accessToken');
      request.headers.set('Content-Type', 'application/json; charset=utf-8');
      request.headers.set('Content-Profile', 'public');
      request.headers.set('Accept-Profile', 'public');
      request.headers.set('Accept', 'application/json');
      request.headers.set('Prefer', 'return=minimal');
      final bodyBytes = utf8.encode(jsonEncode(payload));
      request.contentLength = bodyBytes.length;
      request.add(bodyBytes);

      final response = await request.close();
      final body = await utf8.decodeStream(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(
          'REST insert $table failed: HTTP ${response.statusCode}, '
          'contentType=${response.headers.contentType}, body=$body, payload=${jsonEncode(payload)}',
        );
      }
    } finally {
      httpClient.close(force: true);
    }
  }

  static Future<List<Map<String, dynamic>>> loadTeamsSafe({bool ascending = true}) async {
    final data = await _loadWithFallbacks([
      _FallbackAttempt(
        context: 'teams public REST read failed',
        load: () => fetchPublicRows(table: 'teams', select: 'id,name,km,originator_id', orderColumn: 'id', ascending: ascending),
      ),
      _FallbackAttempt(
        context: 'teams select failed',
        load: () => client.from('teams').select('id, name, km, originator_id').order('id', ascending: ascending),
      ),
    ], 'teams load');

    return List<Map<String, dynamic>>.from(data).map((row) {
      final normalized = Map<String, dynamic>.from(row);
      normalized['name'] = (normalized['name'] ?? '').toString();
      normalized['km'] = (normalized['km'] as num?)?.toDouble() ?? 0.0;
      normalized['originator_id'] = normalized['originator_id']?.toString();
      return normalized;
    }).toList();
  }

  static Future<List<Map<String, dynamic>>> loadActivitiesSafe({
    String? runnerName,
    String? teamName,
    String? userId,
    bool ascending = false,
    bool includeDeleted = false,
  }) async {
    await requireAuthenticatedUserId();

    final data = await _loadWithFallbacks([
      _FallbackAttempt(
        context: 'activities select failed',
        load: () => client.from('activities').select('id, user_id, team_name, runner_name, km, start_time, end_time, created_at, deleted'),
      ),
      _FallbackAttempt(
        context: 'activities public REST read failed',
        load: () => fetchPublicRows(
          table: 'activities',
          select: 'id,user_id,team_name,runner_name,km,start_time,end_time,created_at,deleted',
          orderColumn: null,
        ),
      ),
      _FallbackAttempt(
        context: 'activities minimal read failed',
        load: () => client.from('activities').select('user_id, team_name, runner_name, km, start_time, end_time, created_at, deleted'),
      ),
    ], 'activities load');

    final activities = List<Map<String, dynamic>>.from(data).map((row) {
      final normalized = Map<String, dynamic>.from(row);
      normalized['team_name'] = (normalized['team_name'] ?? '').toString();
      normalized['runner_name'] = (normalized['runner_name'] ?? '').toString();
      normalized['user_id'] = normalized['user_id']?.toString();
      normalized['km'] = (normalized['km'] as num?)?.toDouble() ?? 0.0;
      normalized['deleted'] = normalized['deleted'] == true;
      return normalized;
    }).where((activity) {
      final matchesRunner = runnerName == null || runnerName.isEmpty || activity['runner_name'] == runnerName;
      final matchesTeam = teamName == null || teamName.isEmpty || activity['team_name'] == teamName;
      final matchesUser = userId == null || activity['user_id'] == userId;
      final matchesDeleted = includeDeleted || activity['deleted'] != true;
      return matchesRunner && matchesTeam && matchesUser && matchesDeleted;
    }).toList();
    activities.sort((left, right) {
      final leftTime = DateTime.tryParse((left['start_time'] ?? '').toString());
      final rightTime = DateTime.tryParse((right['start_time'] ?? '').toString());
      final comparison = (leftTime ?? DateTime.fromMillisecondsSinceEpoch(0)).compareTo(
        rightTime ?? DateTime.fromMillisecondsSinceEpoch(0),
      );
      return ascending ? comparison : -comparison;
    });
    return activities;
  }

  static Future<List<Map<String, dynamic>>> loadChallengesSafe({bool ascending = false}) async {
    final data = await _loadWithFallbacks([
      _FallbackAttempt(
        context: 'challenges public REST read failed',
        load: () => fetchPublicRows(
          table: 'challenges',
          select: 'id,name,start_date,end_date,distance,team_names,winner_team,is_active,originator_id',
          orderColumn: 'start_date',
          ascending: ascending,
        ),
      ),
      _FallbackAttempt(
        context: 'challenges select failed',
        load: () => client.from('challenges').select('id, name, start_date, end_date, distance, team_names, winner_team, is_active, originator_id').order('start_date', ascending: ascending),
      ),
    ], 'challenges load');

    return List<Map<String, dynamic>>.from(data).map((row) {
      final normalized = Map<String, dynamic>.from(row);
      normalized['name'] = (normalized['name'] ?? '').toString();
      normalized['team_names'] = (normalized['team_names'] ?? '').toString();
      normalized['is_active'] = normalized['is_active'] == false ? false : true;
      normalized['distance'] = (normalized['distance'] as num?)?.toDouble() ?? 0.0;
      return normalized;
    }).toList();
  }

  static Future<int> restoreActivities({
    required String runnerName,
    required String teamName,
    required Function(String) onStatusUpdate,
    required DateTime startTime,
    VoidCallback? onNoRunningSessions,
  }) async {
    if (!HealthHelper.isSupported) {
      onStatusUpdate('Synchronizace s ${HealthHelper.providerName} není na této platformě podporována.');
      return 0;
    }
    final client = Supabase.instance.client;
    try {
      onStatusUpdate('Ověřuji přihlášení...');
      await requireAuthenticatedUserId();
      debugPrint('Activity restore: authenticated session verified');
      onStatusUpdate('Konfiguruji Health...');
      debugPrint('Activity restore: Health configuration delegated to HealthHelper');

      final now = DateTime.now();

      onStatusUpdate('Ověřuji přístup k ${HealthHelper.providerName}...');
      if (!await HealthHelper.requestDistanceAccess()) {
        throw Exception('${HealthHelper.providerName} nepovolil čtení vzdálenosti nebo historických dat.');
      }

      onStatusUpdate('Hledám běžecké aktivity...');
      final runningSessions = await _loadRunningSessionRanges(startTime, now);
      debugPrint('Activity restore: found ${runningSessions.length} running sessions');
      if (runningSessions.isEmpty) {
        onNoRunningSessions?.call();
        onStatusUpdate('V ${HealthHelper.providerName} nebyla nalezena žádná běžecká aktivita (typ Running).');
        return 0;
      }

      final safeRunnerName = runnerName.trim();
      final safeTeamName = teamName.trim();
      final userId = await requireAuthenticatedUserId();

      // Zahrnujeme i smazané aktivity, aby se ručně smazaný import znovu neobnovil.
      final existingActivities = await loadActivitiesSafe(
        runnerName: safeRunnerName,
        userId: userId,
        ascending: false,
        includeDeleted: true,
      );
      final existingActivityKeys = existingActivities.map(_activityTimeKey).toSet();
      final sourceActivityKeys = <String>{};
      final List<Map<String, dynamic>> toInsert = [];

      // Pro každý nalezený běh dohledáme vzdálenost pouze v jeho časovém rozsahu.
      onStatusUpdate('Načítám vzdálenost pro ${runningSessions.length} nalezených běhů...');
      for (final session in runningSessions) {
        final start = session.start.toUtc();
        final end = session.end.toUtc();
        if (start.isAfter(end)) continue;

        // Nativní dotaz omezený na aplikaci, která běh zapsala - zamezuje
        // dvojímu součtu vzdálenosti z více zdrojů (telefon + hodinky apod.).
        final meters = await HealthHelper.loadSessionDistanceMetersNative(
          start: session.start,
          end: session.end,
          originPackage: session.originPackage,
        );
        if (meters <= 10) continue;

        final km = meters / 1000.0;
        if (km <= 0 || safeRunnerName.isEmpty || safeTeamName.isEmpty) continue;

        final activityKey = _activityTimeKeyFromDates(start, end);
        if (existingActivityKeys.contains(activityKey) || !sourceActivityKeys.add(activityKey)) {
          continue;
        }

        toInsert.add({
          'user_id': userId,
          'team_name': safeTeamName,
          'runner_name': safeRunnerName,
          'km': double.parse(km.toStringAsFixed(3)),
          'start_time': start.toIso8601String(),
          'end_time': end.toIso8601String(),
        });
      }

      if (toInsert.isEmpty) {
        onStatusUpdate('Nalezené běhy neobsahovaly žádnou naměřenou vzdálenost.');
        return 0;
      }

      onStatusUpdate('Vkládám ${toInsert.length} aktivit...');
      debugPrint('Activity restore: first payload=${jsonEncode(toInsert.first)}');

      final insertPayload = toInsert.take(50).toList();
      if (insertPayload.length != toInsert.length) {
        debugPrint('Bulk insert split: ${toInsert.length} rows -> ${insertPayload.length}');
      }

      var insertedCount = 0;
      Object? lastInsertError;
      for (final row in insertPayload) {
        try {
          debugPrint('Activity restore: calling activities insert');
          await client.from('activities').insert(row);
          insertedCount++;
          debugPrint('Activity restore: activities insert succeeded');
        } catch (e) {
          debugPrint(
            'Rejected activity row: ${formatBackendError(e, context: 'activities insert')}',
          );
          lastInsertError = e;
        }
      }

      if (insertedCount == 0) {
        throw Exception('Nepodařilo se uložit žádnou aktivitu do Supabase: $lastInsertError');
      }

      onStatusUpdate('Obnova dokončena. Uloženo $insertedCount aktivit.');
      return insertedCount;
    } catch (e) {
      onStatusUpdate(formatBackendError(e, context: 'Uložení aktivit selhalo'));
      rethrow;
    }
  }

  static Future<List<RunningSession>> _loadRunningSessionRanges(DateTime startTime, DateTime endTime) async {
    if (!HealthHelper.isSupported) return const <RunningSession>[];
    return HealthHelper.loadRunningSessionsFromNative(startTime, endTime);
  }

  static String _activityTimeKey(Map<String, dynamic> activity) {
    final start = DateTime.tryParse((activity['start_time'] ?? '').toString());
    final end = DateTime.tryParse((activity['end_time'] ?? '').toString());
    return _activityTimeKeyFromDates(start, end);
  }

  static String _activityTimeKeyFromDates(DateTime? start, DateTime? end) {
    return '${start?.toUtc().millisecondsSinceEpoch ?? -1}:${end?.toUtc().millisecondsSinceEpoch ?? -1}';
  }

  static Future<dynamic> _loadWithFallbacks(List<_FallbackAttempt> attempts, String failureLabel) async {
    Object? lastError;
    for (final attempt in attempts) {
      try {
        return await attempt.load();
      } catch (e) {
        debugPrint(formatBackendError(e, context: attempt.context));
        lastError = e;
      }
    }
    throw Exception('$failureLabel failed: $lastError');
  }
}

class _FallbackAttempt {
  final String context;
  final Future<dynamic> Function() load;
  const _FallbackAttempt({required this.context, required this.load});
}

