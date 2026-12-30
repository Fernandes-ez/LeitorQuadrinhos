/// O que este aparelho permite.
enum PushSupport {
  /// Já tem permissão.
  allowed,

  /// Dá para pedir a permissão.
  canAsk,

  /// A pessoa negou; só muda nas configurações do aparelho ou navegador.
  blocked,

  /// iPhone e iPad: só depois de pôr o app na Tela de Início.
  needsInstall,
  unavailable,
}

/// Endereço para onde o servidor manda as notificações deste aparelho.
typedef PushAddress = ({String endpoint, String p256dh, String auth});

/// O que muda entre o Android e o navegador.
abstract interface class PushPlatform {
  /// Como o servidor chama esta plataforma.
  String get name;

  Future<PushSupport> support();

  /// Mostra o pedido do sistema. No navegador, só funciona logo após um toque.
  Future<bool> askPermission();

  Future<PushAddress> register(String serverKey);

  Future<void> unregister();

  /// Abre as configurações de notificação, onde houver.
  Future<void> openSettings();

  /// Chama [onOpen] com a tela pedida a cada toque em uma notificação,
  /// inclusive o toque que abriu o app.
  void listen(void Function(String destination) onOpen);
}
