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
        _errorMessage =
            'Supabase não configurado. Passe SUPABASE_URL e SUPABASE_ANON_KEY via --dart-define.';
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
      body: Stack(
        children: [
          const Positioned.fill(
            child: CustomPaint(painter: _ComicGutterBackgroundPainter()),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 820;
                return Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 32,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: isWide ? 880 : 420,
                      ),
                      child: isWide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  flex: 5,
                                  child: _EditorialPosterPanel(accent: accent),
                                ),
                                const SizedBox(width: 48),
                                Expanded(
                                  flex: 6,
                                  child: _buildLoginColumn(theme, accent),
                                ),
                              ],
                            )
                          : _buildLoginColumn(theme, accent),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoginColumn(ThemeData theme, Color accent) {
    final fieldDecoration = InputDecoration(
      filled: true,
      fillColor: const Color(0xFF111319),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppTheme.borderHairline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppTheme.borderHairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: accent, width: 1.5),
      ),
    );

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const ClubEmblem(size: 56),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ALEXANDRIA',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.2,
                        height: 1.0,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Text(
                          'COMICS',
                          style: TextStyle(
                            color: accent,
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 3.2,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(color: AppTheme.borderHairline),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            'CLUBE PRIVADO',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          const Divider(height: 1, color: AppTheme.borderHairline),
          const SizedBox(height: 24),
          if (_cadastro) ...[
            const _FieldLabel('NOME'),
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
              validator: (value) => (value?.trim().length ?? 0) < 2
                  ? 'Informe seu nome.'
                  : null,
            ),
            const SizedBox(height: 18),
          ],
          const _FieldLabel('E-MAIL'),
          TextFormField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.email],
            decoration: fieldDecoration.copyWith(
              hintText: 'nome@exemplo.com',
            ),
            validator: (value) {
              if (value == null || !value.contains('@')) {
                return 'Informe um e-mail válido.';
              }
              return null;
            },
          ),
          const SizedBox(height: 18),
          const _FieldLabel('SENHA'),
          TextFormField(
            controller: _passwordController,
            obscureText: _obscurePassword,
            textInputAction:
                _cadastro ? TextInputAction.next : TextInputAction.done,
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
            const _FieldLabel('MENSAGEM (OPCIONAL)'),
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
              style: TextStyle(color: theme.colorScheme.error, fontSize: 13),
            ),
          ],
          const SizedBox(height: 24),
          SizedBox(
            height: 48,
            child: FilledButton(
              onPressed: _loading ? null : _submit,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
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
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                      ),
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
          const SizedBox(height: 8),
          Text(
            _cadastro
                ? 'O acesso é liberado quando o administrador aceitar sua '
                    'solicitação.'
                : 'Acesso exclusivo para membros aceitos pelo administrador.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12,
              color: AppTheme.textMuted,
              height: 1.4,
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
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
            color: AppTheme.textMuted,
          ),
        ),
      );
}

class _EditorialPosterPanel extends StatelessWidget {
  const _EditorialPosterPanel({required this.accent});
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: const Color(0xFF101218),
        border: Border.all(color: AppTheme.borderHairline),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 4,
            color: accent,
          ),
          const SizedBox(height: 20),
          Text(
            'Sua biblioteca\nprivada de HQs\ne Mangás.',
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  height: 1.15,
                ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Leitura offline, progresso sincronizado e acervo organizado por editora, personagem e saga.',
            style: TextStyle(
              color: AppTheme.textMuted,
              fontSize: 13.5,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _ComicGutterBackgroundPainter extends CustomPainter {
  const _ComicGutterBackgroundPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF151822)
      ..strokeWidth = 1;

    const step = 72.0;
    for (double x = step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
