import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

const _repo = 'Fernandes-ez/LeitorQuadrinhos';

/// Link do APK dentro da resposta da última versão no GitHub.
String? apkUrlFromRelease(Object? release) {
  if (release case {'assets': final List<dynamic> assets}) {
    for (final asset in assets) {
      if (asset case {'browser_download_url': final String url}
          when url.endsWith('.apk')) {
        return url;
      }
    }
  }
  return null;
}

/// Baixa o APK mais recente. Só aparece no site, e nunca no iPhone.
class AndroidDownloadButton extends StatefulWidget {
  const AndroidDownloadButton({super.key});

  static bool get available =>
      kIsWeb && defaultTargetPlatform != TargetPlatform.iOS;

  @override
  State<AndroidDownloadButton> createState() => _AndroidDownloadButtonState();
}

class _AndroidDownloadButtonState extends State<AndroidDownloadButton> {
  // Enquanto o link direto não chega, vale a página da última versão.
  Uri _url = Uri.parse('https://github.com/$_repo/releases/latest');

  @override
  void initState() {
    super.initState();
    // Busca antes do toque: o navegador bloqueia links abertos depois de uma
    // espera.
    if (AndroidDownloadButton.available) _load();
  }

  Future<void> _load() async {
    try {
      final response = await http.get(
        Uri.parse('https://api.github.com/repos/$_repo/releases/latest'),
      );
      final url = apkUrlFromRelease(jsonDecode(response.body));
      if (url != null) _url = Uri.parse(url);
    } catch (_) {
      // Sem resposta, o botão abre a página da última versão.
    }
  }

  @override
  Widget build(BuildContext context) => !AndroidDownloadButton.available
      ? const SizedBox.shrink()
      : TextButton.icon(
          onPressed: () => launchUrl(_url),
          icon: const Icon(Icons.android_rounded, size: 20),
          label: const Text('Baixar para Android'),
        );
}
