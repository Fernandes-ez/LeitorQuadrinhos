import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/features/reader/data/reading_progress_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRemote implements ProgressRemote {
  bool online = true;
  RemoteProgress? row;
  final sent = <ProgressEntry>[];

  @override
  Future<RemoteProgress?> fetch(String userId, String capituloId) async {
    if (!online) throw Exception('sem rede');
    return row;
  }

  @override
  Future<void> upload(String userId, ProgressEntry entry) async {
    if (!online) throw Exception('sem rede');
    sent.add(entry);
  }
}

void main() {
  late _FakeRemote remote;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    remote = _FakeRemote();
  });

  Future<void> read(ReadingProgressStore s, int page, {bool done = false}) =>
      s.record(userId: 'u', capituloId: 'c', pagina: page, concluido: done);

  test('várias páginas viram um único envio', () async {
    final store = ReadingProgressStore(remote);
    for (var p = 1; p <= 20; p++) {
      await read(store, p);
    }
    expect(remote.sent, isEmpty);
    await store.sync('u');
    expect(remote.sent.map((e) => e.pagina), [20]);
    // Fechar o leitor na mesma página não gera outro envio.
    await read(store, 20);
    await store.sync('u');
    expect(remote.sent, hasLength(1));
  });

  test('envia sozinho depois do intervalo', () async {
    final store = ReadingProgressStore(remote,
        syncInterval: const Duration(milliseconds: 20));
    await read(store, 3);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(remote.sent.single.pagina, 3);
  });

  test('sem rede, guarda no aparelho e envia na próxima abertura', () async {
    remote.online = false;
    final store = ReadingProgressStore(remote);
    await read(store, 12, done: true);
    await read(store, 5);
    await store.sync('u');
    expect(await store.loadPage('u', 'c'), 5);

    final reopened = ReadingProgressStore(remote);
    expect(await reopened.loadPage('u', 'c'), 5);
    remote.online = true;
    await reopened.sync('u');
    expect(remote.sent.single.pagina, 5);
    expect(remote.sent.single.concluido, isTrue);
  });

  test('pendência antiga não apaga avanço feito em outro aparelho', () async {
    remote.online = false;
    await read(ReadingProgressStore(remote), 5);
    remote
      ..online = true
      ..row = (
        pagina: 30,
        atualizadoEm: DateTime.now().toUtc().add(const Duration(hours: 1)),
      );
    final reopened = ReadingProgressStore(remote);
    expect(await reopened.loadPage('u', 'c'), 30);
    await reopened.sync('u');
    expect(remote.sent, isEmpty);
  });

  test('progresso de uma conta não vai para outra', () async {
    remote.online = false;
    final store = ReadingProgressStore(remote);
    await read(store, 5);
    remote.online = true;
    await store.sync('outra');
    expect(remote.sent, isEmpty);
    await store.sync('u');
    expect(remote.sent.single.pagina, 5);
  });
}
