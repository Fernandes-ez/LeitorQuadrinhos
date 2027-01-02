import 'dart:async';
import 'dart:convert';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/text_utils.dart';

/// Banimento em vigor. Sem [ate], é permanente.
class Banimento {
  const Banimento({this.ate, this.motivo = ''});

  final DateTime? ate;
  final String motivo;

  /// Nulo quando não há banimento ou o prazo já acabou.
  static Banimento? fromMap(Map<dynamic, dynamic>? map, {DateTime? now}) {
    if (map == null) return null;
    final ate = DateTime.tryParse(map['ate'] as String? ?? '');
    if (ate != null && !ate.isAfter(now ?? DateTime.now())) return null;
    return Banimento(ate: ate, motivo: map['motivo'] as String? ?? '');
  }

  /// "até 09/01/2027 às 14:30" ou "para sempre".
  String get prazo {
    final iso = ate?.toIso8601String();
    return iso == null
        ? 'para sempre'
        : 'até ${fullDate(iso)} às ${clockTime(iso)}';
  }
}

class PerfilUsuario {
  const PerfilUsuario({
    required this.id,
    required this.nome,
    required this.isAdmin,
    required this.ativo,
    required this.limiteAparelhos,
    required this.aparelhos,
    this.isOwner = false,
    this.avatarUrl,
    this.banimento,
  });

  final String id;
  final String nome;
  final bool isAdmin;

  /// Dono do clube: o único que escolhe os administradores.
  final bool isOwner;
  final bool ativo;
  final int limiteAparelhos;
  final List<Map<String, dynamic>> aparelhos;
  final String? avatarUrl;
  final Banimento? banimento;

  /// Administradores ou contas com limite <= 0 não possuem limite de aparelhos.
  bool get hasUnlimitedDevices => isAdmin || limiteAparelhos <= 0;

  factory PerfilUsuario.fromMap(Map<String, dynamic> map) {
    final rawDevices = (map['aparelhos'] as List<dynamic>?) ?? const [];
    final ativo = (map['ativo'] as bool?) ?? true;
    final banimento = Banimento.fromMap(map['banimentos'] as Map?);
    return PerfilUsuario(
      id: map['id'] as String,
      nome: (map['nome'] as String?) ?? 'Membro',
      isAdmin: (map['is_admin'] as bool?) ?? false,
      isOwner: (map['dono'] as bool?) ?? false,
      ativo: ativo,
      avatarUrl: map['avatar_url'] as String?,
      // O permanente só vale enquanto o perfil está desativado.
      banimento: ativo && banimento?.ate == null ? null : banimento,
      limiteAparelhos: (map['limite_aparelhos'] as int?) ?? 1,
      aparelhos: rawDevices
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(),
    );
  }
}

/// Registro local da última liberação de acesso feita pelo servidor.
class OfflineAccess {
  const OfflineAccess._();

  /// Depois deste prazo sem validar, é preciso conectar de novo.
  static const maxAge = Duration(days: 30);

  static String _key(String userId) => 'offline_access_$userId';

  static Future<void> grant(String userId, {DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key(userId),
      jsonEncode({'em': (now ?? DateTime.now()).toUtc().toIso8601String()}),
    );
  }

  static Future<void> revoke(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key(userId));
  }

  static Future<bool> isAllowed(String userId, {DateTime? now}) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final data = jsonDecode(prefs.getString(_key(userId))!) as Map;
      final age = (now ?? DateTime.now()).toUtc().difference(
        DateTime.parse(data['em'] as String),
      );
      return age < maxAge;
    } catch (_) {
      return false;
    }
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

/// Sem internet, em um aparelho liberado há pouco: só a leitura offline abre.
class DeviceOffline extends DeviceCheckResult {
  const DeviceOffline();
}

class DeviceBlocked extends DeviceCheckResult {
  const DeviceBlocked(
    this.title,
    this.message, {
    this.aguardando = false,
    this.emailAConfirmar,
  });
  final String title;
  final String message;

  /// O pedido de cadastro ainda espera a resposta do administrador.
  final bool aguardando;

  /// Endereço do cadastro, enquanto a pessoa não abre o link de confirmação.
  final String? emailAConfirmar;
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

  /// Valida o acesso e, sem conexão, recorre à última liberação do servidor.
  Future<DeviceCheckResult> checkAccess() async {
    final userId = _client.auth.currentUser?.id;
    try {
      final result = await validateAndRegisterCurrentDevice().timeout(
        const Duration(seconds: 15),
      );
      if (userId != null) {
        if (result is DeviceAuthorized) {
          await OfflineAccess.grant(userId);
        } else {
          await OfflineAccess.revoke(userId);
        }
      }
      return result;
    } catch (e) {
      if (!kIsWeb &&
          userId != null &&
          isConnectionError(e) &&
          await OfflineAccess.isAllowed(userId)) {
        return const DeviceOffline();
      }
      rethrow;
    }
  }

  /// Falha de rede, e não uma resposta de recusa do servidor.
  @visibleForTesting
  static bool isConnectionError(Object e) =>
      e is! PostgrestException &&
      (e is! AuthException || e is AuthRetryableFetchException) &&
      e is! Error;

  /// O que dizer a quem tem conta, mas ainda não é membro.
  @visibleForTesting
  static DeviceBlocked semPerfil(String? status, {String? emailAConfirmar}) =>
      switch (status) {
        'pendente' => DeviceBlocked(
          'Solicitação enviada',
          'O administrador do clube precisa aceitar seu cadastro. '
              'Volte aqui mais tarde para ver a resposta.',
          aguardando: true,
          emailAConfirmar: emailAConfirmar,
        ),
        'recusada' => const DeviceBlocked(
          'Cadastro não aceito',
          'O administrador do clube não aceitou sua solicitação.',
        ),
        _ => const DeviceBlocked(
          'Perfil não encontrado',
          'Sua conta ainda não foi liberada pelo administrador.',
        ),
      };

  @visibleForTesting
  static DeviceBlocked banido(Banimento b) => DeviceBlocked(
    b.ate == null ? 'Conta banida' : 'Conta banida por um tempo',
    [
      b.ate == null
          ? 'O administrador baniu você do clube para sempre.'
          : 'Você volta a ter acesso em ${b.prazo.substring(4)}.',
      if (b.motivo.isNotEmpty) 'Motivo: ${b.motivo}',
    ].join('\n\n'),
  );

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
        .select('*, banimentos(ate, motivo)')
        .eq('id', user.id)
        .maybeSingle()
        .retry(count: 1);

    if (row == null) {
      final pedido = await _client
          .from('solicitacoes_cadastro')
          .select('status, email, email_confirmado_em')
          .eq('id', user.id)
          .maybeSingle();
      return semPerfil(
        pedido?['status'] as String?,
        emailAConfirmar: pedido?['email_confirmado_em'] != null
            ? null
            : pedido?['email'] as String?,
      );
    }

    final perfil = PerfilUsuario.fromMap(row);
    if (perfil.banimento case final banimento?) return banido(banimento);
    if (!perfil.ativo) {
      return const DeviceBlocked(
        'Conta desativada',
        'Seu acesso está suspenso. Procure o administrador do clube.',
      );
    }

    final device = await getCurrentDevice();
    final alreadyRegistered = perfil.aparelhos.any((d) => d['id'] == device.id);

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
        .update({'aparelhos': updatedDevices})
        .eq('id', user.id);

    final updatedPerfil = PerfilUsuario(
      id: perfil.id,
      nome: perfil.nome,
      isAdmin: perfil.isAdmin,
      isOwner: perfil.isOwner,
      ativo: perfil.ativo,
      limiteAparelhos: perfil.limiteAparelhos,
      aparelhos: updatedDevices,
    );

    return DeviceAuthorized(updatedPerfil, device.id);
  }
}
