import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/config/app_config.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/presentation/auth_gate.dart';
import 'features/notifications/data/push_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (AppConfig.hasSupabaseConfig) {
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      anonKey: AppConfig.supabaseAnonKey,
    );
  }

  PushService.instance.start();
  runApp(const LeitorQuadrinhosApp());
}

class LeitorQuadrinhosApp extends StatefulWidget {
  const LeitorQuadrinhosApp({super.key});

  @override
  State<LeitorQuadrinhosApp> createState() => _LeitorQuadrinhosAppState();
}

class _LeitorQuadrinhosAppState extends State<LeitorQuadrinhosApp> {
  final ValueNotifier<Color> _accentColor =
      ValueNotifier<Color>(AppTheme.defaultAccent);

  @override
  void dispose() {
    _accentColor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Color>(
      valueListenable: _accentColor,
      builder: (context, accent, _) {
        return MaterialApp(
          title: 'Alexandria Comics',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.dark(accentColor: accent),
          // Permite arrastar páginas e listas com o mouse, como no toque.
          scrollBehavior: const MaterialScrollBehavior().copyWith(
            dragDevices: PointerDeviceKind.values.toSet(),
          ),
          home: AuthGate(
            onAccentColorChanged: (color) => _accentColor.value = color,
          ),
        );
      },
    );
  }
}
