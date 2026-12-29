import 'package:flutter/material.dart';

/// Logo oficial do Alexandria Comics.
class ClubEmblem extends StatelessWidget {
  const ClubEmblem({super.key, this.size = 48});

  final double size;

  @override
  Widget build(BuildContext context) {
    // A arte tem uma margem larga em volta do arco: o corte a deixa de fora.
    return SizedBox.square(
      dimension: size,
      child: ClipRect(
        child: Transform.scale(
          scale: 1.45,
          child: Image.asset('assets/icon/alexandria_logo.png'),
        ),
      ),
    );
  }
}
