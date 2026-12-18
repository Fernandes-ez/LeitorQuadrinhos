import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/features/reader/data/comic_reader_service.dart';

void main() {
  test('LazyCbzBook respeita limite LRU do cache de páginas', () {
    final entries = List.generate(
      10,
      (i) => ArchiveFile('page_$i.jpg', 3, Uint8List.fromList([i, i + 1, i + 2])),
    );
    final book = LazyCbzBook.fromEntries(entries, maxCachedPages: 3);

    expect(book.pageCount, 10);

    expect(book.getPageSync(0), Uint8List.fromList([0, 1, 2]));
    expect(book.getPageSync(1), Uint8List.fromList([1, 2, 3]));
    expect(book.getPageSync(2), Uint8List.fromList([2, 3, 4]));
    expect(book.cachedPageCount, 3);

    // Acessa página 0 novamente para torná-la mais recente que a página 1
    expect(book.getCachedPage(0), Uint8List.fromList([0, 1, 2]));

    // Carregar página 3 deve remover a página 1 (menos recente), mantendo 0, 2, 3
    expect(book.getPageSync(3), Uint8List.fromList([3, 4, 5]));
    expect(book.cachedPageCount, 3);
    expect(book.isPageCached(1), isFalse);
    expect(book.isPageCached(0), isTrue);
    expect(book.isPageCached(2), isTrue);
    expect(book.isPageCached(3), isTrue);
  });
}
