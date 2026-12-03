import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class PerfilUsuario {
  const PerfilUsuario({
    required this.id,
    required this.nome,
    required this.isAdmin,
    required this.ativo,
    required this.limiteAparelhos,
    required this.aparelhos,
  });

  final String id;
  final String nome;
  final bool isAdmin;
  final bool ativo;
  final int limiteAparelhos;
  final List<Map<String, dynamic>> aparelhos;

  /// Administradores ou contas com limite <= 0 não possuem limite de aparelhos.
  bool get hasUnlimitedDevices => isAdmin || limiteAparelhos <= 0;

  factory PerfilUsuario.fromMap(Map<String, dynamic> map) {
    final rawDevices = (map['aparelhos'] as List<dynamic>?) ?? const [];
    return PerfilUsuario(
      id: map['id'] as String,
      nome: (map['nome'] as String?) ?? 'Membro',
      isAdmin: (map['is_admin'] as bool?) ?? false,
      ativo: (map['ativo'] as bool?) ?? true,
      limiteAparelhos: (map['limite_aparelhos'] as int?) ?? 1,
      aparelhos: rawDevices
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(),
    );
  }
}

sealed class DeviceCheckResult {
  const DeviceCheckResult();
}

class DeviceAuthorized extends DeviceCheckResult {
  const DeviceAuthorized(this.perfil, this.deviceId);
  final PerfilUsuario perfil;
  final String deviceId;
}

class DeviceBlocked extends DeviceCheckResult {
  const DeviceBlocked(this.title, this.message);
  final String title;
  final String message;
}

/// Identifica o aparelho atual e valida o limite de aparelhos em `public.perfis`.
class DeviceService {
  DeviceService({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;
  final DeviceInfoPlugin _deviceInfo = DeviceInfoPlugin();

  Future<({String id, String nome})> getCurrentDevice() async {
    if (kIsWeb) {
      final web = await _deviceInfo.webBrowserInfo;
      final browser = web.browserName.name;
      final platform = web.platform ?? 'web';
      final id = 'web_${browser}_$platform'.replaceAll(' ', '_').toLowerCase();
      return (id: id, nome: 'Navegador $browser ($platform)');
    }

    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        final android = await _deviceInfo.androidInfo;
        return (
          id: android.id,
          nome: '${android.brand} ${android.model}'.trim(),
        );
      case TargetPlatform.iOS:
        final ios = await _deviceInfo.iosInfo;
        return (
          id: ios.identifierForVendor ?? ios.name,
          nome: ios.utsname.machine,
        );
      case TargetPlatform.windows:
        final win = await _deviceInfo.windowsInfo;
        return (id: win.deviceId, nome: win.computerName);
      case TargetPlatform.macOS:
        final mac = await _deviceInfo.macOsInfo;
        return (id: mac.systemGUID ?? mac.computerName, nome: mac.computerName);
      case TargetPlatform.linux:
        final linux = await _deviceInfo.linuxInfo;
        return (id: linux.machineId ?? linux.name, nome: linux.prettyName);
      case TargetPlatform.fuchsia:
        return (id: 'fuchsia_device', nome: 'Fuchsia');
    }
  }

  Future<DeviceCheckResult> validateAndRegisterCurrentDevice() async {
    final user = _client.auth.currentUser;
    if (user == null) {
      return const DeviceBlocked(
        'Sessão encerrada',
        'Faça login novamente para continuar.',
      );
    }

    final row = await _client
        .from('perfis')
        .select()
        .eq('id', user.id)
        .maybeSingle();

    if (row == null) {
      return const DeviceBlocked(
        'Perfil não encontrado',
        'Sua conta ainda não foi liberada pelo administrador.',
      );
    }

    final perfil = PerfilUsuario.fromMap(row);
    if (!perfil.ativo) {
      return const DeviceBlocked(
        'Conta desativada',
        'Seu acesso está suspenso. Procure o administrador do clube.',
      );
    }

    final device = await getCurrentDevice();
    final alreadyRegistered =
        perfil.aparelhos.any((d) => d['id'] == device.id);

    if (alreadyRegistered) {
      return DeviceAuthorized(perfil, device.id);
    }

    if (!perfil.hasUnlimitedDevices &&
        perfil.aparelhos.length >= perfil.limiteAparelhos) {
      return DeviceBlocked(
        'Limite de aparelhos atingido',
        'Esta conta permite até ${perfil.limiteAparelhos} aparelho(s). '
            'Peça ao administrador para resetar seus aparelhos.',
      );
    }

    final updatedDevices = [
      ...perfil.aparelhos,
      {
        'id': device.id,
        'nome': device.nome,
        'registrado_em': DateTime.now().toUtc().toIso8601String(),
      },
    ];

    await _client
        .from('perfis')
        .update({'aparelhos': updatedDevices}).eq('id', user.id);

    final updatedPerfil = PerfilUsuario(
      id: perfil.id,
      nome: perfil.nome,
      isAdmin: perfil.isAdmin,
      ativo: perfil.ativo,
      limiteAparelhos: perfil.limiteAparelhos,
      aparelhos: updatedDevices,
    );

    return DeviceAuthorized(updatedPerfil, device.id);
  }
}
