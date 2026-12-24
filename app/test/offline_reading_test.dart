import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/features/auth/data/device_service.dart';
import 'package:leitor_quadrinhos/features/reader/data/comic_reader_service.dart';
import 'package:leitor_quadrinhos/features/reader/presentation/downloads_page.dart';
import 'package:leitor_quadrinhos/features/reader/presentation/reader_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// PNG de 1x1.
final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

String _session() {
  final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
  String part(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return jsonEncode({
    'access_token':
        '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part({'exp': exp, 'sub': 'u1'})}.c2ln',
    'expires_in': 3600,
    'expires_at': exp,
    'refresh_token': 'r',
    'token_type': 'bearer',
    'user': {
      'id': 'u1',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'aud': 'authenticated',
      'created_at': '2026-01-01T00:00:00Z',
    },
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  bool? screenOn;

  setUpAll(() async {
    HttpOverrides.global = null; // Conexão real, recusada: porta fechada.
    dir = await Directory.systemTemp.createTemp('offline_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ezftech.leitor_quadrinhos/volume_keys'),
      (_) async => null,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ezftech.leitor_quadrinhos/reader'),
      (call) async {
        if (call.method == 'setKeepScreenOn') {
          screenOn = (call.arguments as Map)['enabled'] as bool;
        }
        return call.method == 'isUnmeteredNetwork' ? false : null;
      },
    );
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      anonKey: 'k',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
    await Supabase.instance.client.auth.setInitialSession(_session());

    final zip = Archive();
    for (final n in ['p10.png', 'p2.png', 'p1.png']) {
      zip.addFile(ArchiveFile.bytes(n, _png));
    }
    await Directory('${dir.path}/comics').create();
    await File('${dir.path}/comics/cap1.cbz')
        .writeAsBytes(ZipEncoder().encode(zip));
    await File('${dir.path}/comics/cap2.cbz.part').writeAsBytes(Uint8List(10));
  });

  tearDownAll(() => dir.delete(recursive: true));

  test('acesso sem rede só com liberação recente do servidor', () async {
    final service = DeviceService();
    await expectLater(service.checkAccess(), throwsA(anything));
    await OfflineAccess.grant('u1');
    expect(await service.checkAccess(), isA<DeviceOffline>());
    await OfflineAccess.grant('u1',
        now: DateTime.now().subtract(const Duration(days: 31)));
    await expectLater(service.checkAccess(), throwsA(anything));
  });

  test('recusa do servidor não é tratada como falta de rede', () {
    expect(
      DeviceService.isConnectionError(
          const PostgrestException(message: 'negado', code: '42501')),
      isFalse,
    );
    expect(DeviceService.isConnectionError(const AuthException('x')), isFalse);
    expect(DeviceService.isConnectionError(const SocketException('x')), isTrue);
  });

  test('download parcial não aparece como baixado', () async {
    final service = ComicReaderService();
    expect(await service.isDownloadedOffline('cap2'), isFalse);
    expect((await service.listOfflineComics()).map((e) => e.capituloId),
        ['cap1']);
  });

  testWidgets('capítulo baixado abre sem rede, na página salva no aparelho',
      (tester) async {
    await tester.runAsync(() async {
      await ComicReaderService().saveProgress(
          capituloId: 'cap1', paginaAtual: 2, totalPaginas: 3);
      await tester.pumpWidget(const MaterialApp(
        home: ReaderPage(capitulo: {
          'id': 'cap1',
          'drive_file_id': 'arquivo-do-drive',
          'titulo': 'Um',
          'numero': 1,
          'saga_id': 's1',
        }),
      ));
      for (var i = 0; i < 40 && find.text('2 / 3').evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    });
    expect(find.text('2 / 3'), findsOneWidget);
    expect(screenOn, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(screenOn, isFalse);
  });

  testWidgets('tela de downloads mostra o título guardado, sem rede',
      (tester) async {
    await tester.runAsync(() async {
      await tester
          .pumpWidget(MaterialApp(home: DownloadsPage(onReconnect: () {})));
      for (var i = 0; i < 40 && find.text('Um').evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    });
    expect(find.text('Um'), findsOneWidget);
    expect(find.text('Reconectar'), findsOneWidget);
  });
}
