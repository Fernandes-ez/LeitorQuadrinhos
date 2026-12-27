import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Campo de escrever e enviar, fixo na base da tela.
class MessageField extends StatelessWidget {
  const MessageField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onSend,
    this.focusNode,
    this.sending = false,
    this.leading,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hint;
  final bool sending;
  final VoidCallback onSend;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(24));
    const border = OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: Color(0xFF6B7390)),
    );
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: AppTheme.bgInk,
        border: Border(top: BorderSide(color: AppTheme.borderHairline)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(leading == null ? 16 : 4, 10, 12, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              ?leading,
              Expanded(
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  minLines: 1,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => onSend(),
                  decoration: InputDecoration(
                    hintText: hint,
                    fillColor: AppTheme.surfaceElevated,
                    enabledBorder: border,
                    border: border,
                    focusedBorder: border.copyWith(
                      borderSide: const BorderSide(
                        color: AppTheme.textPrimary,
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'Enviar',
                onPressed: sending ? null : onSend,
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.send_rounded, size: 20),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
