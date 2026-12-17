import 'package:flutter/material.dart';

import '../utils/helpers.dart';

/// Kolik běhů se zobrazí, než uživatel rozbalí celý seznam.
const collapsedRunCount = 5;

/// Výběr výzvy; null znamená všechny běhy.
class ChallengePicker extends StatelessWidget {
  final List<Map<String, dynamic>> challenges;
  final int? selectedId;
  final ValueChanged<int?> onChanged;

  const ChallengePicker({
    super.key,
    required this.challenges,
    required this.selectedId,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<int?>(
      key: ValueKey(selectedId),
      isExpanded: true,
      initialValue: selectedId,
      decoration: const InputDecoration(
        labelText: 'Výzva',
        border: OutlineInputBorder(),
      ),
      items: [
        const DropdownMenuItem<int?>(value: null, child: Text('Všechny běhy')),
        for (final challenge in challenges)
          DropdownMenuItem<int?>(
            value: challenge['id'] as int,
            child: Text(
              challenge['name'].toString(),
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: onChanged,
    );
  }
}

/// Karta se součtem kilometrů a počtem zadaných běhů.
class RunTotalCard extends StatelessWidget {
  final Iterable<Map<String, dynamic>> activities;
  final bool inChallenge;

  const RunTotalCard({
    super.key,
    required this.activities,
    required this.inChallenge,
  });

  @override
  Widget build(BuildContext context) {
    final totalKm = activities.fold<double>(
        0, (sum, activity) => sum + ((activity['km'] as num?) ?? 0));
    return Card(
      margin: EdgeInsets.zero,
      color: Colors.orange[50],
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            children: [
              Text(inChallenge ? 'Naběháno ve výzvě' : 'Celkem naběháno'),
              Text(
                '${totalKm.toStringAsFixed(1)} km',
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: Colors.orange,
                ),
              ),
              Text('Počet běhů: ${activities.length}'),
            ],
          ),
        ),
      ),
    );
  }
}

/// Přepínač mezi zkráceným a celým seznamem běhů.
class ShowAllRunsButton extends StatelessWidget {
  final bool showAll;
  final int totalCount;
  final VoidCallback onPressed;

  const ShowAllRunsButton({
    super.key,
    required this.showAll,
    required this.totalCount,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onPressed,
      icon: Icon(showAll ? Icons.expand_less : Icons.expand_more),
      label: Text(showAll ? 'Zobrazit méně' : 'Zobrazit všechny ($totalCount)'),
    );
  }
}

/// Jeden běh v seznamu. S [onKeptChanged] jde běh odškrtnout (úpravy aktivit).
class RunTile extends StatelessWidget {
  final Map<String, dynamic> activity;
  final bool isKept;
  final ValueChanged<bool>? onKeptChanged;

  const RunTile({
    super.key,
    required this.activity,
    this.isKept = true,
    this.onKeptChanged,
  });

  @override
  Widget build(BuildContext context) {
    final km = (activity['km'] as num?)?.toDouble() ?? 0.0;
    final time = DateTime.tryParse(
      (activity['start_time'] ?? activity['created_at'] ?? '').toString(),
    )?.toLocal();
    final accentColor = isKept ? Colors.orange : Colors.grey;
    final textStyle = isKept ? null : TextStyle(color: Colors.grey.shade700);
    final onKeptChanged = this.onKeptChanged;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: isKept ? null : Colors.grey.shade200,
      child: ListTile(
        leading: Icon(Icons.directions_run, color: accentColor),
        title: Text(formatDateTimeOrDash(time), style: textStyle),
        subtitle: Text((activity['team_name'] ?? '').toString(), style: textStyle),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${km.toStringAsFixed(1)} km',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: accentColor,
              ),
            ),
            if (onKeptChanged != null)
              Checkbox(
                value: isKept,
                onChanged: (value) => onKeptChanged(value ?? false),
              ),
          ],
        ),
        onTap: onKeptChanged == null ? null : () => onKeptChanged(!isKept),
      ),
    );
  }
}
