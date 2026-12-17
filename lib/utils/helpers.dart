import 'dart:convert';
import 'package:supabase_flutter/supabase_flutter.dart';

String formatBackendError(Object error, {String? context}) {
  final prefix = context == null || context.isEmpty ? '' : '$context: ';
  if (error is PostgrestException) {
    final code = error.code ?? '-';
    final message = error.message;
    final details = error.details ?? '-';
    final hint = error.hint ?? '-';
    return '${prefix}code=$code, message=$message, details=$details, hint=$hint';
  }
  return '$prefix$error';
}

Map<String, dynamic>? tryDecodeJwtPayload(String token) {
  try {
    final parts = token.split('.');
    if (parts.length < 2) return null;
    final normalized = base64Url.normalize(parts[1]);
    final payloadRaw = utf8.decode(base64Url.decode(normalized));
    final payload = jsonDecode(payloadRaw);
    if (payload is Map<String, dynamic>) return payload;
    return null;
  } catch (_) {
    return null;
  }
}

bool isRlsViolationError(Object error) {
  final lower = formatBackendError(error).toLowerCase();
  return lower.contains('42501') ||
      lower.contains('row-level security') ||
      lower.contains('rls');
}

String formatDateParts(DateTime dateTime, {bool includeTime = true}) {
  final day = dateTime.day.toString().padLeft(2, '0');
  final month = dateTime.month.toString().padLeft(2, '0');
  final year = dateTime.year.toString();
  if (!includeTime) return '$day.$month.$year';
  final hour = dateTime.hour.toString().padLeft(2, '0');
  final minute = dateTime.minute.toString().padLeft(2, '0');
  return '$day.$month.$year $hour:$minute';
}

String formatDateTimeOrDash(DateTime? dateTime, {bool includeTime = true}) {
  if (dateTime == null) return '--.--.---- --:--';
  return formatDateParts(dateTime, includeTime: includeTime);
}

List<String> parseCsvLabels(String rawTeamNames) {
  return rawTeamNames
      .split(',')
      .map((name) => name.trim())
      .where((name) => name.isNotEmpty)
      .toList();
}

Set<String> parseCsvLowerSet(String rawTeamNames) {
  return parseCsvLabels(rawTeamNames).map((name) => name.toLowerCase()).toSet();
}

/// Výzvy týmů, za které běžec běhá ([teamName]) nebo dříve běhal.
List<Map<String, dynamic>> challengesForRunner({
  required List<Map<String, dynamic>> challenges,
  required List<Map<String, dynamic>> activities,
  required String teamName,
}) {
  final runnerTeams = {
    teamName.trim().toLowerCase(),
    for (final activity in activities)
      (activity['team_name'] ?? '').toString().trim().toLowerCase(),
  };
  return challenges
      .where((challenge) =>
          parseCsvLowerSet((challenge['team_names'] ?? '').toString())
              .any(runnerTeams.contains))
      .toList();
}

/// Započítává se běh do výzvy? Stejná pravidla jako na domovské stránce:
/// běh za tým, který se výzvy účastní, mezi jejím začátkem a koncem.
bool isActivityInChallenge(
  Map<String, dynamic> activity,
  Map<String, dynamic> challenge,
) {
  final teams = parseCsvLowerSet((challenge['team_names'] ?? '').toString());
  final team = (activity['team_name'] ?? '').toString().trim().toLowerCase();
  if (!teams.contains(team)) return false;

  final time = DateTime.tryParse(
    (activity['start_time'] ?? activity['created_at'] ?? '').toString(),
  )?.toLocal();
  if (time == null) return false;
  final start = DateTime.tryParse((challenge['start_date'] ?? '').toString())?.toLocal();
  final end = DateTime.tryParse((challenge['end_date'] ?? '').toString())?.toLocal();
  if (start != null && time.isBefore(start)) return false;
  if (end != null && time.isAfter(end)) return false;
  return true;
}
