import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/shared/services/update_installer.dart';
import 'package:leitor_quadrinhos/shared/widgets/update_dialog.dart';

class _FakeInstaller implements UpdateInstaller {
  var done = Completer<void>();
  late void Function(int, int?) progress;
  int downloads = 0;
  int installs = 0;
  bool cancelled = false;

  @override
  Future<void> download(
    String versao, {
    required void Function(int received, int? total) onProgress,
  }) {
    downloads++;
    progress = onProgress;
    return done.future;
  }

  @override
  Future<void> install() async => installs++;

  @override
  void cancel() => cancelled = true;
}

void main() {
  Future<_FakeInstaller> open(
    WidgetTester tester, {
    bool obrigatoria = false,
  }) async {
    final installer = _FakeInstaller();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => UpdateDialog(
                versao: '9.0.0',
                notas: 'Notas',
                obrigatoria: obrigatoria,
                url: 'https://x/app.apk',
                installer: installer,
              ),
            ),
            child: const Text('abrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    return installer;
  }

  testWidgets('baixa, abre a instalação e deixa repetir sem baixar de novo',
      (tester) async {
    final installer = await open(tester);
    await tester.tap(find.text('Atualizar'));
    await tester.pump();
    installer.progress(40, 100);
    await tester.pump();
    expect(find.text('Baixando: 40%'), findsOneWidget);
    expect(installer.installs, 0);

    installer.done.complete();
    await tester.pumpAndSettle();
    expect(installer.installs, 1);

    await tester.tap(find.text('Instalar'));
    await tester.pumpAndSettle();
    expect(installer.installs, 2);
    expect(installer.downloads, 1);
  });

  testWidgets('se o download falhar, oferece tentar de novo e o navegador',
      (tester) async {
    final installer = await open(tester);
    await tester.tap(find.text('Atualizar'));
    await tester.pump();
    installer.done.completeError(Exception('sem rede'));
    await tester.pumpAndSettle();
    expect(find.text('Baixar pelo navegador'), findsOneWidget);

    installer.done = Completer()..complete();
    await tester.tap(find.text('Tentar de novo'));
    await tester.pumpAndSettle();
    expect(installer.installs, 1);
  });

  testWidgets('cancelar fecha o aviso e interrompe o download', (tester) async {
    final installer = await open(tester);
    await tester.tap(find.text('Atualizar'));
    await tester.pump();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateDialog), findsNothing);
    expect(installer.cancelled, isTrue);
    installer.done.completeError(Exception('cancelado'));
    await tester.pumpAndSettle();
    expect(installer.installs, 0);
  });

  testWidgets('versão obrigatória não deixa adiar', (tester) async {
    await open(tester, obrigatoria: true);
    expect(find.text('Depois'), findsNothing);
  });
}
