/// 精致桌面端共用组件库：按压缩放按钮、玻璃悬浮操作栏、语义状态胶囊、
/// 统一线框文件图标、分组容器、空态与错误恢复页。
library;

import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/models/cloud_file.dart';
import '../theme/app_theme.dart';

/// 轻量按压缩放 + 悬停柔和底色反馈按钮（遵循动作表：按下 80ms 缩至 0.975，释放 150ms 归位）。
class PressScaleButton extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final String? tooltip;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final Color? backgroundColor;
  final Color? hoverColor;
  final BorderSide? borderSide;
  final bool reduceMotion;

  const PressScaleButton({
    super.key,
    required this.child,
    required this.onTap,
    this.tooltip,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    this.borderRadius = 9,
    this.backgroundColor,
    this.hoverColor,
    this.borderSide,
    this.reduceMotion = false,
  });

  @override
  State<PressScaleButton> createState() => _PressScaleButtonState();
}

class _PressScaleButtonState extends State<PressScaleButton> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final enabled = widget.onTap != null;
    final reduced = AppMotion.reduced(context, appReduceMotion: widget.reduceMotion);

    final bg = !enabled
        ? Colors.transparent
        : (_hovered || _pressed)
            ? (widget.hoverColor ?? p.sidebarHover)
            : (widget.backgroundColor ?? Colors.transparent);

    final core = FocusableActionDetector(
      enabled: enabled,
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: (!reduced && _pressed && enabled) ? 0.975 : 1.0,
          duration: reduced
              ? Duration.zero
              : (_pressed ? AppMotion.press : AppMotion.release),
          curve: AppMotion.easeOut,
          child: AnimatedContainer(
            duration: reduced ? Duration.zero : AppMotion.hover,
            curve: AppMotion.easeOut,
            padding: widget.padding,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(widget.borderRadius),
              border: _focused
                  ? Border.all(color: p.accent, width: 1.8)
                  : (widget.borderSide != null
                      ? Border.fromBorderSide(widget.borderSide!)
                      : null),
            ),
            child: Opacity(
              opacity: enabled ? 1.0 : 0.45,
              child: widget.child,
            ),
          ),
        ),
      ),
    );

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      return Tooltip(message: widget.tooltip!, child: core);
    }
    return core;
  }
}

/// 玻璃质感悬浮工具条（仅用于下方有列表滚动经过的批量操作场景）：
/// 背后局部模糊 + 半透明着色 + 顶沿 1px 高光 + 双层接触/扩散阴影。
class GlassFloatBar extends StatelessWidget {
  final Widget child;
  final bool reduceMotion;

  const GlassFloatBar({
    super.key,
    required this.child,
    this.reduceMotion = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final lowEffect = AppMotion.reduced(context, appReduceMotion: reduceMotion);

    final inner = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: lowEffect ? p.surface : p.glass,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.edge),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.08, 1.0],
          colors: [
            p.glint,
            lowEffect ? p.surface : p.glass,
            lowEffect ? p.surface : p.glass,
          ],
        ),
      ),
      child: child,
    );

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: p.shadowNear,
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
          BoxShadow(
            color: p.shadowFar,
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: lowEffect
            ? inner
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: inner,
              ),
      ),
    );
  }
}

/// 语义状态胶囊（保证文字对比度与一致圆角）。
class StatusPill extends StatelessWidget {
  final String label;
  final Color foreground;
  final Color background;
  final IconData? icon;
  final bool showDot;

  const StatusPill({
    super.key,
    required this.label,
    required this.foreground,
    required this.background,
    this.icon,
    this.showDot = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: foreground,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
          ] else if (icon != null) ...[
            Icon(icon, size: 13, color: foreground),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: foreground,
              fontFeatures: AppFonts.tabular,
            ),
          ),
        ],
      ),
    );
  }
}

/// 克制的分组表面容器（细 1px 描边，内置 Material 画布以完整支持 ListTile/InkWell 水波纹与悬停）。
class SectionCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;

  const SectionCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Material(
      color: color ?? p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: p.edge),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: child,
      ),
    );
  }
}

/// 统一视觉重量的文件类型图标（按扩展名区分颜色与符号）。
class FileTypeIcon extends StatelessWidget {
  final CloudFile file;
  final double size;

  const FileTypeIcon({super.key, required this.file, this.size = 24});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (file.isDir) {
      return _badge(
        Icons.folder_rounded,
        isDark ? const Color(0xFFF5C451) : const Color(0xFFD98A00),
        isDark ? const Color(0xFF2F2818) : const Color(0xFFFFF5DB),
      );
    }

    final ext = _extOf(file.name);
    if (const {'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'svg', 'heic'}
        .contains(ext)) {
      return _badge(
        Icons.image_outlined,
        isDark ? const Color(0xFF4CD4A9) : const Color(0xFF0E8068),
        isDark ? const Color(0xFF173129) : const Color(0xFFE7F7F3),
      );
    }
    if (const {'mp4', 'mkv', 'mov', 'avi', 'wmv', 'flv', 'webm'}
        .contains(ext)) {
      return _badge(
        Icons.movie_outlined,
        isDark ? const Color(0xFFB596FF) : const Color(0xFF6B46C1),
        isDark ? const Color(0xFF28203D) : const Color(0xFFF3EEFF),
      );
    }
    if (const {'mp3', 'flac', 'wav', 'aac', 'm4a', 'ogg'}.contains(ext)) {
      return _badge(
        Icons.audiotrack_rounded,
        isDark ? const Color(0xFF7CB2FF) : const Color(0xFF2563EB),
        isDark ? const Color(0xFF1A2842) : const Color(0xFFEDF4FF),
      );
    }
    if (const {'zip', 'rar', '7z', 'tar', 'gz', 'bz2', 'xz', 'iso'}
        .contains(ext)) {
      return _badge(
        Icons.folder_zip_outlined,
        isDark ? const Color(0xFFEFA964) : const Color(0xFFB45309),
        isDark ? const Color(0xFF332417) : const Color(0xFFFEF3E7),
      );
    }
    if (ext == 'pdf') {
      return _badge(
        Icons.picture_as_pdf_outlined,
        isDark ? const Color(0xFFF27986) : const Color(0xFFC32C3C),
        isDark ? const Color(0xFF381D22) : const Color(0xFFFDECEF),
      );
    }
    if (const {'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt', 'md', 'csv'}
        .contains(ext)) {
      return _badge(
        Icons.description_outlined,
        isDark ? const Color(0xFF82B1FF) : const Color(0xFF1D56B8),
        isDark ? const Color(0xFF1C2942) : const Color(0xFFEEF4FF),
      );
    }
    if (const {
      'dart',
      'py',
      'js',
      'ts',
      'json',
      'yaml',
      'yml',
      'html',
      'css',
      'cpp',
      'h',
      'ps1',
      'sh'
    }.contains(ext)) {
      return _badge(
        Icons.code_rounded,
        isDark ? const Color(0xFF7CD4E8) : const Color(0xFF0E7490),
        isDark ? const Color(0xFF172C33) : const Color(0xFFEAF7FA),
      );
    }
    if (const {'exe', 'msi', 'dmg', 'apk'}.contains(ext)) {
      return _badge(
        Icons.apps_rounded,
        isDark ? const Color(0xFFA7B3C6) : const Color(0xFF475569),
        isDark ? const Color(0xFF242A33) : const Color(0xFFF1F5F9),
      );
    }
    return _badge(
      Icons.insert_drive_file_outlined,
      isDark ? const Color(0xFF9CA6B6) : const Color(0xFF5A6577),
      isDark ? const Color(0xFF232830) : const Color(0xFFF2F4F7),
    );
  }

  Widget _badge(IconData icon, Color fg, Color bg) {
    final boxSize = size + 10;
    return Container(
      width: boxSize,
      height: boxSize,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(size >= 36 ? 12 : 8),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: size * 0.82, color: fg),
    );
  }

  static String _extOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot >= name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }
}

/// 清晰的空状态视图：解释现状 + 给出明确下一步操作。
class EmptyStateView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? description;
  final List<Widget> actions;

  const EmptyStateView({
    super.key,
    required this.icon,
    required this.title,
    this.description,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: p.surfaceSubtle,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.edge),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 24, color: p.muted),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: p.ink,
                ),
              ),
              if (description != null) ...[
                const SizedBox(height: 6),
                Text(
                  description!,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: p.muted, height: 1.5),
                ),
              ],
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: actions,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 明确的错误状态与重试入口视图。
class ErrorRetryView extends StatelessWidget {
  final String title;
  final String detail;
  final VoidCallback onRetry;
  final Widget? secondaryAction;

  const ErrorRetryView({
    super.key,
    required this.title,
    required this.detail,
    required this.onRetry,
    this.secondaryAction,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SectionCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: p.dangerBg,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    alignment: Alignment.center,
                    child: Icon(Icons.error_outline_rounded,
                        size: 19, color: p.danger),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SelectableText(
                detail,
                style: TextStyle(fontSize: 13, color: p.muted, height: 1.5),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (secondaryAction != null) ...[
                    secondaryAction!,
                    const SizedBox(width: 8),
                  ],
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: const Text('重试'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
