import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/update_installer.dart';

enum _Step { offer, downloading, ready, failed }

/// Aviso de nova versão. Com [installer], baixa e instala sem sair do app;
/// sem ele, ou se falhar, abre [url] no navegador.
class UpdateDialog extends StatefulWidget {
  const UpdateDialog({
    super.key,
    required this.versao,
    required this.notas,
    required this.obrigatoria,
    required this.url,
    this.installer,
  });

  final String versao;
  final String notas;
  final bool obrigatoria;
  final String url;
  final UpdateInstaller? installer;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  var _step = _Step.offer;
  int _percent = 0;

  @override
  void dispose() {
    widget.installer?.cancel();
    super.dispose();
  }

  Future<void> _update() async {
    final installer = widget.installer;
    if (installer == null) return _openBrowser();
    setState(() {
      _step = _Step.downloading;
      _percent = 0;
    });
    try {
      await installer.download(
        widget.versao,
        onProgress: (received, total) {
          if (!mounted || total == null || total <= 0) return;
          final percent = received * 100 ~/ total;
          if (percent != _percent) setState(() => _percent = percent);
        },
      );
      if (mounted) await _install();
    } catch (_) {
      if (mounted) setState(() => _step = _Step.failed);
    }
  }

  Future<void> _install() async {
    // O aviso continua aberto: quem cancelar a instalação pode repetir.
    setState(() => _step = _Step.ready);
    try {
      await widget.installer!.install();
    } catch (_) {
      if (mounted) setState(() => _step = _Step.failed);
    }
  }

  Future<void> _openBrowser() async {
    final uri = Uri.tryParse(widget.url);
    if (uri != null) await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!widget.obrigatoria && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !widget.obrigatoria && _step != _Step.downloading,
        child: AlertDialog(
          title: Text('Nova versão disponível (${widget.versao})'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _content(context),
            ),
          ),
          actions: [
            if (!widget.obrigatoria)
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  _step == _Step.downloading ? 'Cancelar' : 'Depois',
                ),
              ),
            if (_step == _Step.failed)
              TextButton(
                onPressed: _openBrowser,
                child: const Text('Baixar pelo navegador'),
              ),
            if (_step != _Step.downloading)
              FilledButton(
                onPressed: _step == _Step.ready ? _install : _update,
                child: Text(switch (_step) {
                  _Step.ready => 'Instalar',
                  _Step.failed => 'Tentar de novo',
                  _ => widget.installer == null
                      ? 'Baixar atualização'
                      : 'Atualizar',
                }),
              ),
          ],
        ),
      );

  List<Widget> _content(BuildContext context) => switch (_step) {
        _Step.offer => [
            const Text('Uma atualização do Alexandria Comics está disponível.'),
            if (widget.notas.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(widget.notas, style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        _Step.downloading => [
            Text('Baixando: $_percent%'),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: _percent == 0 ? null : _percent / 100,
            ),
          ],
        _Step.ready => const [
            Text(
              'Download concluído. Confirme a instalação na tela do Android. '
              'Se ele pedir, permita que o Alexandria instale apps.',
            ),
          ],
        _Step.failed => const [
            Text(
              'Não foi possível atualizar pelo app. Tente de novo ou baixe '
              'pelo navegador e toque no arquivo baixado para instalar.',
            ),
          ],
      };
}
