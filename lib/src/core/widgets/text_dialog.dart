import 'package:flutter/widgets.dart';

/// [showDialog] content that reads text. The controller lives as long as the
/// dialog's widgets, which stay on screen, still using it, while the dialog
/// closes after its future has completed.
class TextDialog extends StatefulWidget {
  const TextDialog({required this.builder, this.text = '', super.key});

  final String text;
  final Widget Function(BuildContext context, TextEditingController controller)
      builder;

  @override
  State<TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<TextDialog> {
  late final _controller = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}
