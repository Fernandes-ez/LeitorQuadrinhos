import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/shared/widgets/twitter_link.dart';

void main() {
  for (final abre in [true, false]) {
    testWidgets('Toque leva ao perfil no Twitter (abre: $abre)', (
      tester,
    ) async {
      final abertos = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/url_launcher'),
        (call) async {
          if (call.method == 'launch') {
            abertos.add((call.arguments as Map)['url']);
          }
          return abre;
        },
      );
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: TwitterLink())),
      );
      await tester.tap(find.text('Siga o Alexandria no Twitter'));
      await tester.pumpAndSettle();
      expect(abertos, ['https://x.com/AlexandriaComic']);
      expect(
        find.text('Não deu para abrir o Twitter.'),
        abre ? findsNothing : findsOneWidget,
      );
    });
  }
}
