import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/features/catalog/presentation/saga_detail_page.dart';
import 'package:leitor_quadrinhos/features/reader/data/comic_reader_service.dart';
import 'package:leitor_quadrinhos/features/reader/data/remote_cbz_book.dart';
import 'package:leitor_quadrinhos/features/reader/presentation/edge_pull_layer.dart';
import 'package:leitor_quadrinhos/features/reader/presentation/reader_page.dart';
import 'package:leitor_quadrinhos/features/reader/presentation/reader_controls.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef _Saved = ({String id, int page, bool done});

/// Livro lido pela internet, com a rede controlada pelo teste.
class _RemoteService extends _FakeService {
  _RemoteService(super.pages);

  bool online = true;
  int fetches = 0;

  @override
  Future<LoadedComic> loadChapter({
    required String capituloId,
    required String driveFileId,
    int? expectedBytes,
    void Function(double progress)? onProgress,
  }) async {
    final zip = Archive();
    for (var i = 0; i < pages.length; i++) {
      // Sobra depois da imagem: cada página passa do trecho inicial de 512 KB.
      final padded = Uint8List(600 * 1024)..setAll(0, pages[i]);
      zip.addFile(ArchiveFile.bytes('p$i.png', padded)
        ..compression = CompressionType.none);
    }
    final bytes = Uint8List.fromList(ZipEncoder().encode(zip));
    return CbzComic(
      await RemoteCbzBook.open(
        fetch: (start, end) async {
          fetches++;
          if (!online) throw Exception('sem rede');
          return (
            bytes: bytes.sublist(start, (end + 1).clamp(0, bytes.length)),
            total: bytes.length,
          );
        },
        isPage: (name) => name.endsWith('.png'),
        compare: (a, b) => a.compareTo(b),
      ),
    );
  }
}

class _FakeService implements ComicReaderService {
  _FakeService(this.pages, {this.savedPage = 1});

  final List<Uint8List> pages;
  final int savedPage;
  final List<_Saved> saved = [];

  bool get completed => saved.any((s) => s.done);

  @override
  Future<LoadedComic> loadChapter({
    required String capituloId,
    required String driveFileId,
    int? expectedBytes,
    void Function(double progress)? onProgress,
  }) async =>
      CbzComic(
        LazyCbzBook.fromEntries([
          for (var i = 0; i < pages.length; i++)
            ArchiveFile('p${i.toString().padLeft(2, '0')}.png',
                pages[i].length, pages[i]),
        ]),
      );

  @override
  Future<Map<String, dynamic>?> nextDownloaded(
    Map<String, dynamic> capitulo,
  ) async =>
      null;

  @override
  Future<int> loadSavedPage(String capituloId) async => savedPage;

  @override
  Future<List<int>> loadBookmarks(String capituloId) async => const [];

  @override
  Future<void> saveProgress({
    required String capituloId,
    required int paginaAtual,
    required int totalPaginas,
    bool? concluido,
  }) async {
    saved.add((
      id: capituloId,
      page: paginaAtual,
      done: concluido ?? (totalPaginas > 0 && paginaAtual >= totalPaginas),
    ));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = Colors.teal,
  );
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  const chapters = [
    {'id': 'c1', 'drive_file_id': 'f1', 'titulo': 'Um', 'numero': 1},
    {'id': 'c2', 'drive_file_id': 'f2', 'titulo': 'Dois', 'numero': 7},
    {'id': 'c3', 'drive_file_id': 'f3', 'titulo': 'Três', 'numero': 3},
  ];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      publishableKey: 'teste',
      authOptions: const FlutterAuthClientOptions(detectSessionInUri: false),
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestWidgetsFlutterBinding.instance.defaultBinaryMessenger;
    for (final name in ['reader', 'volume_keys']) {
      messenger.setMockMethodCallHandler(
        MethodChannel('com.ezftech.leitor_quadrinhos/$name'),
        (_) async => null,
      );
    }
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<_FakeService> open(
    WidgetTester tester, {
    Size size = const Size(400, 800),
    int pageCount = 6,
    (int, int) pageSize = (40, 60),
    int savedPage = 1,
    int chapter = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final png =
        await tester.runAsync(() => _png(pageSize.$1, pageSize.$2));
    final service = _FakeService(
      List.filled(pageCount, png!),
      savedPage: savedPage,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderPage(
          capitulo: chapters[chapter],
          fila: chapters,
          service: service,
        ),
      ),
    );
    await settle(tester);
    return service;
  }

  bool atEnd(WidgetTester tester) =>
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .extentAfter <
      1;

  int currentPage(_FakeService service) => service.saved.last.page;

  Future<void> doubleTap(WidgetTester tester, Offset at) async {
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(at);
  }

  double zoom(WidgetTester tester) => tester
      .widgetList<InteractiveViewer>(find.byType(InteractiveViewer))
      .map((v) => v.transformationController?.value.getMaxScaleOnAxis() ?? 1)
      .reduce((a, b) => a > b ? a : b);

  testWidgets('toque duplo amplia e o arraste move a imagem, não a página',
      (tester) async {
    final service = await open(tester, savedPage: 3);
    service.saved.clear();
    await doubleTap(tester, const Offset(200, 400));
    // Encosta o dedo antes de a animação do zoom terminar.
    await tester.pump(const Duration(milliseconds: 60));
    await tester.dragFrom(const Offset(300, 400), const Offset(-250, 0));
    await settle(tester);
    expect(zoom(tester), greaterThan(1.05));
    await tester.dragFrom(const Offset(300, 400), const Offset(-250, 0));
    await settle(tester);
    await tester.tapAt(const Offset(390, 400));
    await settle(tester);
    expect(service.saved, isEmpty, reason: 'a página não pode mudar com zoom');

    await doubleTap(tester, const Offset(200, 400));
    await settle(tester);
    expect(zoom(tester), closeTo(1, 0.01));
    await tester.dragFrom(const Offset(350, 400), const Offset(-300, 0));
    await settle(tester);
    expect(currentPage(service), 4);
  });

  testWidgets('um arraste muito rápido também vira a página', (tester) async {
    final service = await open(tester, savedPage: 3);
    final finger = await tester.startGesture(const Offset(350, 400));
    // O primeiro movimento já passa da folga do zoom.
    await finger.moveBy(const Offset(-60, 0));
    await finger.moveBy(const Offset(-60, 0));
    await finger.up();
    await settle(tester);
    expect(currentPage(service), 4);
  });

  testWidgets('pela internet, página que falhou volta com "Tentar de novo"',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final png = await tester.runAsync(() => _png(40, 60));
    final service = _RemoteService(List.filled(9, png!));
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderPage(
          capitulo: chapters[1],
          fila: chapters,
          service: service,
        ),
      ),
    );
    await settle(tester);
    expect(find.byType(RawImage), findsWidgets);

    service.online = false;
    final retry = find.textContaining('Tentar de novo');
    for (var i = 0; i < 8 && retry.evaluate().isEmpty; i++) {
      await tester.dragFrom(const Offset(350, 400), const Offset(-300, 0));
      await settle(tester);
    }
    expect(retry, findsOneWidget);

    service.online = true;
    await tester.tap(retry);
    await settle(tester);
    expect(retry, findsNothing);
    expect(find.byType(RawImage), findsWidgets);
  });

  testWidgets('puxar na última página abre o próximo capítulo do guia',
      (tester) async {
    final service = await open(tester, pageCount: 2);
    await tester.dragFrom(const Offset(350, 400), const Offset(-300, 0));
    await settle(tester);
    expect(service.completed, isTrue);
    await tester.dragFrom(const Offset(350, 400), const Offset(-60, 0));
    await settle(tester);
    expect(
      tester.widget<ReaderPage>(find.byType(ReaderPage)).capitulo['id'],
      'c2',
      reason: 'um arraste curto não troca de capítulo',
    );
    await tester.dragFrom(const Offset(350, 400), const Offset(-300, 0));
    await settle(tester);
    final page = tester.widget<ReaderPage>(find.byType(ReaderPage));
    expect(page.capitulo['id'], 'c3');
    expect(page.fila, chapters);
  });

  testWidgets('puxar na primeira página volta ao fim do capítulo anterior',
      (tester) async {
    final service = await open(tester);
    await tester.dragFrom(const Offset(50, 400), const Offset(300, 0));
    await settle(tester);
    final page = tester.widget<ReaderPage>(find.byType(ReaderPage));
    expect(page.capitulo['id'], 'c1');
    expect(page.initialPage, greaterThan(1000));
    expect(service.completed, isFalse);
  });

  testWidgets('saltar para o fim não conclui; avançar dali conclui',
      (tester) async {
    final service = await open(tester);
    final slider = tester.widget<Slider>(find.byType(Slider).first);
    slider.onChanged!(slider.max);
    slider.onChangeEnd?.call(slider.max);
    await settle(tester);
    expect(currentPage(service), 6);
    expect(service.completed, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(service.completed, isTrue);
  });

  testWidgets('página dupla deixa a capa sozinha e responde a clique, teclado e roda', (tester) async {
    final service = await open(tester, size: const Size(1200, 700));
    await tester.tapAt(const Offset(1100, 350));
    await settle(tester);
    expect(currentPage(service), 2);
    expect(find.text('2 e 3 de 6'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await settle(tester);
    expect(currentPage(service), 1);
    final mouse = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(const Offset(600, 350));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
    await settle(tester);
    expect(currentPage(service), 2);
  });

  testWidgets('capítulo lido reabre na primeira página', (tester) async {
    final service = await open(tester, savedPage: 6);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(currentPage(service), 2);
  });

  testWidgets('tiras altas abrem em Webtoon, na página salva', (tester) async {
    final service = await open(tester, pageSize: (40, 120), savedPage: 4);
    final page4 = find.byKey(const ValueKey('webtoon_page_3'));
    expect(tester.getTopLeft(page4).dy, 0);
    expect(service.completed, isFalse);

    for (var i = 0; i < 12 && !service.completed; i++) {
      await tester.dragFrom(const Offset(200, 660), const Offset(0, -600));
      await settle(tester);
    }
    expect(service.completed, isTrue);
    expect(currentPage(service), 6);

    // O arraste que chega ao fim não abre a próxima edição; o seguinte abre.
    String openId() => tester
        .widget<ReaderPage>(find.byType(ReaderPage))
        .capitulo['id'] as String;
    for (var i = 0; i < 6 && !atEnd(tester); i++) {
      await tester.dragFrom(const Offset(200, 660), const Offset(0, -600));
      await settle(tester);
      expect(openId(), 'c2');
    }
    await tester.dragFrom(const Offset(200, 660), const Offset(0, -300));
    await settle(tester);
    expect(openId(), 'c3');
  });

  testWidgets('no automático, mangá se lê da direita para a esquerda',
      (tester) async {
    final png = await tester.runAsync(() => _png(40, 60));
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderPage(
          capitulo: {
            ...chapters[1],
            'sagas': const {
              'titulo': 'Escola de Kitsune',
              'personagens': {
                'editoras': {'tipo': 'manga'},
              },
            },
          },
          service: _FakeService(List.filled(6, png!)),
        ),
      ),
    );
    await settle(tester);
    expect(find.text('Escola de Kitsune'), findsOneWidget);
    expect(tester.widget<PageView>(find.byType(PageView)).reverse, isTrue);
  });

  testWidgets('avançar na última página mostra o fim e leva à próxima',
      (tester) async {
    await open(tester, pageCount: 2, savedPage: 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(find.text('A seguir'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(find.text('Edição 7 lida'), findsOneWidget);

    // Voltar do sistema fecha o fim e mantém a leitura aberta.
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Edição 7 lida'), findsNothing);
    expect(find.byType(ReaderPage), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    await tester.tap(find.text('Ler a próxima'));
    await settle(tester);
    expect(
      tester.widget<ReaderPage>(find.byType(ReaderPage)).capitulo['id'],
      'c3',
    );
  });

  testWidgets('com os controles à mostra, a página cabe entre as barras',
      (tester) async {
    await open(tester);
    final page = tester.getRect(find.byType(PageView));
    expect(page.top, tester.getRect(find.byType(ReaderTopBar)).bottom);
    expect(page.bottom, tester.getRect(find.byType(ReaderBottomBar)).top);
    await tester.tapAt(const Offset(200, 400));
    await settle(tester);
    expect(tester.getSize(find.byType(PageView)), const Size(400, 800));
  });

  testWidgets('a grade não busca páginas que ainda não chegaram',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final png = await tester.runAsync(() => _png(40, 60));
    final service = _RemoteService(List.filled(40, png!));
    await tester.pumpWidget(
      MaterialApp(home: ReaderPage(capitulo: chapters[1], service: service)),
    );
    await settle(tester);
    final before = service.fetches;
    await tester.tap(find.text('Páginas'));
    await settle(tester);
    expect(find.textContaining('de 40 prontas para ler'), findsOneWidget);
    expect(find.byIcon(Icons.download_rounded), findsWidgets);
    expect(service.fetches, before);
    await tester.tap(find.text('3').last);
    await settle(tester);
    expect(find.text('3 de 40'), findsOneWidget);
  });

  testWidgets('ajustes valem para a saga, ou para todas quando pedido',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'reader_preferred_rtl': false,
      'reader_saga_direction_s2': 'western',
    });
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final png = await tester.runAsync(() => _png(40, 60));
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderPage(
          capitulo: {...chapters[1], 'saga_id': 's1'},
          service: _FakeService(List.filled(6, png!)),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('Ajustes'));
    await settle(tester);
    await tester.tap(find.text('Mangá'));
    await settle(tester);
    expect(tester.widget<PageView>(find.byType(PageView)).reverse, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('reader_saga_direction_s1'), 'manga');
    expect(prefs.getBool('reader_preferred_rtl'), isFalse);

    await tester.tap(find.text('Usar em todas as sagas'));
    await settle(tester);
    expect(prefs.getBool('reader_preferred_rtl'), isTrue);
    expect(prefs.getKeys().where((k) => k.startsWith('reader_saga_')), isEmpty);
  });

  test('o nome da edição não repete o número', () {
    String label(Object? numero, String? titulo) =>
        editionLabel({'numero': numero, 'titulo': titulo}, withTitle: true);
    expect(label(1, 'A noite do farol'), 'Edição 1, A noite do farol');
    expect(label(7, 'Capítulo 7'), 'Edição 7');
    expect(label(7, '#007'), 'Edição 7');
    expect(label(1, 'Capítulo 11'), 'Edição 1, Capítulo 11');
    expect(label(null, 'Especial'), 'Especial');
  });

  test('o guia define o próximo capítulo, mesmo fora da ordem numérica', () {
    expect(nextInQueue(chapters, 'c2')!['id'], 'c3');
    expect(nextInQueue(chapters, 'c3'), isNull);
    expect(nextInQueue(chapters, 'outro'), isNull);
  });

  test('texto do botão da saga', () {
    String label({
      bool single = false,
      bool started = false,
      bool inProgress = false,
      bool all = false,
    }) =>
        startReadingLabel(
          numero: 11,
          single: single,
          hasStarted: started,
          inProgress: inProgress,
          readAll: all,
        );
    expect(label(), 'Começar a ler (Cap. #11)');
    expect(label(started: true), 'Continuar Cap. #11');
    expect(label(single: true), 'Ler');
    expect(label(single: true, started: true, inProgress: true), 'Continuar');
    expect(label(started: true, all: true), 'Ler de novo');
  });
}
