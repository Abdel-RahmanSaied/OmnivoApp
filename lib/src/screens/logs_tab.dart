import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omnivo_core/omnivo_core.dart';

import '../../l10n/gen/app_localizations.dart';
import '../diagnostics_controller.dart';

/// Sanitized logs: every entry was redacted when written (DiagnosticLog).
class LogsTab extends StatelessWidget {
  const LogsTab({super.key, required this.controller});
  final DiagnosticsController controller;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final entries = controller.log.entries.reversed.toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: controller.log.entries.join('\n')));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.logsCopied)));
                  }
                },
                icon: const Icon(Icons.copy),
                label: Text(l.copyLogs),
              ),
              TextButton.icon(
                onPressed: controller.clearLogs,
                icon: const Icon(Icons.delete_outline),
                label: Text(l.clearLogs),
              ),
            ],
          ),
        ),
        Expanded(
          child: entries.isEmpty
              ? Center(child: Text(l.logsEmpty))
              : ListView.builder(
                  itemCount: entries.length,
                  itemBuilder: (context, i) {
                    final e = entries[i];
                    return Directionality(
                      textDirection: TextDirection.ltr, // technical logs stay LTR
                      child: ListTile(
                        dense: true,
                        title: Text(e.message, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                        subtitle: Text('${e.time.toIso8601String().substring(11, 19)} ${e.level.name} ${e.source}'),
                        leading: Icon(switch (e.level) {
                          LogLevel.error => Icons.error,
                          LogLevel.warning => Icons.warning_amber,
                          _ => Icons.info_outline,
                        }, size: 16),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
