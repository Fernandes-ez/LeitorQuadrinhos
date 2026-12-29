import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/club_emblem.dart';

/// Tela de login com layout editorial de capa/colofão (sem card genérico centralizado).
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

  /// Mostra o pedido de cadastro no lugar do login.
  bool _cadastro = false;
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
    final accent = theme.colorScheme.primary;

    return Scaffold(
      backgroundColor: AppTheme.bgInk,
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 820) {
            return Row(
              children: [
                const Expanded(flex: 6, child: _Cover(wide: true)),
                Expanded(
                  flex: 5,
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(48),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 400),
                        child: _buildLoginColumn(theme, accent),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _Cover(),
                SafeArea(
                  top: false,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
                        child: _buildLoginColumn(theme, accent),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildLoginColumn(ThemeData theme, Color accent) {
    const fieldDecoration = InputDecoration();

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _cadastro ? 'Peça para entrar' : 'Entre no clube',
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: 6),
          Text(
            _cadastro
                ? 'O administrador lê cada pedido e libera o acesso.'
                : 'Só para quem já foi aceito pelo administrador.',
            style: const TextStyle(
              fontSize: 16,
              height: 1.4,
              color: AppTheme.textMuted,
            ),
          ),
          const SizedBox(height: 24),
          if (_cadastro) ...[
            const _FieldLabel('Nome'),
            TextFormField(
              controller: _nomeController,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.name],
              maxLength: 60,
              decoration: fieldDecoration.copyWith(
                hintText: 'Como o clube vai ver você',
                counterText: '',
              ),
              validator: (value) =>
                  (value?.trim().length ?? 0) < 2 ? 'Informe seu nome.' : null,
            ),
            const SizedBox(height: 18),
          ],
          const _FieldLabel('E-mail'),
          TextFormField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.email],
            decoration: fieldDecoration.copyWith(hintText: 'nome@exemplo.com'),
            validator: (value) {
              if (value == null || !value.contains('@')) {
                return 'Informe um e-mail válido.';
              }
              return null;
            },
          ),
          const SizedBox(height: 18),
          const _FieldLabel('Senha'),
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
            decoration: fieldDecoration.copyWith(
              hintText: _cadastro ? 'Pelo menos 6 caracteres' : '••••••••',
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
            const SizedBox(height: 18),
            const _FieldLabel('Mensagem (opcional)'),
            TextFormField(
              controller: _mensagemController,
              textCapitalization: TextCapitalization.sentences,
              maxLength: 280,
              minLines: 2,
              maxLines: 4,
              decoration: fieldDecoration.copyWith(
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
          const SizedBox(height: 24),
          SizedBox(
            height: 48,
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
          const SizedBox(height: 8),
          TextButton(
            onPressed: _loading ? null : _toggleCadastro,
            child: Text(
              _cadastro ? 'Já tenho conta' : 'Pedir para entrar no clube',
            ),
          ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    ),
  );
}

/// Capa do clube: o nome de lado a lado sobre o vermelho, como o título de uma
/// revista.
class _Cover extends StatelessWidget {
  const _Cover({this.wide = false});

  final bool wide;

  @override
  Widget build(BuildContext context) {
    final titulo = Text(
      'ALEXANDRIA',
      maxLines: 1,
      style: Theme.of(context).textTheme.headlineLarge
          ?.copyWith(fontSize: 100, height: 0.9, color: Colors.white),
    );
    return ColoredBox(
      color: AppTheme.defaultAccent,
      child: SafeArea(
        bottom: false,
        right: false,
        child: Padding(
          padding: EdgeInsets.all(wide ? 48 : 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: wide ? MainAxisSize.max : MainAxisSize.min,
            children: [
              FittedBox(child: titulo),
              if (wide) const Spacer() else const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Text(
                      'Quadrinhos e mangás de um clube de leitura, no '
                      'celular e no computador.',
                      style: TextStyle(
                        fontSize: wide ? 24 : 17,
                        height: 1.35,
                        fontWeight: FontWeight.w500,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 20),
                  ClubEmblem(size: wide ? 200 : 76),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
