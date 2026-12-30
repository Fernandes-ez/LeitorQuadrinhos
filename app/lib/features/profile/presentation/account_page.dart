import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/features_onboarding_sheet.dart';
import '../../auth/data/device_service.dart';
import '../../home/presentation/inicio_page.dart' show secondaryButtonStyle;
import '../../notifications/data/push_service.dart';
import '../../notifications/presentation/push_settings.dart';

/// Acesso, aparelhos e a versão do app.
class AccountPage extends StatefulWidget {
  const AccountPage({super.key, required this.perfil});

  final PerfilUsuario perfil;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  String? _deviceId;
  String _version = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final (aparelho, info) = await (
        DeviceService().getCurrentDevice(),
        PackageInfo.fromPlatform(),
      ).wait;
      if (!mounted) return;
      setState(() {
        _deviceId = aparelho.id;
        _version = info.version;
      });
    } catch (_) {
      // Só complementa a lista de aparelhos.
    }
  }

  Future<void> _signOut() async {
    final ok = await confirmAction(
      context,
      title: 'Sair da conta?',
      message: 'Para voltar a ler neste aparelho, você precisa entrar de novo.',
      confirmLabel: 'Sair',
    );
    if (!ok || !mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    await PushService.instance.forgetDevice();
    await Supabase.instance.client.auth.signOut();
  }

  static const _muted = TextStyle(
    fontSize: 14,
    height: 1.4,
    color: AppTheme.textMuted,
  );

  @override
  Widget build(BuildContext context) {
    final titulo = Theme.of(context).textTheme.titleLarge;
    final aparelhos = widget.perfil.aparelhos;
    return Scaffold(
      appBar: AppBar(title: const Text('Conta')),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                Text('Acesso', style: titulo),
                const SizedBox(height: 6),
                const Text('E-mail', style: _muted),
                Text(
                  Supabase.instance.client.auth.currentUser?.email ?? '',
                  style: const TextStyle(fontSize: 16),
                ),
                const SizedBox(height: 28),
                Text('Aparelhos', style: titulo),
                const SizedBox(height: 6),
                Text(
                  widget.perfil.hasUnlimitedDevices
                      ? 'Você pode entrar em quantos aparelhos quiser.'
                      : 'Você usa ${aparelhos.length} de '
                            '${widget.perfil.limiteAparelhos} aparelhos. Para '
                            'liberar um lugar, fale com a administração do clube.',
                  style: _muted,
                ),
                const SizedBox(height: 6),
                for (final a in aparelhos) _device(a),
                const SizedBox(height: 22),
                Text('O app', style: titulo),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  minTileHeight: 56,
                  title: const Text('Notificações'),
                  trailing: const Icon(
                    Icons.chevron_right_rounded,
                    color: AppTheme.textMuted,
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PushSettingsPage(),
                    ),
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  minTileHeight: 56,
                  title: const Text('Ver o que o app faz'),
                  trailing: Text(_version, style: _muted),
                  onTap: () =>
                      showFeaturesOnboardingIfNeeded(context, force: true),
                ),
                const SizedBox(height: 22),
                OutlinedButton.icon(
                  onPressed: _signOut,
                  style: secondaryButtonStyle,
                  icon: const Icon(Icons.logout_rounded, size: 20),
                  label: const Text('Sair da conta'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _device(Map<String, dynamic> a) {
    final web = '${a['id']}'.startsWith('web_');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      minTileHeight: 60,
      leading: Icon(web ? Icons.language_rounded : Icons.smartphone_rounded),
      title: Text((a['nome'] as String?) ?? 'Aparelho'),
      subtitle: a['id'] == _deviceId
          ? const Text('Este aparelho', style: _muted)
          : null,
    );
  }
}
