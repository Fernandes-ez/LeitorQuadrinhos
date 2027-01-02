import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/android_download.dart';
import '../../../shared/widgets/club_emblem.dart';
import 'forgot_password_sheet.dart';

/// Entrada do clube: marca e campos no meio, cadastro no rodapé da tela.
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _nomeController = TextEditingController();
  final _mensagemController = TextEditingController();

  /// Mostra o pedido de cadastro no lugar do login. A página de divulgação
  /// abre o site já aqui, com `?cadastro` no endereço.
  bool _cadastro = Uri.base.queryParameters.containsKey('cadastro');
  bool _loading = false;
  bool _obscurePassword = true;
  String? _errorMessage;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _nomeController.dispose();
    _mensagemController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    if (!AppConfig.hasSupabaseConfig) {
      setState(() {
        _errorMessage = 'Supabase não configurado. Passe SUPABASE_URL e SUPABASE_ANON_KEY via --dart-define.';
      });
      return;
    }

    setState(() {
      _loading = true;
      _errorMessage = null;
    });

    final client = Supabase.instance.client;
    final cadastro = _cadastro;
    try {
      if (cadastro) {
        await client.functions.invoke(
          'signup-request',
          body: {
            'nome': _nomeController.text.trim(),
            'email': _emailController.text.trim(),
            'password': _passwordController.text,
            'mensagem': _mensagemController.text.trim(),
          },
        );
        // O pedido já existe: se a entrada falhar, resta o login normal.
        if (mounted) setState(() => _cadastro = false);
      }
      await client.auth.signInWithPassword(
        email: _emailController.text.trim(),
        password: _passwordController.text,
      );
    } on FunctionException catch (e) {
      final details = e.details;
      _showError(
        details is Map && details['error'] is String
            ? details['error'] as String
            : 'Não foi possível enviar a solicitação. Tente de novo.',
      );
    } on AuthException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError(
        cadastro && _cadastro
            ? 'Não foi possível enviar a solicitação. Tente de novo.'
            : 'Não foi possível entrar. Tente novamente.',
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showError(String message) {
    if (mounted) setState(() => _errorMessage = message);
  }

  void _toggleCadastro() {
    _formKey.currentState?.reset();
    setState(() {
      _cadastro = !_cadastro;
      _errorMessage = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: AppTheme.bgInk,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 820;
            final altura = constraints.maxHeight;
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: altura),
                child: wide
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const _Marca(size: 280, fontSize: 64),
                          const SizedBox(width: 120),
                          SizedBox(
                            width: 380,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 48),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _buildForm(theme),
                                  const SizedBox(height: 32),
                                  _rodape(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      )
                    : _buildPhone(theme, altura),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildPhone(ThemeData theme, double altura) => Center(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 440, minHeight: altura),
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, 24, 24, 16 + _seloNetlify),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // Vazio de cima: centraliza o bloco e empurra o cadastro para o pé.
            const SizedBox.shrink(),
            Column(
              children: [
                if (!_cadastro) ...[
                  _Marca(size: altura < 620 ? 88 : 128, fontSize: 44),
                  SizedBox(height: altura < 620 ? 24 : 40),
                ],
                _buildForm(theme),
              ],
            ),
            Padding(padding: const EdgeInsets.only(top: 24), child: _rodape()),
          ],
        ),
      ),
    ),
  );

  Widget _rodape() => Column(
    children: [
      _trocar(),
      if (!_cadastro && AndroidDownloadButton.available) ...[
        const SizedBox(height: 8),
        const AndroidDownloadButton(),
      ],
    ],
  );

  Widget _trocar() => SizedBox(
    width: double.infinity,
    height: 48,
    child: OutlinedButton(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppTheme.textPrimary,
        side: BorderSide(color: AppTheme.textMuted.withValues(alpha: 0.45)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(
          fontFamily: 'Barlow',
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
      onPressed: _loading ? null : _toggleCadastro,
      child: Text(_cadastro ? 'Já tenho conta' : 'Pedir para entrar no clube'),
    ),
  );

  Widget _buildForm(ThemeData theme) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_cadastro) ...[
            Text('Peça para entrar', style: theme.textTheme.headlineMedium),
            const SizedBox(height: 6),
            const Text(
              'O administrador lê cada pedido e libera o acesso.',
              style: TextStyle(
                fontSize: 16,
                height: 1.4,
                color: AppTheme.textMuted,
              ),
            ),
            const SizedBox(height: 24),
          ],
          if (_cadastro) ...[
            TextFormField(
              controller: _nomeController,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.name],
              maxLength: 60,
              decoration: const InputDecoration(
                labelText: 'Nome',
                hintText: 'Como o clube vai ver você',
                counterText: '',
              ),
              validator: (value) =>
                  (value?.trim().length ?? 0) < 2 ? 'Informe seu nome.' : null,
            ),
            const SizedBox(height: 12),
          ],
          TextFormField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(labelText: 'E-mail'),
            validator: (value) {
              if (value == null || !value.contains('@')) {
                return 'Informe um e-mail válido.';
              }
              return null;
            },
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _passwordController,
            obscureText: _obscurePassword,
            textInputAction: _cadastro
                ? TextInputAction.next
                : TextInputAction.done,
            onFieldSubmitted: _cadastro ? null : (_) => _submit(),
            autofillHints: [
              _cadastro ? AutofillHints.newPassword : AutofillHints.password,
            ],
            decoration: InputDecoration(
              labelText: 'Senha',
              hintText: _cadastro ? 'Pelo menos 6 caracteres' : null,
              suffixIcon: IconButton(
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 20,
                  color: AppTheme.textMuted,
                ),
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
              ),
            ),
            validator: (value) {
              if (value == null || value.isEmpty) {
                return 'Informe sua senha.';
              }
              if (_cadastro && (value.length < 6 || value.length > 72)) {
                return 'Use de 6 a 72 caracteres.';
              }
              return null;
            },
          ),
          if (_cadastro) ...[
            const SizedBox(height: 12),
            TextFormField(
              controller: _mensagemController,
              textCapitalization: TextCapitalization.sentences,
              maxLength: 280,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Mensagem (opcional)',
                alignLabelWithHint: true,
                hintText: 'Diga ao administrador quem indicou você',
              ),
            ),
          ],
          if (_errorMessage != null) ...[
            const SizedBox(height: 14),
            Text(
              _errorMessage!,
              style: TextStyle(color: theme.colorScheme.error, fontSize: 15),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            height: 50,
            child: FilledButton(
              onPressed: _loading ? null : _submit,
              child: _loading
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      _cadastro ? 'Enviar solicitação' : 'Entrar',
                      style: const TextStyle(fontSize: 17),
                    ),
            ),
          ),
          if (!_cadastro) ...[
            const SizedBox(height: 4),
            TextButton(
              onPressed: _loading
                  ? null
                  : () => showForgotPasswordSheet(
                      context,
                      email: _emailController.text.trim(),
                    ),
              child: const Text('Esqueci minha senha'),
            ),
          ],
        ],
      ),
    );
  }
}

/// O selo "Powered by Netlify" flutua sobre o pé da tela nesse endereço.
final double _seloNetlify = Uri.base.host.endsWith('.netlify.app') ? 56 : 0;

class _Marca extends StatelessWidget {
  const _Marca({required this.size, required this.fontSize});

  final double size;
  final double fontSize;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      ClubEmblem(size: size),
      SizedBox(height: size * 0.1),
      Text(
        'Visite Alexandria',
        style: Theme.of(context).textTheme.headlineLarge
            ?.copyWith(fontSize: fontSize, height: 1),
      ),
    ],
  );
}
