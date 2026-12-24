import 'dart:typed_data';

/// Páginas de um capítulo, vindas do aparelho ou buscadas pela internet.
abstract class ComicBook {
  int get pageCount;

  /// Se verdadeiro, cada página ainda não vista custa um pedido à internet.
  bool get isRemote;

  /// A página, se já estiver na memória.
  Uint8List? getCachedPage(int index);

  Future<Uint8List> getPage(int index);

  /// Adianta as páginas vizinhas de [currentIndex].
  void prewarmAround(int currentIndex);

  void close();
}
