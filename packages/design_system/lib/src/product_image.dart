import 'package:flutter/material.dart';
import 'colors.dart';

/// Shared verified product image renderer used identically across Customer & Vendor apps.
/// Displays a neutral surface placeholder when an image URL is empty, invalid, or fails to load,
/// never substituting unrelated product pictures.
class GBProductImage extends StatelessWidget {
  static String? mediaBaseHost;

  final String? imageUrl;
  final double? width;
  final double? height;
  final double borderRadius;
  final BoxFit fit;
  final bool showMissingLabel;
  final IconData fallbackIcon;
  final Color? backgroundColor;

  const GBProductImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.borderRadius = 10,
    this.fit = BoxFit.contain,
    this.showMissingLabel = false,
    this.fallbackIcon = Icons.inventory_2_outlined,
    this.backgroundColor,
  });

  static String resolveUrl(String? rawUrl) {
    final trimmed = (rawUrl ?? '').trim();
    if (trimmed.isEmpty) return '';
    final upper = trimmed.toUpperCase();
    if (upper == 'MISSING' || upper == 'NONE' || upper == 'NULL') return '';
    if (trimmed.startsWith('assets/')) {
      return trimmed;
    }
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('/')) {
      final host = (mediaBaseHost ?? '').trim().isNotEmpty
          ? mediaBaseHost!.trim()
          : 'https://gaonbazaar-village.onrender.com';
      return '${host.replaceAll(RegExp(r'/$'), '')}$trimmed';
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final resolved = resolveUrl(imageUrl);
    final bg = backgroundColor ?? (isDark ? GBColors.surfaceDark : Colors.white);

    Widget buildPlaceholder() {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: isDark ? GBColors.surfaceDark : const Color(0xFFF3F4F6),
          borderRadius: BorderRadius.circular(borderRadius),
          border: Border.all(
            color: isDark ? GBColors.borderDark : const Color(0xFFE5E7EB),
          ),
        ),
        child: Center(
          child: Padding(
            padding: EdgeInsets.all((height != null && height! <= 48) ? 2 : 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  fallbackIcon,
                  size: (height != null && height! <= 48)
                      ? (height! * 0.52).clamp(14.0, 24.0)
                      : ((height != null && height! < 70) ? 24 : 36),
                  color: isDark ? GBColors.textMutedDark : const Color(0xFF9CA3AF),
                ),
                if (showMissingLabel && (height == null || height! >= 85)) ...[
                  const SizedBox(height: 4),
                  Text(
                    'No Image',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: isDark ? GBColors.textMutedDark : const Color(0xFF6B7280),
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    if (resolved.isEmpty) {
      return buildPlaceholder();
    }

    final int? memWidth = (width != null && width!.isFinite && width! > 0)
        ? (width! * 2.2).round().clamp(120, 900)
        : null;

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: resolved.startsWith('assets/')
            ? Image.asset(
                resolved,
                width: width,
                height: height,
                fit: fit,
                cacheWidth: memWidth,
                errorBuilder: (ctx, err, stack) => buildPlaceholder(),
              )
            : Image.network(
                resolved,
                width: width,
                height: height,
                fit: fit,
                cacheWidth: memWidth,
                loadingBuilder: (ctx, child, progress) {
                  if (progress == null) return child;
                  return Container(
                    width: width,
                    height: height,
                    color: isDark ? GBColors.surfaceDark : const Color(0xFFF8FAFC),
                    child: const Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: GBColors.primary),
                      ),
                    ),
                  );
                },
                errorBuilder: (ctx, err, stack) => buildPlaceholder(),
              ),
      ),
    );
  }
}
