import 'package:flutter/material.dart';
import 'colors.dart';

class GBPrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;
  final IconData? icon;
  final Color? backgroundColor;

  const GBPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.icon,
    this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      onPressed: isLoading ? null : onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: backgroundColor,
        foregroundColor: backgroundColor != null ? Colors.white : null,
        minimumSize: const Size.fromHeight(48),
      ),
      child: isLoading
          ? const SizedBox(
              height: 20,
              width: 20,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 20),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
    );
  }
}

class GBOutlinedButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  const GBOutlinedButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: isDark ? GBColors.primaryLight : GBColors.primary,
        side: BorderSide(
          color: isDark ? GBColors.primaryLight : GBColors.primary,
          width: 1.5,
        ),
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 20),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class GBAddToCartButton extends StatelessWidget {
  final int quantity;
  final VoidCallback onAdd;
  final VoidCallback onIncrement;
  final VoidCallback onDecrement;
  final String addLabel;
  final bool showPlusIcon;
  final bool outlined;
  final bool expandFullWidth;
  final double? height;

  const GBAddToCartButton({
    super.key,
    required this.quantity,
    required this.onAdd,
    required this.onIncrement,
    required this.onDecrement,
    this.addLabel = 'ADD',
    this.showPlusIcon = true,
    this.outlined = false,
    this.expandFullWidth = false,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    if (quantity == 0) {
      return InkWell(
        onTap: onAdd,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: height,
          width: expandFullWidth ? double.infinity : null,
          padding: EdgeInsets.symmetric(
            horizontal: expandFullWidth ? 12 : 16,
            vertical: height != null ? 0 : 8,
          ),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: outlined ? Colors.white : GBColors.primary.withOpacity(0.1),
            borderRadius: BorderRadius.circular(expandFullWidth ? 10 : 8),
            border: Border.all(color: GBColors.primary, width: 1.5),
          ),
          child: Row(
            mainAxisSize: expandFullWidth ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    addLabel,
                    maxLines: 1,
                    style: const TextStyle(
                      color: GBColors.primary,
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
              if (showPlusIcon) ...[
                const SizedBox(width: 4),
                const Icon(Icons.add, size: 16, color: GBColors.primary),
              ],
            ],
          ),
        ),
      );
    }

    return Container(
      height: height,
      width: expandFullWidth ? double.infinity : null,
      decoration: BoxDecoration(
        color: GBColors.primary,
        borderRadius: BorderRadius.circular(expandFullWidth ? 10 : 8),
      ),
      child: Row(
        mainAxisSize: expandFullWidth ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: expandFullWidth ? MainAxisAlignment.spaceEvenly : MainAxisAlignment.center,
        children: [
          InkWell(
            onTap: onDecrement,
            borderRadius: const BorderRadius.horizontal(left: Radius.circular(8)),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 7, vertical: 5),
              child: Icon(Icons.remove, size: 15, color: Colors.white),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: Text(
              '$quantity',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 13,
              ),
            ),
          ),
          InkWell(
            onTap: onIncrement,
            borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 7, vertical: 5),
              child: Icon(Icons.add, size: 15, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

class GBVoiceMicButton extends StatelessWidget {
  final bool isListening;
  final VoidCallback onTap;
  final double size;
  final EdgeInsetsGeometry padding;

  const GBVoiceMicButton({
    super.key,
    required this.isListening,
    required this.onTap,
    this.size = 20,
    this.padding = const EdgeInsets.all(6),
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        padding: padding,
        decoration: BoxDecoration(
          color: isListening ? GBColors.error : GBColors.primary,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: (isListening ? GBColors.error : GBColors.primary).withOpacity(0.35),
              blurRadius: isListening ? 8 : 4,
              spreadRadius: isListening ? 2 : 0,
            ),
          ],
        ),
        child: Icon(
          isListening ? Icons.mic : Icons.mic_none,
          color: Colors.white,
          size: size,
        ),
      ),
    );
  }
}
