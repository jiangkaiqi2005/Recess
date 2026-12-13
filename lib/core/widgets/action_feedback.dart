import 'package:material_ui/material_ui.dart';

/// 需要立即替换当前提示时使用 [replace]，其他提示按原顺序显示。
void showMessage(BuildContext context, String message, {bool replace = false}) {
  final messenger = ScaffoldMessenger.of(context);
  if (replace) messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(content: Text(message)));
}

/// 只有点击确认按钮才继续，返回键和遮罩均视为取消。
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = '取消',
  bool filled = false,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialog) {
      void confirm() => Navigator.of(dialog).pop(true);
      return AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(cancelLabel),
          ),
          if (filled)
            FilledButton(onPressed: confirm, child: Text(confirmLabel))
          else
            TextButton(onPressed: confirm, child: Text(confirmLabel)),
        ],
      );
    },
  );
  return confirmed == true;
}
