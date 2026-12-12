import 'package:material_ui/material_ui.dart';
import 'package:omnivo_core/omnivo_core.dart';

import '../../l10n/gen/app_localizations.dart';

/// Asks for the code shown on the TV. Returns the normalized code, or null
/// when cancelled. The code is never logged or stored.
Future<String?> showPinDialog(BuildContext context, PinRequest request) => showDialog<String>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _PinDialog(request: request),
);

/// [PinProvider] bound to a [BuildContext] (null when the widget is gone).
PinProvider pinProviderFor(BuildContext context) =>
    (r) async => context.mounted ? showPinDialog(context, r) : null;

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.request});
  final PinRequest request;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final _text = TextEditingController();
  bool _bad = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final v = widget.request.normalize(_text.text);
    if (v == null) {
      setState(() => _bad = true);
      return;
    }
    Navigator.of(context).pop(v);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final r = widget.request;
    return AlertDialog(
      title: Text(l.pinTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(r.attempt > 1 ? l.pinWrong : l.pinBody(r.length)),
          const SizedBox(height: 14),
          // Codes are Latin digits/hex even in Arabic UI.
          Directionality(
            textDirection: TextDirection.ltr,
            child: TextField(
              key: const Key('pinField'),
              controller: _text,
              autofocus: true,
              maxLength: r.length,
              textAlign: TextAlign.center,
              textCapitalization: TextCapitalization.characters,
              keyboardType: r.hex ? TextInputType.visiblePassword : TextInputType.number,
              autocorrect: false,
              enableSuggestions: false,
              style: const TextStyle(fontSize: 28, letterSpacing: 8, fontWeight: FontWeight.w700),
              decoration: InputDecoration(counterText: '', errorText: _bad ? l.pinInvalid(r.length) : null),
              onChanged: (_) => _bad ? setState(() => _bad = false) : null,
              onSubmitted: (_) => _submit(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(key: const Key('pinCancel'), onPressed: () => Navigator.of(context).pop(), child: Text(l.cancel)),
        FilledButton(key: const Key('pinSubmit'), onPressed: _submit, child: Text(l.pair)),
      ],
    );
  }
}
