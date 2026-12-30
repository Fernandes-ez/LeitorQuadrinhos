import 'dart:io';

import 'package:flutter/services.dart';

import 'push_platform.dart';

PushPlatform createPushPlatform() => _AndroidPush();

class _AndroidPush implements PushPlatform {
  static const _channel = MethodChannel('com.ezftech.leitor_quadrinhos/push');

  @override
  String get name => 'android';

  @override
  Future<PushSupport> support() async {
    if (!Platform.isAndroid) return PushSupport.unavailable;
    return switch (await _channel.invokeMethod<String>('support')) {
      'allowed' => PushSupport.allowed,
      'canAsk' => PushSupport.canAsk,
      'blocked' => PushSupport.blocked,
      _ => PushSupport.unavailable,
    };
  }

  @override
  Future<bool> askPermission() async =>
      await _channel.invokeMethod<bool>('askPermission') ?? false;

  @override
  Future<PushAddress> register(String serverKey) async {
    final r = await _channel
        .invokeMapMethod<String, String>('register', serverKey)
        .timeout(const Duration(seconds: 30));
    return (endpoint: r!['endpoint']!, p256dh: r['p256dh']!, auth: r['auth']!);
  }

  @override
  Future<void> unregister() => _channel.invokeMethod('unregister');

  @override
  Future<void> openSettings() => _channel.invokeMethod('openSettings');

  @override
  void listen(void Function(String destination) onOpen) {
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open') onOpen(call.arguments as String);
    });
    _channel
        .invokeMethod<String>('takeDestination')
        .then((d) => d == null ? null : onOpen(d))
        .ignore();
  }
}
