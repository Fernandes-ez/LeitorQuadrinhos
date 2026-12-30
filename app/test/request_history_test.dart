import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leitor_quadrinhos/core/theme/app_theme.dart';
import 'package:leitor_quadrinhos/features/admin/presentation/request_history_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _pedidos = [
  for (var i = 0; i < 35; i++)
    {
      'id': '$i',
      'titulo': 'Pedido $i',
      'detalhe': i == 0 ? 'Edições 1 a 6, de 2012' : '',
      'status': i == 1 ? 'recusado' : 'adicionado',
      'criado_em': '2026-12-28T15:00:00Z',
      'respondido_em': '2026-12-29T15:00:00Z',
      'autor': {'nome': 'Ana'},
      'quem': i == 2 ? null : {'nome': 'Bruno'},
    },
];

void main() {
  final urls = <Uri>[];
  var falha = false;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      anonKey: 'k',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
      httpClient: MockClient((req) async {
        urls.add(req.url);
        final q = req.url.queryParameters;
        Object corpo = const [];
        if (req.url.path.endsWith('solicitacoes_cadastro')) {
          corpo = [
            {
              'id': 'c',
              'nome': 'Carla',
              'email': 'carla@exemplo.com',
              'mensagem': '',
              'status': 'aceita',
              'criado_em': '2026-12-28T15:00:00Z',
              'respondido_em': '2026-12-29T15:00:00Z',
              'quem': {'nome': 'Bruno'},
            },
          ];
        } else if (q['tipo'] == 'eq.pedido') {
          corpo = _pedidos
              .skip(int.parse(q['offset']!))
              .take(int.parse(q['limit']!))
              .toList();
        }
        return http.Response(
          jsonEncode(falha ? {'message': 'x'} : corpo),
          falha ? 400 : 200,
          headers: {'content-type': 'application/json; charset=utf-8'},
          request: req,
        );
      }),
    );
  });

  Future<void> abrir(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.dark(), home: const RequestHistoryPage()),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('mostra resposta, data e quem respondeu, e pagina', (
    tester,
  ) async {
    await abrir(tester);
    expect(find.text('Edições 1 a 6, de 2012'), findsOneWidget);
    expect(find.text('Ana, 28/12/2026'), findsWidgets);
    expect(
      find.text(
        'Entrou no acervo em 29/12/2026, por Bruno',
        findRichText: true,
      ),
      findsWidgets,
    );
    expect(
      find.text('Não vai entrar em 29/12/2026, por Bruno', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.text('Entrou no acervo em 29/12/2026', findRichText: true),
      findsOneWidget,
    );
    expect(urls.last.queryParameters['status'], 'in.("adicionado","recusado")');

    final lista = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(
      find.text('Ver mais'),
      400,
      scrollable: lista,
    );
    expect(find.text('Pedido 30'), findsNothing);
    await tester.tap(find.text('Ver mais'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Pedido 34'),
      400,
      scrollable: lista,
    );
    expect(find.text('Ver mais'), findsNothing);
  });

  testWidgets('envios vazios e cadastros aceitos', (tester) async {
    await abrir(tester);
    await tester.tap(find.text('Enviadas'));
    await tester.pumpAndSettle();
    expect(find.text('Nenhum envio respondido ainda.'), findsOneWidget);
    await tester.tap(find.text('Cadastros'));
    await tester.pumpAndSettle();
    expect(find.text('Carla'), findsOneWidget);
    expect(
      find.text('Aceito em 29/12/2026, por Bruno', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('falha ao carregar deixa tentar de novo', (tester) async {
    falha = true;
    await abrir(tester);
    expect(find.text('Não deu para carregar o histórico.'), findsOneWidget);
    falha = false;
    await tester.tap(find.text('Tentar de novo'));
    await tester.pumpAndSettle();
    expect(find.text('Pedido 0'), findsOneWidget);
  });
}
