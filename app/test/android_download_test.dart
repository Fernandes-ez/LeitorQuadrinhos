import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/shared/widgets/android_download.dart';

void main() {
  test('Acha o APK entre os arquivos da versão', () {
    expect(
      apkUrlFromRelease({
        'assets': [
          {'browser_download_url': 'https://x/notas.txt'},
          {'browser_download_url': 'https://x/App-v1.apk'},
        ],
      }),
      'https://x/App-v1.apk',
    );
    expect(apkUrlFromRelease({'message': 'API rate limit exceeded'}), isNull);
    expect(apkUrlFromRelease({'assets': <dynamic>[]}), isNull);
  });
}
