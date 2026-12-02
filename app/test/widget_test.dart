import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/main.dart';

void main() {
  testWidgets('Exibe tela de login restrito sem botão de cadastro',
      (WidgetTester tester) async {
    await tester.pumpWidget(const LeitorQuadrinhosApp());

    expect(find.text('ALEXANDRIA'), findsOneWidget);
    expect(find.text('COMICS'), findsOneWidget);
    expect(find.text('Entrar'), findsOneWidget);
    expect(find.textContaining('Cadastrar'), findsNothing);
  });
}
