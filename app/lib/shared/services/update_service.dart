import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../widgets/update_dialog.dart';
import 'update_installer_stub.dart'
    if (dart.library.io) 'update_installer_io.dart';

/// Verifica em `public.app_versoes` se há nova versão do APK e oferece a atualização.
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
        // Um toque fora não pode interromper o download.
        barrierDismissible: false,
        builder: (_) => UpdateDialog(
          versao: versao,
          notas: notas,
          obrigatoria: obrigatoria,
          url: url,
          installer: plataforma == 'android' ? createUpdateInstaller() : null,
        ),
      );
    } catch (_) {
      // Falha silenciosa para não bloquear a Home se a tabela ainda não existir
    }
  }
}
