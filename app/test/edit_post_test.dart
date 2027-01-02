import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leitor_quadrinhos/core/theme/app_theme.dart';
import 'package:leitor_quadrinhos/features/feed/data/feed_service.dart';
import 'package:leitor_quadrinhos/features/feed/presentation/post_card.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _eu = '11111111-1111-1111-1111-111111111111';
const _ana = {'tipo': 'pessoa', 'id': 'a', 'nome': 'Ana Lima'};

Json _post(String texto, {String tipo = 'post', String autor = _eu}) => {
  'id': 'p1',
  'usuario_id': autor,
  'tipo': tipo,
  'texto': texto,
  'marcas': [_ana],
  'contem_spoiler': false,
  'criado_em': '2027-01-01T12:00:00Z',
  'editado_em': null,
  'perfis': {'nome': 'Bia', 'avatar_url': null},
  if (tipo != 'post') ...{
    'saga_id': 's1',
    'sagas': {'id': 's1', 'titulo': 'O Farol', 'capitulos': <Object>[]},
  },
};

void main() {
  final salvos = <Json>[];
  var falhar = false;
  late Json linha;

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
        Object? corpo = <Object>[];
        if (req.url.path.endsWith('/token')) {
          corpo = {
            'access_token': 'a.b.c',
            'token_type': 'bearer',
            'expires_in': 3600,
            'refresh_token': 'r',
            'user': {
              'id': _eu,
              'aud': 'authenticated',
              'app_metadata': <String, Object>{},
              'user_metadata': <String, Object>{},
              'created_at': '2027-01-01T00:00:00Z',
            },
          };
        }
        if (req.method == 'PATCH') {
          final novo = Json.from(jsonDecode(req.body) as Map);
          salvos.add(novo);
          corpo = {...linha, ...novo, 'editado_em': '2027-01-02T12:00:00Z'};
        }
        return http.Response(
          jsonEncode(corpo),
          falhar && req.method == 'PATCH' ? 500 : 200,
          request: req,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'bia@exemplo.com',
      password: 'x',
    );
  });
  setUp(() {
    salvos.clear();
    falhar = false;
  });

  /// As respostas do Supabase chegam fora do relógio do teste.
  Future<void> responder(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> mostrar(WidgetTester tester, Json post) async {
    linha = post;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: PostCard(post: FeedPost(post), onDeleted: () {}),
        ),
      ),
    );
  }

  Future<void> editar(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Opções do post'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar post'));
    await responder(tester);
  }

  FilledButton salvar(WidgetTester tester) =>
      tester.widget(find.widgetWithText(FilledButton, 'Salvar'));

  testWidgets('edita o texto e mantém a marca', (tester) async {
    await mostrar(tester, _post('Oi @Ana Lima'));
    expect(find.textContaining('editado'), findsNothing);
    await editar(tester);
    expect(salvar(tester).onPressed, isNull, reason: 'nada mudou');

    await tester.enterText(find.byType(TextField), 'Olá @Ana Lima!');
    await tester.pump();
    await tester.tap(find.text('Salvar'));
    await responder(tester);

    expect(salvos.single['texto'], 'Olá @Ana Lima!');
    expect(salvos.single['marcas'], [_ana]);
    expect(find.text('Post atualizado.'), findsOneWidget);
    expect(find.textContaining('editado'), findsOneWidget);
    expect(find.textContaining('Olá', findRichText: true), findsOneWidget);
  });

  testWidgets('a opinião guarda a nota, o clima e a saga', (tester) async {
    await mostrar(tester, _post('Muito bom [Amei • Sombrio]', tipo: 'resenha'));
    await editar(tester);
    final campo = tester.widget<TextField>(find.byType(TextField));
    expect(campo.controller!.text, 'Muito bom');
    expect(find.byTooltip('Tirar a saga'), findsNothing);

    await tester.enterText(find.byType(TextField), 'Ótimo');
    await tester.pump();
    await tester.tap(find.text('Salvar'));
    await responder(tester);
    expect(salvos.single['texto'], 'Ótimo [Amei • Sombrio]');
    expect(salvos.single['saga_id'], 's1');
  });

  testWidgets('falha mantém o que foi escrito e sair pede confirmação', (
    tester,
  ) async {
    falhar = true;
    await mostrar(tester, _post('Antes'));
    await editar(tester);
    await tester.enterText(find.byType(TextField), 'Depois');
    await tester.pump();
    await tester.tap(find.text('Salvar'));
    await responder(tester);
    expect(find.text('Não deu para salvar. Tente de novo.'), findsOneWidget);
    expect(find.text('Depois'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Descartar as mudanças?'), findsOneWidget);
    await tester.tap(find.text('Descartar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Antes', findRichText: true), findsOneWidget);
  });

  testWidgets('post de outra pessoa não tem opções', (tester) async {
    await mostrar(tester, _post('Oi', autor: 'outra'));
    expect(find.byTooltip('Opções do post'), findsNothing);
  });
}
