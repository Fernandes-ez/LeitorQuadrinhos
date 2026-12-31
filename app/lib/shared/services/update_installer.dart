/// Baixa a nova versão e a entrega ao instalador do sistema.
abstract interface class UpdateInstaller {
  /// Baixa o APK de [versao]. Se já estiver no aparelho, não baixa de novo.
  Future<void> download(
    String versao, {
    required void Function(int received, int? total) onProgress,
  });

  /// Abre a tela de instalação com o APK baixado.
  Future<void> install();

  /// Interrompe o download. O trecho baixado serve para a próxima tentativa.
  void cancel();
}
