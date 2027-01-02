import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/club_emblem.dart';

/// Aberta pelo link que o administrador envia: a pessoa escolhe a senha nova.
///
/// Usa uma conexão só dela, e por isso não mexe em quem já está no navegador
/// nem gasta uma vaga no limite de aparelhos.
class NewPasswordPage extends StatefulWidget {
  const NewPasswordPage({
    super.key,
    required this.code,
    required this.onDone,
    @visibleForTesting this.client,
  });

  final String code;
  final VoidCallback onDone;
  final SupabaseClient? client;

  @override
  State<NewPasswordPage> createState() => _NewPasswordPageState();
}

class _NewPasswordPageState extends State<NewPasswordPage> {
  late final _client =
      widget.client ??
      SupabaseClient(
        AppConfig.supabaseUrl,
        AppConfig.supabaseAnonKey,
        authOptions: const AuthClientOptions(
          autoRefreshToken: false,
          authFlowType: AuthFlowType.implicit,
        ),
      );
  final _formKey = GlobalKey<FormState>();
  final _senha = TextEditingController();
  bool _obscure = true;
  bool _saving = false;
  bool _done = false;
  String? _error;

  @override
  void dispose() {
    _senha.dispose();
    _client.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final auth = _client.auth;
    try {
      // O código vale uma vez: se só a senha for recusada, a sessão aberta por
      // ele serve para tentar outra.
      if (auth.currentSession == null) {
        await auth.verifyOTP(tokenHash: widget.code, type: OtpType.recovery);
      }
      await auth.updateUser(UserAttributes(password: _senha.text));
      // Quem tinha entrado com a senha antiga precisa entrar de novo.
      await auth.signOut(scope: SignOutScope.global).catchError((_) {});
      if (mounted) setState(() => _done = true);
    } on AuthRetryableFetchException {
      _fail('Não deu para salvar. Confira a internet e tente de novo.');
    } on AuthException catch (e) {
      _fail(switch (e.code) {
        'same_password' =>
          'Essa já é a sua senha. Escolha outra ou entre '
              'com ela.',
        'weak_password' => 'Escolha uma senha mais forte.',
        _ when auth.currentSession == null =>
          'Este link já foi usado ou venceu. Peça outro ao administrador.',
        _ => 'Não deu para salvar a senha. Tente de novo.',
      });
    } catch (_) {
      _fail('Não deu para salvar. Confira a internet e tente de novo.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _fail(String message) {
    if (mounted) setState(() => _error = message);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const corpo = TextStyle(
      fontSize: 16,
      height: 1.4,
      color: AppTheme.textMuted,
    );
    final entrar = TextButton(
      onPressed: widget.onDone,
      child: const Text('Ir para a entrada'),
    );
    return Scaffold(
      backgroundColor: AppTheme.bgInk,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                const Center(child: ClubEmblem(size: 96)),
                const SizedBox(height: 32),
                Text(
                  _done ? 'Senha trocada' : 'Escolha sua senha nova',
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 6),
                if (_done) ...[
                  const Text(
                    'Agora entre com ela no aplicativo ou aqui no site.',
                    style: corpo,
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    height: 50,
                    child: FilledButton(
                      onPressed: widget.onDone,
                      child: const Text('Entrar'),
                    ),
                  ),
                ] else ...[
                  const Text('Use pelo menos 6 caracteres.', style: corpo),
                  const SizedBox(height: 24),
                  Form(
                    key: _formKey,
                    child: TextFormField(
                      controller: _senha,
                      obscureText: _obscure,
                      autofillHints: const [AutofillHints.newPassword],
                      onFieldSubmitted: (_) => _save(),
                      decoration: InputDecoration(
                        labelText: 'Senha nova',
                        suffixIcon: IconButton(
                          tooltip: _obscure
                              ? 'Mostrar a senha'
                              : 'Esconder a senha',
                          icon: Icon(
                            _obscure
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 20,
                            color: AppTheme.textMuted,
                          ),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                      ),
                      validator: (v) {
                        final n = v?.length ?? 0;
                        return n < 6 || n > 72
                            ? 'Use de 6 a 72 caracteres.'
                            : null;
                      },
                    ),
                  ),
                  if (_error case final erro?) ...[
                    const SizedBox(height: 14),
                    Text(
                      erro,
                      style: TextStyle(
                        color: theme.colorScheme.error,
                        fontSize: 15,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 50,
                    child: FilledButton(
                      onPressed: _saving ? null : _save,
                      child: Text(_saving ? 'Salvando…' : 'Salvar a senha'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  entrar,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
