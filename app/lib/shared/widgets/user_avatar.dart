import 'package:flutter/material.dart';

/// Avatar de membro com foto (Storage) ou inicial do nome como fallback.
class UserAvatar extends StatelessWidget {
  const UserAvatar({
    super.key,
    required this.name,
    this.avatarUrl,
    this.radius = 20,
  });

  final String name;
  final String? avatarUrl;
  final double radius;

  static const _colors = [
    Color(0xFF2F4B7C),
    Color(0xFF5B3A78),
    Color(0xFF1F5E55),
    Color(0xFF74431F),
    Color(0xFF474E63),
  ];

  /// A mesma pessoa tem sempre a mesma cor.
  Color get _color =>
      _colors[name.trim().codeUnits.fold(0, (a, b) => a + b) % _colors.length];

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : 'M';
    final url = avatarUrl?.trim() ?? '';

    if (url.isEmpty) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: _color,
        child: Text(
          initial,
          style: TextStyle(
            fontSize: radius * 0.78,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
      );
    }

    return CircleAvatar(
      radius: radius,
      backgroundColor: _color,
      child: ClipOval(
        child: Image.network(
          url,
          width: radius * 2,
          height: radius * 2,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => Center(
            child: Text(
              initial,
              style: TextStyle(
                fontSize: radius * 0.78,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
