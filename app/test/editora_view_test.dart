import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/features/catalog/presentation/personagens_page.dart';

Map<String, dynamic> _personagem(String nome, List<String> sagas) => {
  'id': nome,
  'nome': nome,
  'drive_folder_id': nome,
  'sagas': [
    for (final t in sagas)
      {'id': t, 'titulo': t, 'drive_folder_id': t, 'capitulos': <dynamic>[]},
  ],
};

Future<void> _abrir(
  WidgetTester tester,
  List<Map<String, dynamic>> personagens,
) => tester.pumpWidget(
  MaterialApp(home: Scaffold(body: EditoraView(personagens: personagens))),
);

void main() {
  final heroi = _personagem('Heroína', ['Origem']);

  testWidgets('sagas em fileira própria, fora dos personagens', (tester) async {
    await _abrir(tester, [
      heroi,
      _personagem('Sagas', ['Evento A', 'Evento B', 'Evento C', 'Evento D', 'Última']),
    ]);
    expect(find.text('Sagas e eventos'), findsOneWidget);
    expect(find.text('Ver todas (5)'), findsOneWidget);
    expect(find.text('Personagens'), findsOneWidget);
    expect(find.text('Heroína'), findsOneWidget);
    expect(find.text('Sagas'), findsNothing);

    await tester.enterText(find.byType(TextField), 'ultima');
    await tester.pump();
    expect(find.text('Última'), findsOneWidget);
    expect(find.text('Evento A'), findsNothing);
    expect(find.text('Heroína'), findsNothing);

    await tester.enterText(find.byType(TextField), 'xyz');
    await tester.pump();
    expect(find.text('Nada com “xyz”'), findsOneWidget);
  });

  testWidgets('editora sem a pasta Sagas continua só com personagens', (
    tester,
  ) async {
    await _abrir(tester, [heroi]);
    expect(find.text('Heroína'), findsOneWidget);
    expect(find.text('Sagas e eventos'), findsNothing);
    expect(find.text('Personagens'), findsNothing);
  });
}
