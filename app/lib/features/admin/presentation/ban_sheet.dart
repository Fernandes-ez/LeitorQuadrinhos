import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sheets.dart';
import '../../auth/data/device_service.dart';

/// Escolhe o prazo e o motivo, e bane [perfil].
Future<void> showBanSheet(BuildContext context, PerfilUsuario perfil) async {
  final aviso = await showAppSheet<String>(
    context,
    builder: (_) => _BanSheet(perfil),
  );
  if (aviso != null && context.mounted) showMessage(context, aviso);
}

class _BanSheet extends StatefulWidget {
  const _BanSheet(this.perfil);

  final PerfilUsuario perfil;

  @override
  State<_BanSheet> createState() => _BanSheetState();
}

class _BanSheetState extends State<_BanSheet> {
  /// Dias de cada opção; nulo é para sempre.
  static const _prazos = <(int?, String)>[
    (1, '1 dia'),
    (3, '3 dias'),
    (7, '7 dias'),
    (30, '30 dias'),
    (90, '90 dias'),
    (null, 'Para sempre'),
  ];

  final _motivo = TextEditingController();
  (int?, String) _prazo = _prazos[2];
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _motivo.dispose();
    super.dispose();
  }

  Future<void> _ban() async {
    final (dias, nome) = _prazo;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.rpc<void>(
        'banir_membro',
        params: {
          'p_id': widget.perfil.id,
          'p_dias': dias,
          'p_motivo': _motivo.text.trim(),
        },
      );
      if (!mounted) return;
      Navigator.pop(
        context,
        dias == null
            ? '${widget.perfil.nome} foi banido para sempre.'
            : '${widget.perfil.nome} foi banido por $nome.',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e is PostgrestException
            ? e.message
            : 'Não deu para banir. Confira a internet e tente de novo.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final permanente = _prazo.$1 == null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Banir ${widget.perfil.nome}', style: theme.textTheme.titleLarge),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final p in _prazos)
              ChoiceChip(
                label: Text(p.$2),
                labelStyle: const TextStyle(
                  fontFamily: 'Barlow',
                  fontSize: 15,
                  color: AppTheme.textPrimary,
                ),
                selected: p == _prazo,
                showCheckmark: false,
                onSelected: _saving ? null : (_) => setState(() => _prazo = p),
              ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _motivo,
          enabled: !_saving,
          maxLength: 200,
          minLines: 1,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Motivo (opcional)',
            helperText: 'A pessoa vê o motivo ao tentar entrar.',
          ),
        ),
        const SizedBox(height: 8),
        Text(
          permanente ? 'A pessoa perde o acesso até você tirar o banimento.' : 'A pessoa perde o acesso agora e volta sozinha no fim do prazo.',
          style: const TextStyle(
            fontSize: 15,
            height: 1.4,
            color: AppTheme.textMuted,
          ),
        ),
        if (_error case final erro?) ...[
          const SizedBox(height: 12),
          Text(erro, style: TextStyle(color: theme.colorScheme.error)),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _saving ? null : _ban,
          style: FilledButton.styleFrom(minimumSize: const Size(56, 48)),
          child: Text(
            _saving
                ? 'Banindo…'
                : permanente
                ? 'Banir para sempre'
                : 'Banir por ${_prazo.$2}',
          ),
        ),
      ],
    );
  }
}
