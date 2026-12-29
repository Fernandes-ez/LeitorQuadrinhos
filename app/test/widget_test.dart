import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/features/auth/data/device_service.dart';
import 'package:leitor_quadrinhos/main.dart';

void main() {
  testWidgets('Alterna entre o login e o pedido de cadastro',
      (WidgetTester tester) async {
    await tester.pumpWidget(const LeitorQuadrinhosApp());

    expect(find.text('Visite Alexandria'), findsOneWidget);
    expect(find.text('Entrar'), findsOneWidget);
    expect(find.text('Nome'), findsNothing);

    await tester.ensureVisible(find.text('Pedir para entrar no clube'));
    await tester.tap(find.text('Pedir para entrar no clube'));
    await tester.pump();
    expect(find.text('Nome'), findsOneWidget);
    expect(find.text('Entrar'), findsNothing);

    await tester.enterText(find.byType(TextFormField).at(2), '123');
    await tester.ensureVisible(find.text('Enviar solicitação'));
    await tester.tap(find.text('Enviar solicitação'));
    await tester.pump();
    expect(find.text('Informe seu nome.'), findsOneWidget);
    expect(find.text('Use de 6 a 72 caracteres.'), findsOneWidget);
  });

  test('Conta sem perfil recebe o motivo conforme o pedido', () {
    expect(DeviceService.semPerfil('pendente').aguardando, isTrue);
    expect(DeviceService.semPerfil('recusada').title, 'Cadastro não aceito');
    expect(DeviceService.semPerfil(null).title, 'Perfil não encontrado');
  });
}
