import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_spacing.dart';

/// Labeled text input with validation. Labels stay visible above the value
/// (never placeholder-only) for accessibility.
class LifeTextField extends StatelessWidget {
  const LifeTextField({
    super.key,
    required this.label,
    this.controller,
    this.hint,
    this.validator,
    this.maxLines = 1,
    this.maxLength,
    this.textInputAction,
    this.autofocus = false,
    this.onChanged,
    this.keyboardType,
    this.obscureText = false,
    this.autofillHints,
    this.autocorrect = true,
    this.textCapitalization = TextCapitalization.sentences,
    this.onSubmitted,
    this.suffix,
    this.errorText,
  });

  final String label;
  final TextEditingController? controller;
  final String? hint;
  final FormFieldValidator<String>? validator;
  final int maxLines;
  final int? maxLength;
  final TextInputAction? textInputAction;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboardType;

  /// Passwords: hidden, no suggestions, no autocorrect, never multi-line.
  final bool obscureText;
  final Iterable<String>? autofillHints;
  final bool autocorrect;
  final TextCapitalization textCapitalization;
  final ValueChanged<String>? onSubmitted;
  final Widget? suffix;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      validator: validator,
      maxLines: obscureText ? 1 : maxLines,
      minLines: 1,
      obscureText: obscureText,
      enableSuggestions: !obscureText && autocorrect,
      autocorrect: !obscureText && autocorrect,
      autofillHints: autofillHints,
      onFieldSubmitted: onSubmitted,
      maxLength: maxLength,
      maxLengthEnforcement: MaxLengthEnforcement.enforced,
      autofocus: autofocus,
      onChanged: onChanged,
      keyboardType: keyboardType ?? (maxLines > 1 ? TextInputType.multiline : TextInputType.text),
      textInputAction:
          textInputAction ?? (maxLines > 1 ? TextInputAction.newline : TextInputAction.next),
      textCapitalization: obscureText ? TextCapitalization.none : textCapitalization,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        errorText: errorText,
        suffixIcon: suffix,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        counterText: maxLength == null ? null : '',
      ),
    );
  }
}

/// Tappable field row for pickers (date, time). Shows label, value and an
/// optional clear button. Renders [errorText] below when set.
class LifePickerField extends StatelessWidget {
  const LifePickerField({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    required this.onTap,
    this.onClear,
    this.clearLabel,
    this.errorText,
  });

  final String label;
  final String value;
  final IconData icon;
  final VoidCallback onTap;
  final VoidCallback? onClear;
  final String? clearLabel;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        errorText: errorText,
        contentPadding: EdgeInsets.zero,
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              label: '$label: $value',
              excludeSemantics: true,
              child: InkWell(
                onTap: onTap,
                borderRadius: AppRadius.mdAll,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  child: Row(
                    children: [
                      Icon(icon, size: AppSizes.iconMd, color: theme.colorScheme.onSurfaceVariant),
                      AppSpacing.gapMd,
                      Expanded(child: Text(value, style: theme.textTheme.bodyLarge)),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (onClear != null)
            IconButton(tooltip: clearLabel, icon: const Icon(Icons.close), onPressed: onClear),
        ],
      ),
    );
  }
}
