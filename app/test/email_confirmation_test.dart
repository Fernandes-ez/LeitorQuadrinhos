import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leitor_quadrinhos/core/theme/app_theme.dart';
import 'package:leitor_quadrinhos/features/admin/presentation/signup_requests_section.dart';
import 'package:leitor_quadrinhos/features/auth/data/device_service.dart';
import 'package:leitor_quadrinhos/features/auth/presentation/auth_gate.dart';
import 'package:leitor_quadrinhos/features/auth/presentation/confirm_email_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

http.Response _json(Object? corpo, [int status = 200]) => http.Response(
  jsonEncode(corpo),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  final pedidos = <http.Request>[];
  late http.Response Function(http.Request) servidor;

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
        // O cliente do banco lê o pedido de dentro da resposta.
        final r = servidor(req);
        return http.Response.bytes(
          r.bodyBytes,
          r.statusCode,
          headers: r.headers,
          request: req,
        );
      }),
    );
  });
  setUp(pedidos.clear);

  /// As respostas do Supabase chegam fora do relógio do teste.
  Future<void> responder(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
  }

  Future<void> abrir(WidgetTester tester, Widget home) async {
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: home));
    await responder(tester);
  }

  testWidgets('o link do e-mail confirma o endereço', (tester) async {
    servidor = (_) => _json(true);
    var saiu = false;
    await abrir(
      tester,
      ConfirmEmailPage(code: 'abc', onDone: () => saiu = true),
    );
    expect(pedidos.single.url.path, endsWith('/rpc/confirmar_email_cadastro'));
    expect(jsonDecode(pedidos.single.body), {'p_codigo': 'abc'});
    expect(find.text('E-mail confirmado'), findsOneWidget);
    await tester.tap(find.text('Continuar'));
    expect(saiu, isTrue);
  });

  testWidgets('link desconhecido ou cortado não confirma', (tester) async {
    servidor = (_) => _json(false);
    await abrir(tester, ConfirmEmailPage(code: 'abc', onDone: () {}));
    expect(find.text('Este link não vale mais'), findsOneWidget);

    servidor = (_) => _json({'code': '22P02', 'message': 'uuid'}, 400);
    await abrir(
      tester,
      ConfirmEmailPage(key: UniqueKey(), code: 'ab', onDone: () {}),
    );
    expect(find.text('Este link não vale mais'), findsOneWidget);
  });

  testWidgets('quem espera a resposta pede o link de novo', (tester) async {
    servidor = (_) => _json({
      'code': 'P0001',
      'message': 'O link saiu há pouco. Espere um minuto.',
    }, 400);
    final espera = DeviceService.semPerfil(
      'pendente',
      emailAConfirmar: 'ana@exemplo.com',
    );
    await abrir(
      tester,
      BlockedScreen(
        title: espera.title,
        message: espera.message,
        emailAConfirmar: espera.emailAConfirmar,
        onRetry: () {},
      ),
    );
    expect(find.textContaining('ana@exemplo.com'), findsOneWidget);
    await tester.tap(find.text('Mandar o link de novo'));
    await responder(tester);
    expect(
      find.text('O link saiu há pouco. Espere um minuto.'),
      findsOneWidget,
    );
  });

  testWidgets('aceitar sem o e-mail confirmado pede certeza', (tester) async {
    servidor = (req) => req.url.path.contains('/rpc/')
        ? _json(null)
        : _json([
            {
              'id': 'p1',
              'nome': 'Ana',
              'email': 'ana@exemplo.com',
              'mensagem': '',
              'status': 'pendente',
              'criado_em': '2027-01-02T03:00:00Z',
              'email_confirmado_em': null,
            },
          ]);
    await abrir(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: SignupRequestsSection(onAccepted: () {}),
        ),
      ),
    );
    expect(find.text('E-mail ainda não confirmado'), findsOneWidget);
    await tester.tap(find.text('Aceitar'));
    await tester.pumpAndSettle();
    expect(pedidos.where((p) => p.url.path.contains('/rpc/')), isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Aceitar').last);
    await responder(tester);
    expect(
      pedidos.where(
        (p) => p.url.path.endsWith('responder_solicitacao_cadastro'),
      ),
      hasLength(1),
    );
  });
}
