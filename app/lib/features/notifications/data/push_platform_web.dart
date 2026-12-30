import 'dart:convert';
import 'dart:js_interop';

import 'push_platform.dart';

/// Definida em `web/push/push.js`.
@JS('alexandriaPush')
external _Bridge? get _bridge;

extension type _Bridge(JSObject _) implements JSObject {
  external String estado();
  external JSPromise<JSBoolean> pedirPermissao();
  external JSPromise<JSString> inscrever(String chave);
  external JSPromise<JSAny?> cancelar();
  external void ouvir(JSFunction f);
}

PushPlatform createPushPlatform() => _WebPush();

class _WebPush implements PushPlatform {
  @override
  String get name => 'web';

  @override
  Future<PushSupport> support() async => switch (_bridge?.estado()) {
    'permitido' => PushSupport.allowed,
    'perguntar' => PushSupport.canAsk,
    'bloqueado' => PushSupport.blocked,
    'instalar' => PushSupport.needsInstall,
    _ => PushSupport.unavailable,
  };

  @override
  Future<bool> askPermission() async =>
      (await _bridge!.pedirPermissao().toDart).toDart;

  @override
  Future<PushAddress> register(String serverKey) async {
    final texto = await _bridge!.inscrever(serverKey).toDart;
    final sub = jsonDecode(texto.toDart) as Map<String, dynamic>;
    final keys = sub['keys'] as Map<String, dynamic>;
    return (
      endpoint: sub['endpoint'] as String,
      p256dh: keys['p256dh'] as String,
      auth: keys['auth'] as String,
    );
  }

  @override
  Future<void> unregister() async => _bridge?.cancelar().toDart;

  /// O navegador não deixa uma página abrir as configurações.
  @override
  Future<void> openSettings() async {}

  @override
  void listen(void Function(String destination) onOpen) =>
      _bridge?.ouvir(((String destino) => onOpen(destino)).toJS);
}
