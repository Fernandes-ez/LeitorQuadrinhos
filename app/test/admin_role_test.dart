import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leitor_quadrinhos/core/theme/app_theme.dart';
import 'package:leitor_quadrinhos/features/admin/presentation/admin_page.dart';
import 'package:leitor_quadrinhos/features/profile/presentation/public_profile_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, Object?> _perfil(
  String id,
  String nome, {
  bool ativo = true,
  bool admin = false,
  bool dono = false,
}) => {
  'id': id,
  'nome': nome,
  'ativo': ativo,
  'is_admin': admin,
  'dono': dono,
  'limite_aparelhos': 2,
  'aparelhos': <Object>[],
};

void main() {
  final pedidos = <http.Request>[];
  var souDono = true;
  final membros = [
    _perfil('1', 'Ana'),
    _perfil('2', 'Beto', admin: true),
    _perfil('3', 'Caio', ativo: false),
    _perfil('4', 'Duda', admin: true, dono: true),
  ];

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
        final path = req.url.path;
        Object? corpo = <Object>[];
        if (path.endsWith('/is_dono')) corpo = souDono;
        if (path.endsWith('/definir_administrador')) corpo = null;
        if (path.endsWith('/perfis')) {
          final id = req.url.queryParameters['id'];
          corpo = id == null
              ? membros
              : membros.firstWhere((m) => 'eq.${m['id']}' == id);
        }
        return http.Response(
          jsonEncode(corpo),
          200,
          request: req,
          headers: {
            'content-type': 'application/json',
            'content-range': '0-3/4',
          },
        );
      }),
    );
  });
  setUp(() {
    pedidos.clear();
    souDono = true;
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

  Future<void> abrir(WidgetTester tester, Widget tela) async {
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: tela));
    await responder(tester);
  }

  Future<void> abrirMembros(WidgetTester tester) async {
    await abrir(tester, const AdminPage());
    await tester.tap(find.text('Membros'));
    await responder(tester);
  }

  Future<void> confere(WidgetTester tester, String nome, String? opcao) async {
    await tester.tap(find.text(nome));
    await responder(tester);
    for (final o in ['Tornar administrador', 'Tirar a administração']) {
      expect(
        find.text(o),
        o == opcao ? findsOneWidget : findsNothing,
        reason: nome,
      );
    }
    await tester.tapAt(const Offset(5, 5));
    await responder(tester);
  }

  testWidgets('o dono vê a opção que cabe a cada membro', (tester) async {
    await abrirMembros(tester);
    await confere(tester, 'Ana', 'Tornar administrador');
    await confere(tester, 'Beto', 'Tirar a administração');
    await confere(tester, 'Caio', null);
    await confere(tester, 'Duda', null);
  });

  testWidgets('os outros administradores não veem as opções', (tester) async {
    souDono = false;
    await abrirMembros(tester);
    await confere(tester, 'Ana', null);
    await confere(tester, 'Beto', null);
  });

  testWidgets('elege e revoga depois de confirmar', (tester) async {
    await abrirMembros(tester);
    Future<Object?> mudar(String nome, String opcao, String botao) async {
      await tester.tap(find.text(nome));
      await responder(tester);
      await tester.tap(find.text(opcao));
      await responder(tester);
      await tester.tap(find.widgetWithText(FilledButton, botao));
      await responder(tester);
      return jsonDecode(
        pedidos
            .lastWhere((r) => r.url.path.endsWith('/definir_administrador'))
            .body,
      );
    }

    expect(
      await mudar('Ana', 'Tornar administrador', 'Tornar administrador'),
      {'p_id': '1', 'p_admin': true},
    );
    expect(await mudar('Beto', 'Tirar a administração', 'Tirar'), {
      'p_id': '2',
      'p_admin': false,
    });
  });

  testWidgets('o selo só aparece no perfil de administradores', (tester) async {
    await abrir(tester, const PublicProfilePage(userId: '2'));
    expect(find.text('Administrador'), findsOneWidget);
    await abrir(tester, const PublicProfilePage(key: Key('ana'), userId: '1'));
    expect(find.text('Ana'), findsOneWidget);
    expect(find.text('Administrador'), findsNothing);
  });
}
