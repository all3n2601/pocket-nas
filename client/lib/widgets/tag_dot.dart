import 'package:flutter/material.dart';

const tagColorNames = ['cobalt', 'sky', 'violet', 'emerald', 'rose', 'amber', 'slate'];

const _tagColors = <String, Color>{
  'cobalt': Color(0xFF2563EB),
  'sky': Color(0xFF0EA5E9),
  'violet': Color(0xFF8B5CF6),
  'emerald': Color(0xFF10B981),
  'rose': Color(0xFFE11D48),
  'amber': Color(0xFFD97706),
  'slate': Color(0xFF64748B),
};

Color tagColor(String name) => _tagColors[name.toLowerCase()] ?? _tagColors['cobalt']!;

class TagDot extends StatelessWidget {
  const TagDot({super.key, required this.color, this.size = 10});

  final String color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: tagColor(color), shape: BoxShape.circle),
    );
  }
}
