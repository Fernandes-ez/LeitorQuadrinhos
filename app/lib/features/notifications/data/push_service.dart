import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'push_platform.dart';
import 'push_platform_io.dart'
    if (dart.library.js_interop) 'push_platform_web.dart';

export 'push_platform.dart' show PushSupport;

/// Tipos de notificação que a pessoa pode desligar.
enum PushTopic {
  edicoes('Edições novas', 'O que entrou no acervo e a leitura da semana'),
  social('Comentários e seguidores', 'Quando alguém responde ou segue você'),
  conversas('Conversas', 'Mensagens das suas conversas e grupos');

  const PushTopic(this.label, this.detail);

  final String label;
  final String detail;
}

/// Liga e desliga as notificações push deste aparelho.
class PushService {
  PushService._();

  static final instance = PushService._();

  final PushPlatform _platform = createPushPlatform();

  SupabaseClient get _client => Supabase.instance.client;
  String get _uid => _client.auth.currentUser?.id ?? '';

  /// De quem são as notificações ligadas neste aparelho.
  static const _ownerKey = 'push_owner';
  static const _endpointKey = 'push_endpoint';
  static const _offeredKey = 'push_offered';

  /// Tela pedida pelo toque em uma notificação, até alguém abrir.
  final destination = ValueNotifier<String?>(null);

  void start() => _platform.listen((d) => destination.value = d);

  Future<PushSupport> support() async {
    try {
      return await _platform.support();
    } catch (_) {
      return PushSupport.unavailable;
    }
  }

  Future<bool> isOn() async {
    if (_uid.isEmpty) return false;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_ownerKey) == _uid &&
        await support() == PushSupport.allowed;
  }

  /// Pede a permissão e inscreve o aparelho. Devolve falso se a pessoa negou.
  Future<bool> turnOn() async {
    // Antes de qualquer espera pela rede: o navegador exige um toque recente.
    if (!await _platform.askPermission()) return false;
    await _subscribe(confirm: true);
    return true;
  }

  Future<void> turnOff() async {
    final prefs = await SharedPreferences.getInstance();
    final endpoint = prefs.getString(_endpointKey);
    if (endpoint != null) {
      await _client.rpc(
        'push_desinscrever',
        params: {'p_endpoint': endpoint},
      );
    }
    await prefs.remove(_ownerKey);
    await prefs.remove(_endpointKey);
    await _platform.unregister();
  }

  /// Ao sair da conta, o aparelho para de receber o que é dela. Sem internet,
  /// a saída segue assim mesmo.
  Future<void> forgetDevice() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_ownerKey) == null) return;
      await turnOff().timeout(const Duration(seconds: 5));
    } catch (_) {
      await _platform.unregister().catchError((_) {});
    }
  }

  /// Renova o endereço, que o serviço de push troca de tempos em tempos.
  Future<void> refresh() async {
    try {
      if (await isOn()) await _subscribe();
    } catch (_) {
      // Tenta de novo na próxima vez que o app abrir.
    }
  }

  /// Se cabe oferecer as notificações: uma vez só por aparelho.
  Future<bool> shouldOffer() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_offeredKey) ?? false) return false;
    if (await isOn()) return false;
    final s = await support();
    return s == PushSupport.canAsk || s == PushSupport.allowed;
  }

  Future<void> markOffered() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_offeredKey, true);
  }

  /// O app instalado, e não o site.
  bool get isNative => !kIsWeb;

  Future<void> openSettings() => _platform.openSettings();

  Future<void> _subscribe({bool confirm = false}) async {
    final uid = _uid;
    final resposta = await _client.functions.invoke(
      'push',
      method: HttpMethod.get,
    );
    final a = await _platform.register(
      (resposta.data as Map)['chave'] as String,
    );
    await _client.rpc(
      'push_inscrever',
      params: {
        'p_endpoint': a.endpoint,
        'p_p256dh': a.p256dh,
        'p_auth': a.auth,
        'p_plataforma': _platform.name,
        'p_confirmar': confirm,
      },
    );
    final prefs = await SharedPreferences.getInstance();
    final antigo = prefs.getString(_endpointKey);
    await prefs.setString(_ownerKey, uid);
    await prefs.setString(_endpointKey, a.endpoint);
    if (antigo != null && antigo != a.endpoint) {
      await _client.rpc('push_desinscrever', params: {'p_endpoint': antigo});
    }
  }

  /// Tipos que a pessoa desligou, em qualquer aparelho.
  Future<Set<PushTopic>> mutedTopics() async {
    final row = await _client
        .from('push_preferencias')
        .select('desligados')
        .eq('usuario_id', _uid)
        .maybeSingle();
    final nomes = (row?['desligados'] as List?) ?? const [];
    return PushTopic.values.where((t) => nomes.contains(t.name)).toSet();
  }

  Future<void> saveMutedTopics(Set<PushTopic> muted) =>
      _client.from('push_preferencias').upsert({
        'usuario_id': _uid,
        'desligados': [for (final t in muted) t.name],
      });
}
