import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import 'life_buttons.dart';

/// Confirmation dialog for destructive or important actions.
abstract final class LifeConfirmationDialog {
  /// Resolves to true only when the user confirms.
  static Future<bool> show(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmLabel,
    required String cancelLabel,
    bool destructive = false,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        return AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(cancelLabel)),
            FilledButton(
              style: destructive
                  ? FilledButton.styleFrom(
                      backgroundColor: scheme.error,
                      foregroundColor: scheme.onError,
                      minimumSize: const Size(64, AppSizes.minTouchTarget),
                    )
                  : FilledButton.styleFrom(minimumSize: const Size(64, AppSizes.minTouchTarget)),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(confirmLabel),
            ),
          ],
        );
      },
    );
    return result ?? false;
  }
}

/// Consistent snackbars (floating, short, optional action such as Undo).
abstract final class LifeSnackbar {
  static void show(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 3),
          action: actionLabel != null && onAction != null
              ? SnackBarAction(label: actionLabel, onPressed: onAction)
              : null,
        ),
      );
  }
}

/// Honest "not available yet" sheet for features planned in a later phase.
/// Used instead of decorative buttons that pretend to work.
Future<void> showLifeNotAvailableSheet(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String message,
  required String closeLabel,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    builder: (context) {
      final text = Theme.of(context).textTheme;
      final colors = LifeColors.of(context);
      return Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.xl, 0, AppSpacing.xl, AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 36, color: colors.accent),
            AppSpacing.gapMd,
            Text(title, style: text.titleLarge, textAlign: TextAlign.center),
            AppSpacing.gapSm,
            Text(message, style: text.bodyMedium, textAlign: TextAlign.center),
            AppSpacing.gapXl,
            LifePrimaryButton(label: closeLabel, onPressed: () => Navigator.of(context).pop()),
          ],
        ),
      );
    },
  );
}

/// Single-field text prompt (rename, display name). Resolves to the entered text,
/// or null when cancelled. The dialog owns its controller, so it is disposed only
/// after the exit animation (disposing in the caller crashes mid-animation).
Future<String?> showLifeTextPrompt(
  BuildContext context, {
  required String title,
  required String initial,
  required String saveLabel,
  required String cancelLabel,
  required int maxLength,
  String? hint,
  String? note,
  TextCapitalization capitalization = TextCapitalization.sentences,
  Key? inputKey,
  Key? saveKey,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextPromptDialog(
    title: title,
    initial: initial,
    saveLabel: saveLabel,
    cancelLabel: cancelLabel,
    maxLength: maxLength,
    hint: hint,
    note: note,
    capitalization: capitalization,
    inputKey: inputKey,
    saveKey: saveKey,
  ),
);

class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({
    required this.title,
    required this.initial,
    required this.saveLabel,
    required this.cancelLabel,
    required this.maxLength,
    required this.capitalization,
    this.hint,
    this.note,
    this.inputKey,
    this.saveKey,
  });

  final String title;
  final String initial;
  final String saveLabel;
  final String cancelLabel;
  final int maxLength;
  final TextCapitalization capitalization;
  final String? hint;
  final String? note;
  final Key? inputKey;
  final Key? saveKey;

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: widget.inputKey,
            controller: _controller,
            autofocus: true,
            maxLength: widget.maxLength,
            textCapitalization: widget.capitalization,
            decoration: InputDecoration(hintText: widget.hint),
            onSubmitted: (v) => Navigator.of(context).pop(v),
          ),
          if (widget.note != null) Text(widget.note!, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(widget.cancelLabel)),
        FilledButton(
          key: widget.saveKey,
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(widget.saveLabel),
        ),
      ],
    );
  }
}

/// Wraps a form screen so leaving it with unsaved edits asks first.
///
/// System back, the app-bar back button and gestures all go through this guard.
/// An untouched form closes immediately. Saving closes the form with a direct
/// `pop`, which does not trigger the guard.
class LifeDiscardGuard extends StatelessWidget {
  const LifeDiscardGuard({
    super.key,
    required this.isDirty,
    required this.title,
    required this.message,
    required this.discardLabel,
    required this.keepLabel,
    required this.child,
  });

  /// Evaluated when the user tries to leave (text edits do not rebuild the screen).
  final bool Function() isDirty;
  final String title;
  final String message;
  final String discardLabel;
  final String keepLabel;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        if (!isDirty()) {
          navigator.pop();
          return;
        }
        final discard = await LifeConfirmationDialog.show(
          context,
          title: title,
          message: message,
          confirmLabel: discardLabel,
          cancelLabel: keepLabel,
          destructive: true,
        );
        if (discard && navigator.mounted) navigator.pop();
      },
      child: child,
    );
  }
}
