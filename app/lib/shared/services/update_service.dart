import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

/// Verifica em `public.app_versoes` se há nova versão do APK e abre o link do Drive.
class UpdateService {
  const UpdateService._();

  static Future<void> checkForUpdate(BuildContext context) async {
    if (kIsWeb) return;
    final plataforma = switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      _ => null,
    };
    if (plataforma == null) return;

    try {
      final info = await PackageInfo.fromPlatform();
      final currentBuild = int.tryParse(info.buildNumber) ?? 1;

      final row = await Supabase.instance.client
          .from('app_versoes')
          .select()
          .eq('plataforma', plataforma)
          .order('build_number', ascending: false)
          .limit(1)
          .maybeSingle();

      if (row == null || !context.mounted) return;

      final remoteBuild = (row['build_number'] as int?) ?? 0;
      if (remoteBuild <= currentBuild) return;

      final versao = (row['versao'] as String?) ?? '';
      final url = (row['download_url'] as String?) ?? '';
      final notas = (row['notas'] as String?) ?? '';
      final obrigatoria = (row['obrigatoria'] as bool?) ?? false;
      if (url.isEmpty) return;

      await showDialog<void>(
        context: context,
        barrierDismissible: !obrigatoria,
        builder: (ctx) => PopScope(
          canPop: !obrigatoria,
          child: AlertDialog(
            title: Text('Nova versão disponível ($versao)'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Uma atualização do Alexandria Comics está disponível para download.',
                ),
                if (notas.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    notas,
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
            actions: [
              if (!obrigatoria)
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Depois'),
                ),
              FilledButton.icon(
                onPressed: () async {
                  final uri = Uri.tryParse(url);
                  if (uri != null) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                  if (!obrigatoria && ctx.mounted) {
                    Navigator.of(ctx).pop();
                  }
                },
                icon: const Icon(Icons.download_rounded),
                label: const Text('Baixar atualização'),
              ),
            ],
          ),
        ),
      );
    } catch (_) {
      // Falha silenciosa para não bloquear a Home se a tabela ainda não existir
    }
  }
}
