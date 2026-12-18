import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_theme.dart';

const _onboardingPrefKey = 'onboarding_v2_seen';

/// Mostra o tour interativo das novidades apenas na primeira vez (ou sempre que `force` for true).
Future<void> showFeaturesOnboardingIfNeeded(
  BuildContext context, {
  bool force = false,
}) async {
  final prefs = await SharedPreferences.getInstance();
  if (!force && (prefs.getBool(_onboardingPrefKey) ?? false)) return;
  if (!context.mounted) return;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceCard,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => const _FeaturesOnboardingSheet(),
  );
  await prefs.setBool(_onboardingPrefKey, true);
}

class _OnboardingSlide {
  const _OnboardingSlide({
    required this.badge,
    required this.title,
    required this.description,
    required this.whereToFind,
    required this.icon,
  });

  final String badge;
  final String title;
  final String description;
  final String whereToFind;
  final IconData icon;
}

class _FeaturesOnboardingSheet extends StatefulWidget {
  const _FeaturesOnboardingSheet();

  @override
  State<_FeaturesOnboardingSheet> createState() =>
      _FeaturesOnboardingSheetState();
}

class _FeaturesOnboardingSheetState extends State<_FeaturesOnboardingSheet> {
  final _controller = PageController();
  int _page = 0;

  static const _slides = [
    _OnboardingSlide(
      badge: 'PERFIL • ESTILO LETTERBOXD',
      title: 'Top 4 Favoritos & Conquistas',
      description:
          'Escolha suas 4 sagas favoritas para fixar no topo do seu perfil público e desbloqueie 8 medalhas lendo, avaliando e interagindo no clube.',
      whereToFind: 'Onde encontrar: aba Perfil → Top 4 Favoritos e Conquistas',
      icon: Icons.star_rounded,
    ),
    _OnboardingSlide(
      badge: 'CATÁLOGO • OPINIÕES',
      title: 'Mini-Resenhas & Clima da Obra',
      description:
          'Além de curtir ou amar uma saga, agora você pode escrever uma mini-resenha e marcar o clima (Sombrio, Ação rápida, Plot twist...) para ajudar seus amigos.',
      whereToFind: 'Onde encontrar: página da Saga → Escrever mini-resenha',
      icon: Icons.rate_review_rounded,
    ),
    _OnboardingSlide(
      badge: 'CHAT • LEITURA CONJUNTA',
      title: 'Buddy Read em Grupos e DMs',
      description:
          'Vincule qualquer saga a um grupo ou conversa privada para acompanhar em tempo real em qual capítulo cada amigo está.',
      whereToFind: 'Onde encontrar: dentro de qualquer Chat → ícone de livro no topo',
      icon: Icons.menu_book_rounded,
    ),
    _OnboardingSlide(
      badge: 'LEITOR • INTERAÇÃO',
      title: 'Comentários no Fim & Notas nos Marcadores',
      description:
          'Ao chegar ao final do capítulo, veja os comentários mais curtidos e opine na hora. E ao salvar um marcador, adicione uma nota pessoal sobre aquela página.',
      whereToFind: 'Onde encontrar: fim do capítulo no Leitor e Perfil → Momentos Marcados',
      icon: Icons.bookmark_added_rounded,
    ),
    _OnboardingSlide(
      badge: 'LEITOR • CONFORTO',
      title: 'Modo Imersivo, RTL, Grade & Split',
      description:
          'Toque nas laterais ou use os botões de volume no Android para virar páginas, ative leitura RTL para mangás, filtre a luz noturna e pule rápido pela grade de miniaturas.',
      whereToFind: 'Onde encontrar: Leitor → ícone de Grade e Configurações (tune)',
      icon: Icons.tune_rounded,
    ),
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isLast = _page == _slides.length - 1;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Text(
                  'Novidades do Alexandria',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Pular'),
                ),
              ],
            ),
            SizedBox(
              height: 270,
              child: PageView.builder(
                controller: _controller,
                itemCount: _slides.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (_, idx) {
                  final s = _slides[idx];
                  return Container(
                    margin: const EdgeInsets.symmetric(vertical: 8),
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: theme.colorScheme.primary.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primary
                                    .withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(
                                s.icon,
                                color: theme.colorScheme.primary,
                                size: 26,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                s.badge,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.8,
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          s.title,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          s.description,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: AppTheme.textPrimary.withValues(alpha: 0.9),
                            height: 1.35,
                          ),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.black26,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            s.whereToFind,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Row(
                  children: List.generate(_slides.length, (i) {
                    final active = i == _page;
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.only(right: 6),
                      width: active ? 20 : 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: active
                            ? theme.colorScheme.primary
                            : Colors.white24,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    );
                  }),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () {
                    if (isLast) {
                      Navigator.pop(context);
                    } else {
                      _controller.nextPage(
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOut,
                      );
                    }
                  },
                  child: Text(isLast ? 'Começar a usar' : 'Próximo'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
