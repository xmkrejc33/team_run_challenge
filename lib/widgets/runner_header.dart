import 'dart:convert';

import 'package:flutter/material.dart';

/// Obrázek z base64, nebo null, když chybí či je poškozený. Výsledek si
/// ukládejte do stavu: dekódování při každém buildu způsobuje blikání.
ImageProvider? decodeAvatar(String? avatarBase64) {
  final value = avatarBase64?.trim() ?? '';
  if (value.isEmpty) return null;
  try {
    return MemoryImage(base64Decode(value));
  } on FormatException {
    debugPrint('Profilový obrázek má neplatný base64 formát.');
    return null;
  }
}

/// Záhlaví profilu běžce: avatar v kolečku, jméno a tým.
class RunnerHeader extends StatelessWidget {
  final ImageProvider? avatar;
  final String runnerName;
  final String teamName;

  const RunnerHeader({
    super.key,
    required this.avatar,
    required this.runnerName,
    required this.teamName,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        CircleAvatar(
          radius: 46,
          backgroundImage: avatar,
          child: avatar == null ? const Icon(Icons.person, size: 46) : null,
        ),
        const SizedBox(height: 12),
        Text(
          runnerName,
          style: Theme.of(context)
              .textTheme
              .titleLarge
              ?.copyWith(fontWeight: FontWeight.bold),
          textAlign: TextAlign.center,
        ),
        Text(teamName, textAlign: TextAlign.center),
      ],
    );
  }
}
