import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('com.ezftech.leitor_quadrinhos/reader');

/// Indica se a rede atual não cobra por uso (Wi-Fi comum, cabo).
///
/// Na Web não há como saber, então responde que sim. Em caso de dúvida no
/// celular, responde que não, para não gastar o pacote de dados.
Future<bool> isUnmeteredNetwork() async {
  if (kIsWeb) return true;
  try {
    return await _channel.invokeMethod<bool>('isUnmeteredNetwork') ?? false;
  } catch (_) {
    return false;
  }
}
