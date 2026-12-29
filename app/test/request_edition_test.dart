import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/features/requests/presentation/request_edition.dart';

void main() {
  test('só passam quadrinhos de até 50 MB', () {
    expect(uploadProblem('Capítulo 1.CBZ', 10), isNull);
    expect(uploadProblem('foto.png', 10), contains('não é CBZ'));
    expect(uploadProblem('a.pdf', maxUploadBytes + 1), contains('link'));
    expect(uploadProblem('a.pdf', 0), contains('vazio'));
  });

  test('o nome guardado não tem acento, espaço nem barra', () {
    expect(uploadKey(2, 'Capítulo 05.AU.PDF'), '2-Cap-tulo-05-AU.pdf');
    expect(uploadKey(1, '../x/日本.cbz'), '1--x-.cbz');
  });

  test('aceita link sem https e recusa o que não é endereço', () {
    expect(normalizeLink(' '), '');
    expect(
      normalizeLink('drive.google.com/drive/folders/1'),
      'https://drive.google.com/drive/folders/1',
    );
    expect(normalizeLink('javascript:alert(1)'), isNull);
    expect(normalizeLink('ftp://a.com/x'), isNull);
    expect(normalizeLink('meu drive'), isNull);
  });
}
