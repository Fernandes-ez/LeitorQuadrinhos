import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sheets.dart';

const _onboardingPrefKey = 'onboarding_v2_seen';

/// Mostra o que o app faz apenas na primeira vez (ou sempre que `force` for true).
Future<void> showFeaturesOnboardingIfNeeded(
  BuildContext context, {
  bool force = false,
}) async {
  final prefs = await SharedPreferences.getInstance();
  if (!force && (prefs.getBool(_onboardingPrefKey) ?? false)) return;
  if (!context.mounted) return;

  await showAppSheet<void>(
    context,
    builder: (_) => const _FeaturesOnboardingSheet(),
  );
  await prefs.setBool(_onboardingPrefKey, true);
}

class _FeaturesOnboardingSheet extends StatelessWidget {
  const _FeaturesOnboardingSheet();

  static const _novidades = [
    (
      'Sagas favoritas e conquistas',
      'Escolha até quatro sagas para mostrar no seu perfil e acompanhe '
          'quanto falta para cada conquista. Fica em Perfil.',
    ),
    (
      'Sua opinião',
      'Diga se amou, curtiu ou não curtiu, escreva o que achou e marque o '
          'clima da história. Fica na página da saga, em Avaliar.',
    ),
    (
      'Leitura conjunta',
      'Escolha uma saga para ler com um grupo ou uma pessoa e veja até '
          'onde cada um já leu. Fica nas opções de cada conversa.',
    ),
    (
      'Comentários e marcadores',
      'No fim da edição, veja o que o clube comentou e responda. Ao '
          'marcar uma página, dá para guardar uma nota. Os marcadores ficam '
          'na Biblioteca.',
    ),
    (
      'Leitura do seu jeito',
      'Vire a página tocando nas laterais ou com os botões de volume, '
          'mude o sentido da leitura e diminua a luz à noite. Fica em '
          'Ajustes, dentro do leitor.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('O que dá para fazer aqui', style: theme.textTheme.headlineMedium),
        for (final (titulo, texto) in _novidades) ...[
          const SizedBox(height: 18),
          Text(titulo, style: theme.textTheme.titleMedium),
          const SizedBox(height: 2),
          Text(texto, style: const TextStyle(fontSize: 16, height: 1.4)),
        ],
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
          child: const Text('Começar a usar'),
        ),
      ],
    );
  }
}
