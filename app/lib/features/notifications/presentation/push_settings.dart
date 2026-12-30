import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/sheets.dart';
import '../data/push_service.dart';

/// Liga as notificações a pedido da pessoa e diz o que deu errado, se deu.
Future<bool> turnOnPush(BuildContext context) async {
  try {
    if (await PushService.instance.turnOn()) return true;
    if (context.mounted) {
      showMessage(context, 'As notificações não foram permitidas.');
    }
  } catch (_) {
    if (context.mounted) {
      showMessage(context, 'Não deu para ativar. Tente de novo.');
    }
  }
  return false;
}

/// Oferece as notificações uma vez, na primeira visita depois de entrar.
Future<void> offerPushIfNeeded(BuildContext context) async {
  if (!await PushService.instance.shouldOffer() || !context.mounted) return;
  await PushService.instance.markOffered();
  if (!context.mounted) return;
  final quer = await showAppSheet<bool>(
    context,
    builder: (ctx) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Quer receber notificações?',
          style: Theme.of(ctx).textTheme.headlineMedium,
        ),
        const SizedBox(height: 8),
        const Text(
          'Avisamos quando entrar edição nova, quando responderem ao que você '
          'pediu e quando falarem com você. Dá para mudar depois em Conta.',
          style: TextStyle(fontSize: 16, height: 1.4),
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
          child: const Text('Ativar'),
        ),
        const SizedBox(height: 4),
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
          child: const Text('Agora não'),
        ),
      ],
    ),
  );
  if (quer == true && context.mounted) await turnOnPush(context);
}

/// Notificações deste aparelho e o que a pessoa quer receber.
class PushSettingsPage extends StatefulWidget {
  const PushSettingsPage({super.key});

  @override
  State<PushSettingsPage> createState() => _PushSettingsPageState();
}

class _PushSettingsPageState extends State<PushSettingsPage>
    with WidgetsBindingObserver {
  final _service = PushService.instance;
  PushSupport? _support;
  bool _on = false;
  bool _busy = false;
  Set<PushTopic>? _muted;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadDevice();
    _loadTopics();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // A pessoa pode voltar das configurações do aparelho.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy) _loadDevice();
  }

  Future<void> _loadDevice() async {
    final (support, on) = await (_service.support(), _service.isOn()).wait;
    if (!mounted) return;
    setState(() {
      _support = support;
      _on = on;
    });
  }

  Future<void> _loadTopics() async {
    setState(() => _failed = false);
    try {
      final muted = await _service.mutedTopics();
      if (mounted) setState(() => _muted = muted);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _toggle(bool on) async {
    setState(() => _busy = true);
    if (on) {
      await turnOnPush(context);
    } else {
      try {
        await _service.turnOff();
      } catch (_) {
        if (mounted) {
          showMessage(context, 'Não deu para desativar. Tente de novo.');
        }
      }
    }
    await _loadDevice();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _toggleTopic(PushTopic t, bool on) async {
    final antes = _muted!;
    final depois = {...antes};
    on ? depois.remove(t) : depois.add(t);
    setState(() => _muted = depois);
    try {
      await _service.saveMutedTopics(depois);
    } catch (_) {
      if (!mounted) return;
      setState(() => _muted = antes);
      showMessage(context, 'Não deu para salvar. Tente de novo.');
    }
  }

  static const _muted14 = TextStyle(
    fontSize: 14,
    height: 1.4,
    color: AppTheme.textMuted,
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Notificações')),
    body: SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: _support == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                  children: [..._device(), if (_on) ..._topics()],
                ),
        ),
      ),
    ),
  );

  List<Widget> _device() => switch (_support!) {
    PushSupport.unavailable => const [
      Text(
        'Este aparelho ou navegador não recebe notificações do Alexandria.',
        style: TextStyle(fontSize: 16, height: 1.4),
      ),
    ],
    PushSupport.needsInstall => const [
      Text(
        'No iPhone e no iPad, as notificações só funcionam com o Alexandria '
        'na Tela de Início. No Safari, toque em Compartilhar, depois em '
        'Adicionar à Tela de Início, e abra o app por lá.',
        style: TextStyle(fontSize: 16, height: 1.4),
      ),
    ],
    PushSupport.blocked => [
      Text(
        _isAndroidApp
            ? 'As notificações do Alexandria estão bloqueadas neste aparelho.'
            : 'As notificações estão bloqueadas neste navegador. Libere nas '
                  'configurações do site, ao lado do endereço, e volte aqui.',
        style: const TextStyle(fontSize: 16, height: 1.4),
      ),
      if (_isAndroidApp) ...[
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            onPressed: _service.openSettings,
            child: const Text('Abrir configurações'),
          ),
        ),
      ],
    ],
    PushSupport.canAsk || PushSupport.allowed => [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Receber neste aparelho'),
        value: _on,
        onChanged: _busy ? null : _toggle,
      ),
    ],
  };

  bool get _isAndroidApp => _service.isNative;

  List<Widget> _topics() => [
    const SizedBox(height: 20),
    Text('O que avisar', style: Theme.of(context).textTheme.titleLarge),
    const SizedBox(height: 6),
    const Text(
      'As respostas aos seus pedidos e envios sempre chegam. Estas escolhas '
      'valem para todos os seus aparelhos.',
      style: _muted14,
    ),
    const SizedBox(height: 6),
    if (_failed)
      MessageState.error(onRetry: _loadTopics)
    else if (_muted case final muted?)
      for (final t in PushTopic.values)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(t.label),
          subtitle: Text(t.detail, style: _muted14),
          value: !muted.contains(t),
          onChanged: (v) => _toggleTopic(t, v),
        ),
  ];
}
