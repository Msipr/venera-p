import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/collab/collab_client.dart';
import 'package:venera/foundation/collab/collab_runtime.dart';
import 'package:venera/foundation/collab/collab_server.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';
import 'package:venera/utils/translations.dart';

/// Dialog / panel for managing LAN Collaboration (Desktop Processing Server &
/// Client / E-Ink Connection, Profile Sync, and Mode Selection).
class CollabSettingsDialog extends StatefulWidget {
  const CollabSettingsDialog({
    super.key,
    this.comicId,
    this.sourceKey,
    this.onConfigChanged,
  });

  final String? comicId;
  final String? sourceKey;
  final ValueChanged<String>? onConfigChanged;

  static Future<void> show(
    BuildContext context, {
    String? comicId,
    String? sourceKey,
    ValueChanged<String>? onConfigChanged,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => CollabSettingsDialog(
        comicId: comicId,
        sourceKey: sourceKey,
        onConfigChanged: onConfigChanged,
      ),
    );
  }

  @override
  State<CollabSettingsDialog> createState() => _CollabSettingsDialogState();
}

class _CollabSettingsDialogState extends State<CollabSettingsDialog> {
  late TextEditingController _hostController;
  late TextEditingController _clientPortController;
  late TextEditingController _serverPortController;
  late TextEditingController _timeoutController;
  late TextEditingController _tokenController;
  String? _statusMessage;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    CollabRuntime.syncFromAppdata(startServerIfEnabled: false);
    _hostController = TextEditingController(
      text: appdata.settings['collabServerHost']?.toString() ?? '',
    );
    _clientPortController = TextEditingController(
      text: (appdata.settings['collabServerClientPort'] ?? 18765).toString(),
    );
    _serverPortController = TextEditingController(
      text: (appdata.settings['collabServerPort'] ?? 18765).toString(),
    );
    _timeoutController = TextEditingController(
      text: (appdata.settings['collabTimeoutMs'] ?? 8000).toString(),
    );
    _tokenController = TextEditingController(
      text: appdata.settings['collabPairingToken']?.toString() ?? '',
    );
  }

  @override
  void dispose() {
    _hostController.dispose();
    _clientPortController.dispose();
    _serverPortController.dispose();
    _timeoutController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  ProcessingExecutionMode get _currentMode {
    final cid = widget.comicId;
    final sk = widget.sourceKey;
    final raw = (cid != null && sk != null)
        ? appdata.settings.getReaderSetting(cid, sk, 'processingExecutionMode')
        : appdata.settings['processingExecutionMode'];
    return ProcessingExecutionMode.fromWireName(raw);
  }

  void _saveClientFields() {
    appdata.settings['collabServerHost'] = _hostController.text.trim();
    appdata.settings['collabServerClientPort'] =
        int.tryParse(_clientPortController.text.trim()) ?? 18765;
    appdata.settings['collabTimeoutMs'] =
        (int.tryParse(_timeoutController.text.trim()) ?? 8000).clamp(500, 60000);
    appdata.settings['collabPairingToken'] = _tokenController.text.trim();
    appdata.settings['collabServerPort'] =
        int.tryParse(_serverPortController.text.trim()) ?? 18765;
    appdata.saveData();
    CollabRuntime.syncFromAppdata(startServerIfEnabled: false);
    widget.onConfigChanged?.call('processingExecutionMode');
  }

  void _setExecutionMode(ProcessingExecutionMode mode) {
    final cid = widget.comicId;
    final sk = widget.sourceKey;
    if (cid != null &&
        sk != null &&
        appdata.settings.isComicSpecificSettingsEnabled(cid, sk)) {
      appdata.settings.setReaderSetting(
        cid,
        sk,
        'processingExecutionMode',
        mode.wireName,
      );
    } else if (appdata.settings.isDeviceSpecificSettingsEnabled()) {
      appdata.settings.setDeviceReaderSetting(
        'processingExecutionMode',
        mode.wireName,
      );
    } else {
      appdata.settings['processingExecutionMode'] = mode.wireName;
    }
    appdata.saveData();
    CollabRuntime.syncFromAppdata(startServerIfEnabled: false);
    setState(() {});
    widget.onConfigChanged?.call('processingExecutionMode');
  }

  void _applySyncedRecipe(ImageProcessingRecipe recipe) {
    final cid = widget.comicId;
    final sk = widget.sourceKey;
    if (cid != null &&
        sk != null &&
        appdata.settings.isComicSpecificSettingsEnabled(cid, sk)) {
      appdata.settings.setReaderSetting(
        cid,
        sk,
        'imageProcessingRecipe',
        recipe.toJson(),
      );
    } else if (appdata.settings.isDeviceSpecificSettingsEnabled()) {
      appdata.settings.setDeviceReaderSetting(
        'imageProcessingRecipe',
        recipe.toJson(),
      );
    } else {
      appdata.settings['imageProcessingRecipe'] = recipe.toJson();
    }
    appdata.saveData();
    widget.onConfigChanged?.call('imageProcessingRecipe');
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('LAN Collaboration'.tl),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Processing Mode'.tl,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              SegmentedButton<ProcessingExecutionMode>(
                segments: [
                  ButtonSegment(
                    value: ProcessingExecutionMode.localOnly,
                    label: Text('Local'.tl),
                  ),
                  ButtonSegment(
                    value: ProcessingExecutionMode.remoteAssisted,
                    label: Text('LAN Server'.tl),
                  ),
                  ButtonSegment(
                    value: ProcessingExecutionMode.hybrid,
                    label: Text('Hybrid'.tl),
                  ),
                ],
                selected: {_currentMode},
                onSelectionChanged: (sel) => _setExecutionMode(sel.first),
              ),
              const Divider(height: 24),
              Text(
                'Connect to Desktop Processing Server'.tl,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _hostController,
                      decoration: InputDecoration(
                        labelText: 'Server IP / Host'.tl,
                        hintText: '192.168.1.100',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 1,
                    child: TextField(
                      controller: _clientPortController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'Port'.tl,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _timeoutController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'Timeout (ms)'.tl,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _tokenController,
                      decoration: InputDecoration(
                        labelText: 'Token (Optional)'.tl,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _busy
                        ? null
                        : () async {
                            _saveClientFields();
                            setState(() {
                              _busy = true;
                              _statusMessage = null;
                            });
                            try {
                              final health =
                                  await CollabClient.instance.testConnection();
                              setState(() {
                                _statusMessage =
                                    'Connected: ${health['serverName']} (processed: ${health['processedCount']})';
                              });
                            } catch (e) {
                              setState(() {
                                _statusMessage = 'Connection failed: $e';
                              });
                            } finally {
                              if (mounted) setState(() => _busy = false);
                            }
                          },
                    icon: const Icon(Icons.wifi_tethering),
                    label: Text('Test Connection'.tl),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () async {
                            _saveClientFields();
                            setState(() {
                              _busy = true;
                              _statusMessage = null;
                            });
                            try {
                              final profile = await CollabClient.instance
                                  .fetchDesktopProfile();
                              _applySyncedRecipe(profile.recipe);
                              setState(() {
                                _statusMessage =
                                    'Synced profile #${profile.profileId.substring(0, 6)} from ${profile.serverName}';
                              });
                            } catch (e) {
                              setState(() {
                                _statusMessage = 'Sync failed: $e';
                              });
                            } finally {
                              if (mounted) setState(() => _busy = false);
                            }
                          },
                    icon: const Icon(Icons.sync),
                    label: Text('Sync Profile'.tl),
                  ),
                ],
              ),
              ValueListenableBuilder<CollabClientStatus>(
                valueListenable: CollabClient.instance.statusNotifier,
                builder: (_, st, __) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Client: ${st.state.name} • remote ok: ${st.remoteSuccessCount} • fallback: ${st.fallbackCount}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  );
                },
              ),
              if (_statusMessage != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _statusMessage!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                        ),
                  ),
                ),
              if (App.isDesktop) ...[
                const Divider(height: 24),
                Text(
                  'Desktop LAN Processing Server'.tl,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                ValueListenableBuilder<CollabServerStatus>(
                  valueListenable: CollabServer.instance.statusNotifier,
                  builder: (_, srv, __) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _serverPortController,
                                keyboardType: TextInputType.number,
                                enabled: !srv.isRunning,
                                decoration: InputDecoration(
                                  labelText: 'Listen Port'.tl,
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.icon(
                              onPressed: _busy
                                  ? null
                                  : () async {
                                      setState(() => _busy = true);
                                      try {
                                        if (srv.isRunning) {
                                          await CollabServer.instance.stop();
                                          appdata.settings['collabServerEnabled'] =
                                              false;
                                        } else {
                                          final p = int.tryParse(
                                                _serverPortController.text
                                                    .trim(),
                                              ) ??
                                              18765;
                                          appdata.settings['collabServerPort'] =
                                              p;
                                          appdata.settings['collabPairingToken'] =
                                              _tokenController.text.trim();
                                          appdata.settings['collabServerEnabled'] =
                                              true;
                                          CollabRuntime.syncFromAppdata(
                                            startServerIfEnabled: false,
                                          );
                                          await CollabServer.instance.start(
                                            port: p,
                                            pairingToken:
                                                _tokenController.text.trim(),
                                            initialRecipe:
                                                ImageProcessingRecipe.fromJson(
                                                  appdata.settings[
                                                      'imageProcessingRecipe'],
                                                ),
                                          );
                                        }
                                        appdata.saveData();
                                      } catch (e) {
                                        setState(() {
                                          _statusMessage = 'Server error: $e';
                                        });
                                      } finally {
                                        if (mounted) {
                                          setState(() => _busy = false);
                                        }
                                      }
                                    },
                              icon: Icon(
                                srv.isRunning ? Icons.stop : Icons.play_arrow,
                              ),
                              label: Text(
                                srv.isRunning ? 'Stop Server'.tl : 'Start Server'.tl,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (srv.isRunning) ...[
                          Text(
                            'Listening on port ${srv.port} • Clients: ${srv.connectedClients} • Processed: ${srv.processedCount} (Active: ${srv.activeCount}, Queued: ${srv.queuedCount})',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (srv.localAddresses.isNotEmpty)
                            Wrap(
                              spacing: 6,
                              children: srv.localAddresses
                                  .map(
                                    (ip) => ActionChip(
                                      label: Text('$ip:${srv.port}'),
                                      onPressed: () {
                                        Clipboard.setData(
                                          ClipboardData(text: ip),
                                        );
                                      },
                                    ),
                                  )
                                  .toList(),
                            ),
                        ] else
                          Text(
                            'Server stopped (Reader works independently)'.tl,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                      ],
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            _saveClientFields();
            Navigator.of(context).pop();
          },
          child: Text('Close'.tl),
        ),
      ],
    );
  }
}
