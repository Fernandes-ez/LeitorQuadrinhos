import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leitor_quadrinhos/core/theme/app_theme.dart';
import 'package:leitor_quadrinhos/features/admin/presentation/password_reset_sheet.dart';
import 'package:leitor_quadrinhos/features/auth/data/device_service.dart';
import 'package:leitor_quadrinhos/features/auth/presentation/login_page.dart';
import 'package:leitor_quadrinhos/features/auth/presentation/new_password_page.dart';
import 'package:leitor_quadrinhos/features/profile/presentation/edit_profile_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

http.Response _json(Object corpo, [int status = 200]) => http.Response(
  jsonEncode(corpo),
  status,
  headers: {'content-type': 'application/json'},
);

const _user = {
  'id': 'u1',
  'aud': 'authenticated',
  'email': 'ana@exemplo.com',
  'app_metadata': <String, Object>{},
  'user_metadata': <String, Object>{},
  'created_at': '2026-12-28T15:00:00Z',
};

void main() {
  final pedidos = <http.Request>[];
  late Future<http.Response> Function(http.Request) servidor;
  final mock = MockClient((req) {
    pedidos.add(req);
    return servidor(req);
  });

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
      httpClient: mock,
    );
  });
  setUp(pedidos.clear);

  Future<void> abrir(WidgetTester tester, Widget home) =>
      tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: home));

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

  Widget botao(Future<void> Function(BuildContext) onTap) => Scaffold(
    body: Builder(
      builder: (c) =>
          TextButton(onPressed: () => onTap(c), child: const Text('abrir')),
    ),
  );

  group('senha nova', () {
    SupabaseClient cliente() => SupabaseClient(
      'http://127.0.0.1:9',
      'k',
      httpClient: mock,
      authOptions: const AuthClientOptions(
        autoRefreshToken: false,
        authFlowType: AuthFlowType.implicit,
      ),
    );

    Future<void> salvar(WidgetTester tester, String senha) async {
      await tester.enterText(find.byType(TextFormField), senha);
      await tester.tap(find.text('Salvar a senha'));
      await tester.pumpAndSettle();
    }

    testWidgets('gasta o código uma vez, mesmo com a senha recusada', (
      tester,
    ) async {
      var recusa = true;
      servidor = (req) async {
        if (req.url.path.endsWith('/verify')) {
          return _json({
            'access_token': 'a.b.c',
            'token_type': 'bearer',
            'expires_in': 3600,
            'refresh_token': 'r',
            'user': _user,
          });
        }
        if (req.url.path.endsWith('/user') && recusa) {
          recusa = false;
          return _json({'error_code': 'same_password', 'msg': 'x'}, 422);
        }
        return _json(_user);
      };
      var fim = false;
      await abrir(
        tester,
        NewPasswordPage(
          code: 'abc',
          client: cliente(),
          onDone: () => fim = true,
        ),
      );

      await salvar(tester, '123');
      expect(find.text('Use de 6 a 72 caracteres.'), findsOneWidget);
      expect(pedidos, isEmpty);

      await salvar(tester, 'antiga1');
      expect(find.textContaining('Essa já é a sua senha'), findsOneWidget);

      await salvar(tester, 'novinha1');
      expect(find.text('Senha trocada'), findsOneWidget);
      final verificar = pedidos.where((p) => p.url.path.endsWith('/verify'));
      expect(
        jsonDecode(verificar.single.body),
        containsPair('token_hash', 'abc'),
      );
      expect(pedidos.last.url.path, endsWith('/logout'));
      expect(pedidos.last.url.queryParameters['scope'], 'global');

      await tester.tap(find.text('Entrar'));
      expect(fim, isTrue);
    });

    testWidgets('link vencido manda pedir outro', (tester) async {
      servidor = (_) async =>
          _json({'error_code': 'otp_expired', 'msg': 'x'}, 403);
      await abrir(
        tester,
        NewPasswordPage(code: 'abc', client: cliente(), onDone: () {}),
      );
      await salvar(tester, 'novinha1');
      expect(find.textContaining('já foi usado ou venceu'), findsOneWidget);
    });
  });

  testWidgets('o admin envia o link ou copia', (tester) async {
    servidor = (req) async => _json(
      jsonDecode(req.body)['acao'] == 'link'
          ? {'email': 'ana@exemplo.com', 'link': 'https://l'}
          : {'email': 'ana@exemplo.com'},
    );
    String? copiado;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiado = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await abrir(
      tester,
      botao(
        (c) => showPasswordResetSheet(
          c,
          PerfilUsuario.fromMap(const {'id': 'u1', 'nome': 'Ana'}),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(pedidos, isEmpty);

    await tester.tap(find.text('Enviar por e-mail'));
    await responder(tester);
    expect(jsonDecode(pedidos.last.body), {'id': 'u1', 'acao': 'email'});
    expect(find.textContaining('Link enviado para ana@exemplo.com'), findsOne);

    await tester.tap(find.text('Copiar um link'));
    await responder(tester);
    expect(copiado, 'https://l');
  });

  testWidgets('esqueci a senha pede o link e avisa o que esperar', (
    tester,
  ) async {
    servidor = (_) async => _json(const <String, Object>{});
    await abrir(tester, const LoginPage());
    await tester.ensureVisible(find.text('Esqueci minha senha'));
    await tester.enterText(find.byType(TextFormField).first, 'ana@exemplo.com');
    await tester.tap(find.text('Esqueci minha senha'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enviar o link'));
    await responder(tester);
    expect(pedidos.single.url.path, endsWith('/recover'));
    expect(
      jsonDecode(pedidos.single.body),
      containsPair('email', 'ana@exemplo.com'),
    );
    expect(find.textContaining('Se este e-mail tem conta'), findsOneWidget);
  });

  testWidgets('o perfil salva nome e bio sem espaços sobrando', (tester) async {
    servidor = (req) async => http.Response('', 204, request: req);
    ({String nome, String bio})? salvo;
    await abrir(
      tester,
      botao((c) async {
        salvo = await showEditProfileSheet(c, nome: 'Ana', bio: '');
      }),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    final campos = find.byType(TextFormField);
    await tester.enterText(campos.first, ' ');
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    expect(find.text('Informe seu nome.'), findsOneWidget);

    await tester.enterText(campos.first, ' Ana   Lima ');
    await tester.enterText(campos.last, 'Leio X-Men. ');
    await tester.tap(find.text('Salvar'));
    await responder(tester);
    expect(salvo, (nome: 'Ana Lima', bio: 'Leio X-Men.'));
    expect(jsonDecode(pedidos.single.body), {
      'nome': 'Ana Lima',
      'bio': 'Leio X-Men.',
    });
  });
}
