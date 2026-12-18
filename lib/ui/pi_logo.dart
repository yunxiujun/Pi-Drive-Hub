/// PI 网盘精致几何徽标：深蓝圆角底 + 简洁云形与 π 符号，适配浅/深主题与任意尺寸。
library;

import 'package:flutter/material.dart';

import 'theme/app_theme.dart';

class PiLogo extends StatelessWidget {
  final double size;

  const PiLogo({super.key, this.size = 40});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = size * 0.26;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xFF3E78EE), Color(0xFF1E48A8)]
              : const [Color(0xFF2C66DE), Color(0xFF1A47A6)],
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF2157BC).withValues(alpha: isDark ? 0.35 : 0.22),
            blurRadius: size * 0.25,
            offset: Offset(0, size * 0.08),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(
            Icons.cloud_rounded,
            size: size * 0.68,
            color: Colors.white.withValues(alpha: 0.22),
          ),
          Text(
            'π',
            style: TextStyle(
              fontFamily: AppFonts.uiFamily,
              fontFamilyFallback: AppFonts.uiFallback,
              fontSize: size * 0.52,
              fontWeight: FontWeight.w700,
              color: Colors.white,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}
