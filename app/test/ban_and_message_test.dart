import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leitor_quadrinhos/core/theme/app_theme.dart';
import 'package:leitor_quadrinhos/features/admin/presentation/members_tab.dart';
import 'package:leitor_quadrinhos/features/auth/data/device_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, Object?> _perfil(
  String id,
  String nome, {
  bool ativo = true,
  bool admin = false,
  Map<String, Object?>? banimento,
}) => {
  'id': id,
  'nome': nome,
  'ativo': ativo,
  'is_admin': admin,
  'limite_aparelhos': 2,
  'aparelhos': <Object>[],
  'banimentos': banimento,
};

void main() {
  final pedidos = <http.Request>[];
  final amanha = DateTime.now().add(const Duration(days: 1)).toUtc();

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
        pedidos.add(req);
        final perfis = req.url.path.endsWith('/perfis');
        return http.Response(
          perfis
              ? jsonEncode([
                  _perfil('1', 'Ana'),
                  _perfil('2', 'Beto', admin: true),
                  _perfil(
                    '3',
                    'Caio',
                    banimento: {
                      'ate': amanha.toIso8601String(),
                      'motivo': 'Spam',
                    },
                  ),
                  _perfil(
                    '4',
                    'Duda',
                    ativo: false,
                    banimento: {'ate': null, 'motivo': ''},
                  ),
                  _perfil('5', 'Enzo', ativo: false),
                ])
              : 'null',
          200,
          request: req,
          headers: {
            'content-type': 'application/json',
            'content-range': '0-4/5',
          },
        );
      }),
    );
  });
  setUp(pedidos.clear);

  /// As respostas do Supabase chegam fora do relógio do teste.
  Future<void> responder(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
  }

  Future<void> abrir(WidgetTester tester, {List<String>? devolvidos}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: MembersTab(
            onCreate: () async {},
            onLimit: (_) async {},
            onReset: (_) async {},
            onRestore: (p) async => devolvidos?.add(p.nome),
          ),
        ),
      ),
    );
    await responder(tester);
  }

  testWidgets('cada membro tem as opções que cabem a ele', (tester) async {
    await abrir(tester);
    expect(find.textContaining('Banido até'), findsOneWidget);
    expect(find.textContaining('Banido para sempre'), findsOneWidget);
    expect(find.textContaining('Sem acesso'), findsOneWidget);

    Future<void> confere(
      String nome, {
      required bool mensagem,
      required bool banir,
      String? devolver,
    }) async {
      await tester.tap(find.text(nome));
      await tester.pumpAndSettle();
      Matcher tem(bool v) => v ? findsOneWidget : findsNothing;
      expect(find.text('Enviar mensagem'), tem(mensagem), reason: nome);
      expect(find.text('Banir'), tem(banir), reason: nome);
      for (final rotulo in ['Tirar o banimento', 'Devolver o acesso']) {
        expect(find.text(rotulo), tem(rotulo == devolver), reason: nome);
      }
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
    }

    await confere('Ana', mensagem: true, banir: true);
    await confere('Beto', mensagem: true, banir: false);
    await confere(
      'Caio',
      mensagem: false,
      banir: false,
      devolver: 'Tirar o banimento',
    );
    await confere(
      'Duda',
      mensagem: false,
      banir: false,
      devolver: 'Tirar o banimento',
    );
    await confere(
      'Enzo',
      mensagem: false,
      banir: false,
      devolver: 'Devolver o acesso',
    );
  });

  testWidgets('bane com o prazo e o motivo escolhidos', (tester) async {
    await abrir(tester);
    Future<Map<String, dynamic>> banir(String prazo, String botao) async {
      await tester.tap(find.text('Ana'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Banir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(prazo));
      await tester.enterText(find.byType(TextField).last, ' Spoiler ');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.widgetWithText(FilledButton, botao));
      await tester.tap(find.widgetWithText(FilledButton, botao));
      await responder(tester);
      return jsonDecode(
        pedidos.lastWhere((r) => r.url.path.endsWith('/banir_membro')).body,
      ) as Map<String, dynamic>;
    }

    expect(await banir('30 dias', 'Banir por 30 dias'), {
      'p_id': '1',
      'p_dias': 30,
      'p_motivo': 'Spoiler',
    });
    expect(find.text('Ana foi banido por 30 dias.'), findsOneWidget);
    expect(await banir('Para sempre', 'Banir para sempre'), {
      'p_id': '1',
      'p_dias': null,
      'p_motivo': 'Spoiler',
    });
  });

  testWidgets('tirar o banimento devolve o acesso', (tester) async {
    final devolvidos = <String>[];
    await abrir(tester, devolvidos: devolvidos);
    await tester.tap(find.text('Caio'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tirar o banimento'));
    await responder(tester);
    expect(devolvidos, ['Caio']);
  });

  test('o banimento temporário acaba sozinho', () {
    final ate = DateTime(2027, 1, 9, 14, 30);
    final map = {'ate': ate.toIso8601String(), 'motivo': 'Spam'};
    final antes = Banimento.fromMap(map, now: DateTime(2027, 1, 9, 14))!;
    expect(antes.prazo, 'até 09/01/2027 às 14:30');
    expect(Banimento.fromMap(map, now: DateTime(2027, 1, 9, 15)), isNull);
    expect(
      DeviceService.banido(antes).message,
      'Você volta a ter acesso em 09/01/2027 às 14:30.\n\nMotivo: Spam',
    );
    expect(DeviceService.banido(const Banimento()).title, 'Conta banida');
  });
}
