part of 'settings_page.dart';

class _TranslationLanguageOption {
  const _TranslationLanguageOption(this.code, this.label);

  final String code;
  final String label;
}

const List<_TranslationLanguageOption> _kCommonSourceLanguages =
    <_TranslationLanguageOption>[
      _TranslationLanguageOption('en', 'English (en)'),
      _TranslationLanguageOption('ja', 'Japanese (ja)'),
      _TranslationLanguageOption('ko', 'Korean (ko)'),
      _TranslationLanguageOption('zh-CN', 'Chinese Simplified (zh-CN)'),
      _TranslationLanguageOption('zh-TW', 'Chinese Traditional (zh-TW)'),
      _TranslationLanguageOption('fr', 'French (fr)'),
      _TranslationLanguageOption('de', 'German (de)'),
      _TranslationLanguageOption('es', 'Spanish (es)'),
      _TranslationLanguageOption('ru', 'Russian (ru)'),
    ];

const List<_TranslationLanguageOption> _kCommonTargetLanguages =
    <_TranslationLanguageOption>[
      _TranslationLanguageOption('zh-CN', 'Chinese Simplified (zh-CN)'),
      _TranslationLanguageOption('zh-TW', 'Chinese Traditional (zh-TW)'),
      _TranslationLanguageOption('en', 'English (en)'),
      _TranslationLanguageOption('ja', 'Japanese (ja)'),
      _TranslationLanguageOption('ko', 'Korean (ko)'),
      _TranslationLanguageOption('fr', 'French (fr)'),
      _TranslationLanguageOption('de', 'German (de)'),
      _TranslationLanguageOption('es', 'Spanish (es)'),
      _TranslationLanguageOption('ru', 'Russian (ru)'),
      _TranslationLanguageOption('pt', 'Portuguese (pt)'),
      _TranslationLanguageOption('it', 'Italian (it)'),
      _TranslationLanguageOption('vi', 'Vietnamese (vi)'),
      _TranslationLanguageOption('th', 'Thai (th)'),
      _TranslationLanguageOption('id', 'Indonesian (id)'),
    ];

enum _ProviderPresetKind { geminiOpenAi, genericOpenAi, customHttpBatch }

enum _ProviderDiagnosticStatus {
  ready,
  missingCredentials,
  incompleteConfig,
  keyringError,
  unsupportedProtocol,
}

class _ProviderDiagnostic {
  const _ProviderDiagnostic({
    required this.status,
    required this.label,
    this.detail,
    this.resolved,
  });

  final _ProviderDiagnosticStatus status;
  final String label;
  final String? detail;
  final ResolvedTranslationProvider? resolved;
}

class _TestConnectionOutcome {
  _TestConnectionOutcome.success({
    required this.providerId,
    required String this.sampleTranslation,
  }) : success = true,
       message = 'Connection succeeded'.tl;

  const _TestConnectionOutcome.failure({
    required this.providerId,
    required this.message,
  }) : success = false,
       sampleTranslation = null;

  final String providerId;
  final bool success;
  final String message;
  final String? sampleTranslation;
}

class TranslationSettingsPage extends StatefulWidget {
  const TranslationSettingsPage({
    super.key,
    this.credentialStore,
    this.providerStore,
    this.preferencesStore,
    this.engineRegistry,
    this.dio,
    this.comicId,
    this.comicSource,
  });

  final TranslationCredentialStore? credentialStore;
  final TranslationProviderStore? providerStore;
  final TranslationPreferencesStore? preferencesStore;
  final TranslationEngineRegistry? engineRegistry;
  final Dio? dio;
  final String? comicId;
  final String? comicSource;

  @override
  State<TranslationSettingsPage> createState() =>
      _TranslationSettingsPageState();
}

class _TranslationSettingsPageState extends State<TranslationSettingsPage> {
  late final TranslationCredentialStore _credentialStore;
  late final TranslationProviderStore _providerStore;
  late final TranslationPreferencesStore _preferencesStore;
  late final RuntimeProviderResolver _resolver;
  late final TranslationEngineRegistry _engineRegistry;

  late TranslationPreferences _preferences;
  List<TranslationProviderMetadata> _providers =
      const <TranslationProviderMetadata>[];
  String? _activeProviderId;
  List<String> _pendingCleanups = const <String>[];
  final Map<String, _ProviderDiagnostic> _diagnostics =
      <String, _ProviderDiagnostic>{};

  int _resolveGeneration = 0;
  int _testGeneration = 0;
  TranslationCancelToken? _activeTestCancelToken;
  String? _testingProviderId;
  _TestConnectionOutcome? _lastTestOutcome;
  String? _statusMessage;
  bool _isRetryingCleanup = false;
  TopicAiConfig _aiConfig = const TopicAiConfig();
  final TextEditingController _aiTempCtrl = TextEditingController();
  final TextEditingController _aiMaxTokensCtrl = TextEditingController();
  final TextEditingController _aiMaxItemsCtrl = TextEditingController();
  final TextEditingController _aiPromptCtrl = TextEditingController();
  final TextEditingController _aiMemoryCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _credentialStore =
        widget.credentialStore ?? SecureTranslationCredentialStore();
    _providerStore =
        widget.providerStore ??
        TranslationProviderStore(credentialStore: _credentialStore);
    _preferencesStore =
        widget.preferencesStore ?? TranslationPreferencesStore();
    _resolver = RuntimeProviderResolver(
      credentialStore: _credentialStore,
      providerStore: _providerStore,
    );
    _engineRegistry =
        widget.engineRegistry ?? createDefaultTranslationEngineRegistry();

    _reloadLocalState();
    _loadAiConfigFields();
  }

  void _loadAiConfigFields() {
    _aiConfig = TopicRepository().loadAiConfig();
    _aiTempCtrl.text = _aiConfig.temperature?.toString() ?? '';
    _aiMaxTokensCtrl.text = _aiConfig.maxTokens?.toString() ?? '';
    _aiMaxItemsCtrl.text = _aiConfig.maxItems.toString();
    _aiPromptCtrl.text = _aiConfig.customSystemPrompt;
    _aiMemoryCtrl.text = _aiConfig.memoryText;
  }

  void _saveAiConfig() {
    final temp = double.tryParse(_aiTempCtrl.text.trim());
    final tokens = int.tryParse(_aiMaxTokensCtrl.text.trim());
    final items = int.tryParse(_aiMaxItemsCtrl.text.trim()) ?? 80;
    _aiConfig = TopicAiConfig(
      providerId: _aiConfig.providerId,
      temperature: temp?.clamp(0.0, 2.0).toDouble(),
      maxTokens: tokens?.clamp(256, 32768).toInt(),
      maxItems: items.clamp(10, 200).toInt(),
      customSystemPrompt: _aiPromptCtrl.text,
      memoryText: _aiMemoryCtrl.text,
    );
    TopicRepository().saveAiConfig(_aiConfig);
    setState(() => _statusMessage = 'AI organizer settings saved'.tl);
  }

  void _resetAiConfig() {
    _aiConfig = const TopicAiConfig();
    TopicRepository().saveAiConfig(_aiConfig);
    _loadAiConfigFields();
    setState(() => _statusMessage = 'AI organizer settings reset'.tl);
  }

  @override
  void dispose() {
    _aiTempCtrl.dispose();
    _aiMaxTokensCtrl.dispose();
    _aiMaxItemsCtrl.dispose();
    _aiPromptCtrl.dispose();
    _aiMemoryCtrl.dispose();
    _resolveGeneration++;
    _testGeneration++;
    _activeTestCancelToken?.cancel();
    _activeTestCancelToken = null;
    super.dispose();
  }

  void _reloadLocalState() {
    _preferences = _preferencesStore.load();
    _providers = _providerStore.listProviders();
    _activeProviderId = _providerStore.getActiveProviderId();
    _pendingCleanups = _providerStore.getPendingCredentialCleanups();
    final gen = ++_resolveGeneration;
    _resolveDiagnostics(gen, List<TranslationProviderMetadata>.of(_providers));
  }

  String _translationAutoModeLabel(TranslationAutoMode mode) => switch (mode) {
    TranslationAutoMode.off => 'Off'.tl,
    TranslationAutoMode.visibleOnly => 'Current page only'.tl,
    TranslationAutoMode.visibleAndPreload => 'Current page + preload'.tl,
  };

  Future<void> _setTranslationAutoMode(TranslationAutoMode mode) async {
    await writeTranslationAutoMode(widget.comicId, widget.comicSource, mode);
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _setTranslationOverlayEnabled(bool enabled) async {
    await writeTranslationOverlayEnabled(
      widget.comicId,
      widget.comicSource,
      enabled,
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _resolveDiagnostics(
    int generation,
    List<TranslationProviderMetadata> providers,
  ) async {
    final nextMap = <String, _ProviderDiagnostic>{};
    for (final meta in providers) {
      if (!mounted || generation != _resolveGeneration) return;
      nextMap[meta.providerId] = await _evaluateProvider(meta);
    }
    if (!mounted || generation != _resolveGeneration) return;
    setState(() {
      _diagnostics
        ..clear()
        ..addAll(nextMap);
    });
  }

  Future<_ProviderDiagnostic> _evaluateProvider(
    TranslationProviderMetadata meta,
  ) async {
    if (!_engineRegistry.supportsProtocol(meta.protocol)) {
      return _ProviderDiagnostic(
        status: _ProviderDiagnosticStatus.unsupportedProtocol,
        label: 'Unsupported protocol'.tl,
        detail: 'Protocol "${meta.protocol}" has no registered adapter.',
      );
    }

    try {
      final resolved = await _resolver.resolve(meta);
      if (resolved.hasMissingCredentials) {
        return _ProviderDiagnostic(
          status: _ProviderDiagnosticStatus.missingCredentials,
          label: 'Missing credentials'.tl,
          detail: 'API key is required in secure storage.',
          resolved: resolved,
        );
      }
      final config = resolved.config;
      if (config == null || !_isProviderConfigComplete(meta, config)) {
        return _ProviderDiagnostic(
          status: _ProviderDiagnosticStatus.incompleteConfig,
          label: 'Configuration incomplete'.tl,
          detail: _incompleteReason(meta),
          resolved: resolved,
        );
      }
      final engine = _engineRegistry.create(config, dio: widget.dio);
      if (!engine.isConfigured) {
        return _ProviderDiagnostic(
          status: _ProviderDiagnosticStatus.incompleteConfig,
          label: 'Configuration incomplete'.tl,
          detail: _incompleteReason(meta),
          resolved: resolved,
        );
      }
      return _ProviderDiagnostic(
        status: _ProviderDiagnosticStatus.ready,
        label: 'Ready'.tl,
        resolved: resolved,
      );
    } on TranslationCredentialStorageException catch (e) {
      return _ProviderDiagnostic(
        status: _ProviderDiagnosticStatus.keyringError,
        label: 'Keyring unavailable'.tl,
        detail:
            'Unlock system Secret Service / keyring to access credentials (${_sanitizeMessage(e.message)}).',
      );
    } catch (e) {
      return _ProviderDiagnostic(
        status: _ProviderDiagnosticStatus.incompleteConfig,
        label: 'Configuration error'.tl,
        detail: _sanitizeMessage(e.toString()),
      );
    }
  }

  static bool _isProviderConfigComplete(
    TranslationProviderMetadata meta,
    TranslationProviderConfig config,
  ) {
    if (meta.protocol == TranslationProtocols.openAiCompatible) {
      final uri = resolveOpenAiChatCompletionsEndpoint(
        baseUrl: config.baseUrl,
        endpoint: config.endpoint,
      );
      return uri != null && config.model.trim().isNotEmpty;
    }
    if (meta.protocol == TranslationProtocols.customHttpBatch) {
      final rawEndpoint =
          (config.endpoint != null && config.endpoint!.trim().isNotEmpty)
          ? config.endpoint!.trim()
          : (config.baseUrl?.trim() ?? '');
      if (validateHttpEndpoint(rawEndpoint) == null) {
        return false;
      }
      final m = config.customHttpMapping;
      if (m.sourceLanguageField.trim().isEmpty ||
          m.targetLanguageField.trim().isEmpty ||
          m.textsField.trim().isEmpty ||
          m.responseItemTextField.trim().isEmpty) {
        return false;
      }
      if (m.indexedItems &&
          (m.itemIndexField.trim().isEmpty || m.itemTextField.trim().isEmpty)) {
        return false;
      }
      return true;
    }
    return true;
  }

  static String _incompleteReason(TranslationProviderMetadata meta) {
    if (meta.protocol == TranslationProtocols.openAiCompatible) {
      if (resolveOpenAiChatCompletionsEndpoint(
            baseUrl: meta.baseUrl,
            endpoint: meta.endpoint,
          ) ==
          null) {
        return 'Valid HTTP(S) Base URL or Endpoint is required.'.tl;
      }
      if (meta.model.trim().isEmpty) {
        return 'Model name is required.'.tl;
      }
    } else if (meta.protocol == TranslationProtocols.customHttpBatch) {
      final rawEndpoint =
          (meta.endpoint != null && meta.endpoint!.trim().isNotEmpty)
          ? meta.endpoint!.trim()
          : (meta.baseUrl?.trim() ?? '');
      if (validateHttpEndpoint(rawEndpoint) == null) {
        return 'Valid HTTP(S) Endpoint is required.'.tl;
      }
      return 'Required request/response mapping fields are incomplete.'.tl;
    }
    return 'Provider configuration is incomplete.'.tl;
  }

  String _sanitizeMessage(String text, {String? extraSecret}) {
    var result = text;
    if (extraSecret != null && extraSecret.trim().isNotEmpty) {
      result = result.replaceAll(extraSecret.trim(), '<redacted>');
    }
    return LogSanitizer.redact(result);
  }

  void _cancelActiveTestAndClearStale() {
    _testGeneration++;
    _activeTestCancelToken?.cancel();
    _activeTestCancelToken = null;
    _testingProviderId = null;
  }

  Future<void> _selectActiveProvider(String providerId) async {
    _cancelActiveTestAndClearStale();
    setState(() {
      _lastTestOutcome = null;
      _statusMessage = null;
    });
    try {
      final sync = await _providerStore.setActiveProvider(providerId);
      if (!mounted) return;
      setState(() {
        _reloadLocalState();
        _statusMessage = sync.hasWarning ? sync.syncWarning : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = _sanitizeMessage('Failed to switch provider: $e');
      });
    }
  }

  Future<void> _openSourceLanguageDialog() async {
    final selected = await showDialog<String>(
      context: context,
      builder: (_) =>
          _SourceLanguageDialog(initialLanguage: _preferences.sourceLanguage),
    );
    if (selected == null || selected.trim().isEmpty) return;

    final res = await _preferencesStore.update(sourceLanguage: selected.trim());
    if (!mounted) return;
    setState(() {
      _preferences = res.preferences;
      _statusMessage = res.syncResult.hasWarning
          ? res.syncResult.syncWarning
          : null;
    });
  }

  Future<void> _openTargetLanguagesDialog() async {
    final result = await showDialog<List<String>>(
      context: context,
      builder: (_) => _TargetLanguagesMultiSelectDialog(
        initialLanguages: _preferences.targetLanguages,
      ),
    );
    if (result == null || result.isEmpty) return;
    await _updateTargetLanguages(result);
  }

  Future<void> _updateTargetLanguages(List<String> nextLanguages) async {
    final normalized = Settings.normalizeTranslationTargetLanguages(
      nextLanguages,
    );
    if (normalized.isEmpty) return;
    final res = await _preferencesStore.update(targetLanguages: normalized);
    if (!mounted) return;
    setState(() {
      _preferences = res.preferences;
      _statusMessage = res.syncResult.hasWarning
          ? res.syncResult.syncWarning
          : null;
    });
  }

  Future<void> _openProviderEditor({
    TranslationProviderMetadata? existing,
    _ProviderPresetKind? preset,
  }) async {
    final saved = await context.to<bool>(
      () => _TranslationProviderEditorPage(
        credentialStore: _credentialStore,
        providerStore: _providerStore,
        existing: existing,
        preset: preset,
      ),
    );
    if (saved == true && mounted) {
      _cancelActiveTestAndClearStale();
      setState(() {
        _lastTestOutcome = null;
        _reloadLocalState();
      });
    }
  }

  Future<void> _deleteProvider(TranslationProviderMetadata meta) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete Provider'.tl),
        content: Text(
          'Delete "${meta.displayName}"? Stored credentials for this provider will also be removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('Cancel'.tl),
          ),
          FilledButton(
            key: const Key('confirm_delete_provider_btn'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('Delete'.tl),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    _cancelActiveTestAndClearStale();
    try {
      final result = await _providerStore.deleteProvider(meta.providerId);
      if (!mounted) return;
      setState(() {
        _lastTestOutcome = null;
        _statusMessage = result.warning ?? result.syncResult.syncWarning;
        _reloadLocalState();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = _sanitizeMessage('Failed to delete provider: $e');
      });
    }
  }

  Future<void> _retryPendingCleanups() async {
    setState(() => _isRetryingCleanup = true);
    try {
      final res = await _providerStore.retryPendingCredentialCleanups();
      if (!mounted) return;
      setState(() {
        _isRetryingCleanup = false;
        _reloadLocalState();
        if (res.warnings.isNotEmpty) {
          _statusMessage = _sanitizeMessage(res.warnings.join(' | '));
        } else if (res.cleanedProviderIds.isNotEmpty) {
          _statusMessage =
              'Cleaned credentials for ${res.cleanedProviderIds.length} deleted provider(s).';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRetryingCleanup = false;
        _statusMessage = _sanitizeMessage('Cleanup retry failed: $e');
      });
    }
  }

  Future<void> _testConnection(TranslationProviderMetadata meta) async {
    _cancelActiveTestAndClearStale();
    final cancelToken = TranslationCancelToken();
    _activeTestCancelToken = cancelToken;
    final gen = ++_testGeneration;

    setState(() {
      _testingProviderId = meta.providerId;
      _lastTestOutcome = null;
      _statusMessage = null;
    });

    String? loadedApiKey;
    try {
      final resolved = await _resolver.resolve(meta);
      if (!mounted || gen != _testGeneration) return;
      loadedApiKey = resolved.config?.apiKey;

      if (!resolved.isReady || resolved.config == null) {
        setState(() {
          _testingProviderId = null;
          _lastTestOutcome = _TestConnectionOutcome.failure(
            providerId: meta.providerId,
            message: 'Missing required credentials in secure storage.'.tl,
          );
        });
        return;
      }

      final config = resolved.config!;
      if (!_isProviderConfigComplete(meta, config)) {
        setState(() {
          _testingProviderId = null;
          _lastTestOutcome = _TestConnectionOutcome.failure(
            providerId: meta.providerId,
            message: _incompleteReason(meta),
          );
        });
        return;
      }

      final engine = _engineRegistry.create(config, dio: widget.dio);
      if (!engine.isConfigured) {
        setState(() {
          _testingProviderId = null;
          _lastTestOutcome = _TestConnectionOutcome.failure(
            providerId: meta.providerId,
            message: 'Translation engine is not configured.'.tl,
          );
        });
        return;
      }

      final prefs = _preferencesStore.load();
      final testRegion = TranslationRegion(
        regionId: 'connection_test_1',
        rawIndex: 0,
        sourceLineIndices: const <int>[0],
        originalText: 'Hello',
        bounds: const OcrBounds(left: 0, top: 0, right: 1, bottom: 0.1),
        quad: const <List<double>>[
          <double>[0, 0],
          <double>[1, 0],
          <double>[1, 0.1],
          <double>[0, 0.1],
        ],
        status: 'pending',
      );
      final request = TranslationBatchRequest(
        sourceKey: 'connection_test',
        cid: 'connection_test',
        eid: 'connection_test',
        rawIndex: 0,
        regions: <TranslationRegion>[testRegion],
        pageRegionsInOrder: <TranslationRegion>[testRegion],
        sourceLanguage: prefs.sourceLanguage,
        targetLanguage: prefs.targetLanguage,
        cancelToken: cancelToken,
      );

      final result = await engine.translateBatch(request);
      if (!mounted || gen != _testGeneration || cancelToken.isCancelled) {
        return;
      }

      final translated =
          result.translationsByRegionId[testRegion.regionId]?.trim() ?? '';
      if (result.translationsByRegionId.isEmpty || translated.isEmpty) {
        setState(() {
          _testingProviderId = null;
          _lastTestOutcome = _TestConnectionOutcome.failure(
            providerId: meta.providerId,
            message: 'Connection test returned an empty translation result.'.tl,
          );
        });
        return;
      }

      setState(() {
        _testingProviderId = null;
        _lastTestOutcome = _TestConnectionOutcome.success(
          providerId: meta.providerId,
          sampleTranslation: translated,
        );
      });
    } on TranslationEngineException catch (e) {
      if (!mounted || gen != _testGeneration) return;
      if (e.code == 'cancelled' || cancelToken.isCancelled) {
        setState(() => _testingProviderId = null);
        return;
      }
      setState(() {
        _testingProviderId = null;
        _lastTestOutcome = _TestConnectionOutcome.failure(
          providerId: meta.providerId,
          message: _sanitizeMessage(
            '${e.code}: ${e.message}',
            extraSecret: loadedApiKey,
          ),
        );
      });
    } on TranslationCredentialStorageException catch (e) {
      if (!mounted || gen != _testGeneration) return;
      setState(() {
        _testingProviderId = null;
        _lastTestOutcome = _TestConnectionOutcome.failure(
          providerId: meta.providerId,
          message: _sanitizeMessage(
            'Keyring error: ${e.message}',
            extraSecret: loadedApiKey,
          ),
        );
      });
    } catch (e) {
      if (!mounted || gen != _testGeneration) return;
      setState(() {
        _testingProviderId = null;
        _lastTestOutcome = _TestConnectionOutcome.failure(
          providerId: meta.providerId,
          message: _sanitizeMessage(e.toString(), extraSecret: loadedApiKey),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final targetLanguages = _preferences.targetLanguages;

    return Scaffold(
      body: SmoothCustomScrollView(
        slivers: [
          SliverAppbar(title: Text('Translation Settings'.tl)),
          if (_statusMessage != null && _statusMessage!.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Card(
                  color: context.colorScheme.secondaryContainer,
                  child: ListTile(
                    leading: const Icon(Icons.info_outline),
                    title: Text(_statusMessage!),
                    trailing: IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _statusMessage = null),
                    ),
                  ),
                ),
              ),
            ),
          if (_pendingCleanups.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Card(
                  key: const Key('pending_cleanups_banner'),
                  color: context.colorScheme.errorContainer,
                  child: ListTile(
                    leading: const Icon(Icons.cleaning_services_outlined),
                    title: Text(
                      'Pending credential cleanup (${_pendingCleanups.length})',
                    ),
                    subtitle: Text(_pendingCleanups.join(', ')),
                    trailing: TextButton(
                      key: const Key('retry_pending_cleanup_btn'),
                      onPressed: _isRetryingCleanup
                          ? null
                          : _retryPendingCleanups,
                      child: Text('Retry Cleanup'.tl),
                    ),
                  ),
                ),
              ),
            ),
          _SettingPartTitle(
            title: 'Reader Translation'.tl,
            icon: Icons.translate,
          ),
          SliverToBoxAdapter(
            child: ListTile(
              key: const Key('translation_auto_mode_tile'),
              title: Text('Automatic translation'.tl),
              subtitle: Text(
                'Only already-visible or already-preloaded pages are scheduled.'
                    .tl,
              ),
              trailing: DropdownButton<TranslationAutoMode>(
                key: const Key('translation_auto_mode_dropdown'),
                value: readTranslationAutoMode(
                  widget.comicId,
                  widget.comicSource,
                ),
                items: TranslationAutoMode.values
                    .map(
                      (mode) => DropdownMenuItem<TranslationAutoMode>(
                        value: mode,
                        child: Text(_translationAutoModeLabel(mode)),
                      ),
                    )
                    .toList(),
                onChanged: (mode) {
                  if (mode != null) {
                    _setTranslationAutoMode(mode);
                  }
                },
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SwitchListTile(
              key: const Key('translation_overlay_enabled_switch'),
              title: Text('Translation overlay'.tl),
              subtitle: Text(
                'Show saved translations over the page. This is independent of automatic translation.'
                    .tl,
              ),
              value: readTranslationOverlayEnabled(
                widget.comicId,
                widget.comicSource,
              ),
              onChanged: _setTranslationOverlayEnabled,
            ),
          ),
          const Divider().toSliver(),
          _SettingPartTitle(
            title: 'Language Preferences'.tl,
            icon: Icons.language,
          ),
          SliverToBoxAdapter(
            child: ListTile(
              key: const Key('translation_source_language_tile'),
              title: Text('Source Language'.tl),
              subtitle: Text(_preferences.sourceLanguage),
              trailing: const Icon(Icons.arrow_drop_down),
              onTap: _openSourceLanguageDialog,
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Target Languages (Multi-select)'.tl,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            Text(
                              'Primary target: ${_preferences.targetLanguage} (${targetLanguages.length} selected)',
                              style: TextStyle(
                                fontSize: 12,
                                color: context.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      TextButton.icon(
                        key: const Key('manage_target_languages_btn'),
                        onPressed: _openTargetLanguagesDialog,
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: Text('Manage'.tl),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < targetLanguages.length; i++)
                        InputChip(
                          key: Key('target_lang_chip_${targetLanguages[i]}'),
                          label: Text(
                            i == 0
                                ? '${targetLanguages[i]} (Primary)'
                                : targetLanguages[i],
                          ),
                          onPressed: i == 0
                              ? null
                              : () {
                                  final reordered = <String>[
                                    targetLanguages[i],
                                    for (
                                      var j = 0;
                                      j < targetLanguages.length;
                                      j++
                                    )
                                      if (j != i) targetLanguages[j],
                                  ];
                                  _updateTargetLanguages(reordered);
                                },
                          onDeleted: targetLanguages.length > 1
                              ? () {
                                  final next = List<String>.of(targetLanguages)
                                    ..removeAt(i);
                                  _updateTargetLanguages(next);
                                }
                              : null,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          _SettingPartTitle(
            title: 'Translation Providers'.tl,
            icon: Icons.hub_outlined,
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const Key('add_preset_gemini_btn'),
                    onPressed: () => _openProviderEditor(
                      preset: _ProviderPresetKind.geminiOpenAi,
                    ),
                    icon: const Icon(Icons.auto_awesome, size: 18),
                    label: const Text('Gemini (OpenAI)'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('add_preset_openai_btn'),
                    onPressed: () => _openProviderEditor(
                      preset: _ProviderPresetKind.genericOpenAi,
                    ),
                    icon: const Icon(Icons.add, size: 18),
                    label: Text('OpenAI-Compatible'.tl),
                  ),
                  OutlinedButton.icon(
                    key: const Key('add_preset_custom_http_btn'),
                    onPressed: () => _openProviderEditor(
                      preset: _ProviderPresetKind.customHttpBatch,
                    ),
                    icon: const Icon(Icons.http, size: 18),
                    label: Text('Custom HTTP Batch'.tl),
                  ),
                  if ((_activeProviderId ?? '').isNotEmpty)
                    TextButton(
                      key: const Key('clear_active_provider_btn'),
                      onPressed: () => _selectActiveProvider(''),
                      child: Text('Deactivate All'.tl),
                    ),
                ],
              ),
            ),
          ),
          if (_providers.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    'No translation providers configured yet. Add a preset above to get started.'
                        .tl,
                  ),
                ),
              ),
            )
          else
            SliverList(
              delegate: SliverChildBuilderDelegate((context, index) {
                final meta = _providers[index];
                final isActive = meta.providerId == _activeProviderId;
                final diag = _diagnostics[meta.providerId];
                final isTesting = _testingProviderId == meta.providerId;
                final outcome = _lastTestOutcome?.providerId == meta.providerId
                    ? _lastTestOutcome
                    : null;

                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: Card(
                    key: Key('provider_card_${meta.providerId}'),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              RadioGroup<String>(
                                groupValue: _activeProviderId ?? '',
                                onChanged: (value) {
                                  if (value != null) {
                                    _selectActiveProvider(value);
                                  }
                                },
                                child: Radio<String>(
                                  key: Key('provider_radio_${meta.providerId}'),
                                  value: meta.providerId,
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      meta.displayName,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _providerSubtitle(meta),
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: context
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isActive)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: context.colorScheme.primaryContainer,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    'Active'.tl,
                                    style: TextStyle(fontSize: 11),
                                  ),
                                ),
                            ],
                          ),
                          if (diag != null) ...[
                            const SizedBox(height: 6),
                            _buildDiagnosticBadge(
                              context,
                              meta.providerId,
                              diag,
                            ),
                          ],
                          if (outcome != null) ...[
                            const SizedBox(height: 8),
                            Container(
                              key: Key(
                                'test_connection_outcome_${meta.providerId}',
                              ),
                              width: double.infinity,
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: outcome.success
                                    ? context.colorScheme.primaryContainer
                                          .withValues(alpha: 0.45)
                                    : context.colorScheme.errorContainer
                                          .withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                outcome.success
                                    ? 'Test succeeded: ${outcome.sampleTranslation}'
                                    : 'Test failed: ${outcome.message}',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              OutlinedButton.icon(
                                key: Key(
                                  'test_connection_btn_${meta.providerId}',
                                ),
                                onPressed: isTesting
                                    ? null
                                    : () => _testConnection(meta),
                                icon: isTesting
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.bolt, size: 16),
                                label: Text(
                                  isTesting ? 'Testing...' : 'Test Connection',
                                ),
                              ),
                              TextButton.icon(
                                key: Key(
                                  'edit_provider_btn_${meta.providerId}',
                                ),
                                onPressed: () =>
                                    _openProviderEditor(existing: meta),
                                icon: const Icon(Icons.edit_outlined, size: 16),
                                label: Text('Edit'.tl),
                              ),
                              TextButton.icon(
                                key: Key(
                                  'delete_provider_btn_${meta.providerId}',
                                ),
                                onPressed: () => _deleteProvider(meta),
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 16,
                                ),
                                label: Text('Delete'.tl),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }, childCount: _providers.length),
            ),
          _SettingPartTitle(
            title: 'AI Organizer Settings'.tl,
            icon: Icons.auto_awesome_outlined,
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String?>(
                    key: const Key('ai_organizer_provider_dropdown'),
                    initialValue:
                        _providers.any(
                          (m) =>
                              m.providerId == _aiConfig.providerId &&
                              m.protocol ==
                                  TranslationProtocols.openAiCompatible,
                        )
                        ? _aiConfig.providerId
                        : null,
                    decoration: InputDecoration(
                      labelText: 'AI Organizer provider'.tl,
                    ),
                    items: [
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Follow active translation provider'.tl),
                      ),
                      for (final meta in _providers)
                        if (meta.protocol ==
                            TranslationProtocols.openAiCompatible)
                          DropdownMenuItem<String?>(
                            value: meta.providerId,
                            child: Text(meta.displayName),
                          ),
                    ],
                    onChanged: (v) => setState(
                      () => _aiConfig = v == null
                          ? _aiConfig.copyWith(clearProviderId: true)
                          : _aiConfig.copyWith(providerId: v),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('ai_organizer_temperature'),
                          controller: _aiTempCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Temperature'.tl,
                            helperText: 'Empty = default, 0.0-2.0'.tl,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          key: const Key('ai_organizer_max_tokens'),
                          controller: _aiMaxTokensCtrl,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Max tokens'.tl,
                            helperText: 'Empty = default, 256-32768'.tl,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          key: const Key('ai_organizer_max_items'),
                          controller: _aiMaxItemsCtrl,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Max works per request'.tl,
                            helperText: '10-200'.tl,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('ai_organizer_custom_prompt'),
                    controller: _aiPromptCtrl,
                    minLines: 2,
                    maxLines: 5,
                    decoration: InputDecoration(
                      labelText: 'Custom system prompt'.tl,
                      helperText:
                          'Appended while keeping the strict JSON contract'.tl,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('ai_organizer_memory'),
                    controller: _aiMemoryCtrl,
                    minLines: 2,
                    maxLines: 5,
                    decoration: InputDecoration(
                      labelText: 'AI organizer memory'.tl,
                      helperText:
                          'Long-term preferences: genres, grouping, naming'.tl,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      FilledButton(
                        key: const Key('ai_organizer_save'),
                        onPressed: _saveAiConfig,
                        child: Text('Save'.tl),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton(
                        key: const Key('ai_organizer_reset'),
                        onPressed: _resetAiConfig,
                        child: Text('Reset'.tl),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 32)),
        ],
      ),
    );
  }

  String _providerSubtitle(TranslationProviderMetadata meta) {
    final proto = meta.protocol;
    final target = meta.protocol == TranslationProtocols.customHttpBatch
        ? (meta.endpoint ?? meta.baseUrl ?? 'No endpoint')
        : '${meta.model.isEmpty ? "No model" : meta.model} · ${meta.endpoint ?? meta.baseUrl ?? "No URL"}';
    return '$proto · $target';
  }

  Widget _buildDiagnosticBadge(
    BuildContext context,
    String providerId,
    _ProviderDiagnostic diag,
  ) {
    final Color bg;
    final IconData icon;
    switch (diag.status) {
      case _ProviderDiagnosticStatus.ready:
        bg = context.colorScheme.primaryContainer.withValues(alpha: 0.4);
        icon = Icons.check_circle_outline;
      case _ProviderDiagnosticStatus.missingCredentials:
        bg = context.colorScheme.tertiaryContainer.withValues(alpha: 0.6);
        icon = Icons.key_off_outlined;
      case _ProviderDiagnosticStatus.incompleteConfig:
      case _ProviderDiagnosticStatus.unsupportedProtocol:
        bg = context.colorScheme.surfaceContainerHighest;
        icon = Icons.warning_amber_outlined;
      case _ProviderDiagnosticStatus.keyringError:
        bg = context.colorScheme.errorContainer;
        icon = Icons.lock_outline;
    }

    return Container(
      key: Key('provider_status_$providerId'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              diag.detail != null
                  ? '${diag.label}: ${diag.detail}'
                  : diag.label,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _TargetLanguagesMultiSelectDialog extends StatefulWidget {
  const _TargetLanguagesMultiSelectDialog({required this.initialLanguages});

  final List<String> initialLanguages;

  @override
  State<_TargetLanguagesMultiSelectDialog> createState() =>
      _TargetLanguagesMultiSelectDialogState();
}

class _TargetLanguagesMultiSelectDialogState
    extends State<_TargetLanguagesMultiSelectDialog> {
  late List<String> _selected;
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _customController = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _selected = Settings.normalizeTranslationTargetLanguages(
      widget.initialLanguages,
    );
    if (_selected.isEmpty) {
      _selected = <String>[TranslationPreferences.defaultTargetLanguage];
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _customController.dispose();
    super.dispose();
  }

  bool _containsCaseInsensitive(String code) {
    final target = code.trim().toLowerCase();
    return _selected.any((e) => e.toLowerCase() == target);
  }

  void _toggleLanguage(String code, bool enabled) {
    setState(() {
      if (enabled) {
        if (!_containsCaseInsensitive(code)) {
          _selected = <String>[..._selected, code.trim()];
        }
      } else {
        if (_selected.length <= 1) return;
        final target = code.trim().toLowerCase();
        _selected = _selected.where((e) => e.toLowerCase() != target).toList();
      }
    });
  }

  void _addCustomLanguage() {
    final trimmed = _customController.text.trim();
    if (trimmed.isEmpty) return;
    setState(() {
      if (!_containsCaseInsensitive(trimmed)) {
        _selected = <String>[..._selected, trimmed];
      }
      _customController.clear();
    });
  }

  void _moveUp(int index) {
    if (index <= 0) return;
    setState(() {
      final item = _selected.removeAt(index);
      _selected.insert(index - 1, item);
    });
  }

  void _moveDown(int index) {
    if (index >= _selected.length - 1) return;
    setState(() {
      final item = _selected.removeAt(index);
      _selected.insert(index + 1, item);
    });
  }

  @override
  Widget build(BuildContext context) {
    final lowerQuery = _query.trim().toLowerCase();
    final filtered = _kCommonTargetLanguages.where((opt) {
      if (lowerQuery.isEmpty) return true;
      return opt.code.toLowerCase().contains(lowerQuery) ||
          opt.label.toLowerCase().contains(lowerQuery);
    }).toList();

    return AlertDialog(
      title: Text('Target Languages'.tl),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const Key('target_lang_search_input'),
                controller: _searchController,
                decoration: InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  labelText: 'Search languages'.tl,
                ),
                onChanged: (val) => setState(() => _query = val),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('target_lang_custom_input'),
                      controller: _customController,
                      decoration: InputDecoration(
                        labelText: 'Custom language code (e.g. pt-BR)'.tl,
                      ),
                      onSubmitted: (_) => _addCustomLanguage(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('target_lang_custom_add_btn'),
                    onPressed: _addCustomLanguage,
                    child: Text('Add'.tl),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Selected Order (first item is primary):'.tl,
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              for (var i = 0; i < _selected.length; i++)
                Row(
                  key: Key('selected_target_row_${_selected[i]}'),
                  children: [
                    Expanded(
                      child: Text(
                        i == 0
                            ? '1. ${_selected[i]} (Primary)'
                            : '${i + 1}. ${_selected[i]}',
                      ),
                    ),
                    IconButton(
                      key: Key('target_move_up_${_selected[i]}'),
                      tooltip: 'Move up'.tl,
                      onPressed: i == 0 ? null : () => _moveUp(i),
                      icon: const Icon(Icons.arrow_upward, size: 18),
                    ),
                    IconButton(
                      key: Key('target_move_down_${_selected[i]}'),
                      tooltip: 'Move down'.tl,
                      onPressed: i == _selected.length - 1
                          ? null
                          : () => _moveDown(i),
                      icon: const Icon(Icons.arrow_downward, size: 18),
                    ),
                    IconButton(
                      key: Key('target_remove_${_selected[i]}'),
                      tooltip: 'Remove'.tl,
                      onPressed: _selected.length <= 1
                          ? null
                          : () => _toggleLanguage(_selected[i], false),
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ],
                ),
              const Divider(),
              for (final opt in filtered)
                CheckboxListTile(
                  key: Key('target_lang_checkbox_${opt.code}'),
                  dense: true,
                  title: Text(opt.label),
                  value: _containsCaseInsensitive(opt.code),
                  onChanged: (val) => _toggleLanguage(opt.code, val == true),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel'.tl),
        ),
        FilledButton(
          key: const Key('target_lang_save_btn'),
          onPressed: () => Navigator.pop(
            context,
            Settings.normalizeTranslationTargetLanguages(_selected),
          ),
          child: Text('Save'.tl),
        ),
      ],
    );
  }
}

class _HeaderDraftEntry {
  _HeaderDraftEntry({
    required this.name,
    required this.value,
    required this.isSensitive,
    required this.hasStoredSecret,
    required this.modified,
  });

  final String name;
  final String value;
  final bool isSensitive;
  final bool hasStoredSecret;
  final bool modified;
}

class _TranslationProviderEditorPage extends StatefulWidget {
  const _TranslationProviderEditorPage({
    required this.credentialStore,
    required this.providerStore,
    this.existing,
    this.preset,
  });

  final TranslationCredentialStore credentialStore;
  final TranslationProviderStore providerStore;
  final TranslationProviderMetadata? existing;
  final _ProviderPresetKind? preset;

  @override
  State<_TranslationProviderEditorPage> createState() =>
      _TranslationProviderEditorPageState();
}

class _TranslationProviderEditorPageState
    extends State<_TranslationProviderEditorPage> {
  late String _providerId;
  late String _protocol;
  late bool _isNew;
  late bool _allowUnauthenticated;
  late bool _useJsonResponseFormat;
  late bool _indexedItems;
  late String _httpMethod;
  bool _setAsActive = true;

  bool _hasSavedApiKey = false;
  bool _clearSavedApiKey = false;
  bool _apiKeyLoadingFailed = false;
  String? _credentialLoadError;

  final List<_HeaderDraftEntry> _headers = <_HeaderDraftEntry>[];
  bool _headersMutated = false;
  late Map<String, Object?> _requestParameters;
  late Map<String, Object?> _extraBodyFields;

  late final TextEditingController _displayNameCtrl;
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _endpointCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _timeoutCtrl;
  late final TextEditingController _sceneInstructionCtrl;
  late final TextEditingController _authHeaderNameCtrl;
  late final TextEditingController _authSchemeCtrl;

  // custom_http_batch mapping controllers
  late final TextEditingController _sourceLangFieldCtrl;
  late final TextEditingController _targetLangFieldCtrl;
  late final TextEditingController _textsFieldCtrl;
  late final TextEditingController _itemIndexFieldCtrl;
  late final TextEditingController _itemTextFieldCtrl;
  late final TextEditingController _respPathCtrl;
  late final TextEditingController _respItemIndexFieldCtrl;
  late final TextEditingController _respItemTextFieldCtrl;

  String? _formError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _isNew = existing == null;

    if (existing != null) {
      _providerId = existing.providerId;
      _protocol = existing.protocol == TranslationProtocols.customHttpBatch
          ? TranslationProtocols.customHttpBatch
          : TranslationProtocols.openAiCompatible;
      _allowUnauthenticated = !existing.requiresApiKey;
      _useJsonResponseFormat = existing.useJsonResponseFormat;
      _indexedItems = existing.customHttpMapping.indexedItems;
      _httpMethod = existing.customHttpMapping.method;
      _setAsActive =
          widget.providerStore.getActiveProviderId() == existing.providerId;
      _requestParameters = Map<String, Object?>.of(existing.requestParameters);
      _extraBodyFields = Map<String, Object?>.of(
        existing.customHttpMapping.extraBodyFields,
      );

      for (final entry in existing.headers.entries) {
        _headers.add(
          _HeaderDraftEntry(
            name: entry.key,
            value: entry.value,
            isSensitive: false,
            hasStoredSecret: false,
            modified: false,
          ),
        );
      }
      for (final name in existing.sensitiveHeaderNames) {
        _headers.add(
          _HeaderDraftEntry(
            name: name,
            value: '',
            isSensitive: true,
            hasStoredSecret: true,
            modified: false,
          ),
        );
      }

      _displayNameCtrl = TextEditingController(text: existing.displayName);
      _baseUrlCtrl = TextEditingController(text: existing.baseUrl ?? '');
      _endpointCtrl = TextEditingController(text: existing.endpoint ?? '');
      _modelCtrl = TextEditingController(text: existing.model);
      _apiKeyCtrl = TextEditingController();
      _timeoutCtrl = TextEditingController(text: existing.timeoutMs.toString());
      _sceneInstructionCtrl = TextEditingController(
        text: existing.sceneInstruction ?? '',
      );
      _authHeaderNameCtrl = TextEditingController(
        text: existing.authHeaderName,
      );
      _authSchemeCtrl = TextEditingController(text: existing.authScheme ?? '');

      final m = existing.customHttpMapping;
      _sourceLangFieldCtrl = TextEditingController(text: m.sourceLanguageField);
      _targetLangFieldCtrl = TextEditingController(text: m.targetLanguageField);
      _textsFieldCtrl = TextEditingController(text: m.textsField);
      _itemIndexFieldCtrl = TextEditingController(text: m.itemIndexField);
      _itemTextFieldCtrl = TextEditingController(text: m.itemTextField);
      _respPathCtrl = TextEditingController(text: m.responseTranslationsPath);
      _respItemIndexFieldCtrl = TextEditingController(
        text: m.responseItemIndexField,
      );
      _respItemTextFieldCtrl = TextEditingController(
        text: m.responseItemTextField,
      );

      _loadCredentialStatus();
    } else {
      final preset = widget.preset ?? _ProviderPresetKind.genericOpenAi;
      _providerId = 'provider_${DateTime.now().microsecondsSinceEpoch}';
      _setAsActive = widget.providerStore.listProviders().isEmpty;
      _requestParameters = <String, Object?>{};
      _extraBodyFields = <String, Object?>{};
      _apiKeyCtrl = TextEditingController();
      _sceneInstructionCtrl = TextEditingController();

      final defaultMapping = CustomHttpBatchMapping();
      _indexedItems = defaultMapping.indexedItems;
      _httpMethod = defaultMapping.method;
      _sourceLangFieldCtrl = TextEditingController(
        text: defaultMapping.sourceLanguageField,
      );
      _targetLangFieldCtrl = TextEditingController(
        text: defaultMapping.targetLanguageField,
      );
      _textsFieldCtrl = TextEditingController(text: defaultMapping.textsField);
      _itemIndexFieldCtrl = TextEditingController(
        text: defaultMapping.itemIndexField,
      );
      _itemTextFieldCtrl = TextEditingController(
        text: defaultMapping.itemTextField,
      );
      _respPathCtrl = TextEditingController(
        text: defaultMapping.responseTranslationsPath,
      );
      _respItemIndexFieldCtrl = TextEditingController(
        text: defaultMapping.responseItemIndexField,
      );
      _respItemTextFieldCtrl = TextEditingController(
        text: defaultMapping.responseItemTextField,
      );
      _authHeaderNameCtrl = TextEditingController(text: 'Authorization');
      _authSchemeCtrl = TextEditingController(text: 'Bearer');

      switch (preset) {
        case _ProviderPresetKind.geminiOpenAi:
          _protocol = TranslationProtocols.openAiCompatible;
          _displayNameCtrl = TextEditingController(
            text: 'Gemini (OpenAI Compatible)',
          );
          _baseUrlCtrl = TextEditingController(
            text: 'https://generativelanguage.googleapis.com/v1beta/openai',
          );
          _endpointCtrl = TextEditingController();
          _modelCtrl = TextEditingController(text: 'gemini-2.5-flash');
          _timeoutCtrl = TextEditingController(text: '60000');
          _allowUnauthenticated = false;
          _useJsonResponseFormat = false;
        case _ProviderPresetKind.genericOpenAi:
          _protocol = TranslationProtocols.openAiCompatible;
          _displayNameCtrl = TextEditingController(text: 'OpenAI-Compatible');
          _baseUrlCtrl = TextEditingController(text: 'https://api.openai.com');
          _endpointCtrl = TextEditingController();
          _modelCtrl = TextEditingController(text: 'gpt-4o-mini');
          _timeoutCtrl = TextEditingController(text: '60000');
          _allowUnauthenticated = false;
          _useJsonResponseFormat = false;
        case _ProviderPresetKind.customHttpBatch:
          _protocol = TranslationProtocols.customHttpBatch;
          _displayNameCtrl = TextEditingController(
            text: 'Custom HTTP Batch Translator',
          );
          _baseUrlCtrl = TextEditingController();
          _endpointCtrl = TextEditingController();
          _modelCtrl = TextEditingController();
          _timeoutCtrl = TextEditingController(text: '30000');
          _allowUnauthenticated = true;
          _useJsonResponseFormat = false;
      }
    }
  }

  Future<void> _loadCredentialStatus() async {
    try {
      final creds = await widget.credentialStore.readCredentials(_providerId);
      if (!mounted) return;
      setState(() {
        _hasSavedApiKey = creds.hasApiKey;
        _apiKeyLoadingFailed = false;
        _credentialLoadError = null;
      });
    } on TranslationCredentialStorageException catch (e) {
      if (!mounted) return;
      setState(() {
        _apiKeyLoadingFailed = true;
        _credentialLoadError = LogSanitizer.redact(e.message);
      });
    }
  }

  @override
  void dispose() {
    _displayNameCtrl.dispose();
    _baseUrlCtrl.dispose();
    _endpointCtrl.dispose();
    _modelCtrl.dispose();
    _apiKeyCtrl.dispose();
    _timeoutCtrl.dispose();
    _sceneInstructionCtrl.dispose();
    _authHeaderNameCtrl.dispose();
    _authSchemeCtrl.dispose();
    _sourceLangFieldCtrl.dispose();
    _targetLangFieldCtrl.dispose();
    _textsFieldCtrl.dispose();
    _itemIndexFieldCtrl.dispose();
    _itemTextFieldCtrl.dispose();
    _respPathCtrl.dispose();
    _respItemIndexFieldCtrl.dispose();
    _respItemTextFieldCtrl.dispose();
    super.dispose();
  }

  Future<void> _addOrEditHeader({
    _HeaderDraftEntry? editing,
    int? index,
  }) async {
    final saved = await showDialog<_HeaderDraftEntry>(
      context: context,
      builder: (_) => _HeaderEditorDialog(
        editing: editing,
        existingHeaders: _headers,
        editingIndex: index,
      ),
    );

    if (saved == null) return;
    setState(() {
      if (index != null) {
        final prev = _headers[index];
        if (prev.isSensitive != saved.isSensitive || saved.modified) {
          _headersMutated = true;
        }
        _headers[index] = saved;
      } else {
        if (saved.isSensitive) {
          _headersMutated = true;
        }
        _headers.add(saved);
      }
    });
  }

  void _deleteHeader(int index) {
    setState(() {
      final removed = _headers.removeAt(index);
      if (removed.isSensitive || removed.hasStoredSecret) {
        _headersMutated = true;
      }
    });
  }

  Future<void> _addOrEditKeyValueParam({
    required Map<String, Object?> target,
    required String title,
  }) async {
    final added = await showDialog<MapEntry<String, Object?>>(
      context: context,
      builder: (_) => _KeyValueParamDialog(title: title),
    );
    if (added != null) {
      setState(() => target[added.key] = added.value);
    }
  }

  Future<void> _save() async {
    final displayName = _displayNameCtrl.text.trim();
    if (displayName.isEmpty) {
      setState(() => _formError = 'Display name is required.'.tl);
      return;
    }

    final timeoutMs = int.tryParse(_timeoutCtrl.text.trim()) ?? 60000;
    if (timeoutMs <= 0) {
      setState(() => _formError = 'Timeout must be a positive integer.'.tl);
      return;
    }

    setState(() {
      _formError = null;
      _saving = true;
    });

    try {
      final rawHeaderMap = <String, String>{};
      final explicitSensitiveNames = <String>[];
      final pendingSensitiveEntries = <_HeaderDraftEntry>[];

      for (final item in _headers) {
        final name = item.name.trim();
        if (name.isEmpty) continue;
        if (item.isSensitive || isSensitiveTranslationHeader(name)) {
          explicitSensitiveNames.add(name);
          pendingSensitiveEntries.add(item);
        } else {
          rawHeaderMap[name] = item.value;
        }
      }

      final split = splitTranslationHeaders(
        rawHeaderMap,
        explicitSensitiveHeaders: explicitSensitiveNames,
      );

      final CredentialValuePatch<String> apiKeyPatch;
      final enteredKey = _apiKeyCtrl.text.trim();
      if (_clearSavedApiKey) {
        apiKeyPatch = const CredentialValuePatch<String>.clear();
      } else if (enteredKey.isNotEmpty) {
        apiKeyPatch = CredentialValuePatch<String>.set(enteredKey);
      } else {
        apiKeyPatch = const CredentialValuePatch<String>.keep();
      }

      final CredentialValuePatch<Map<String, String>> sensitiveHeadersPatch;
      if (!_headersMutated) {
        sensitiveHeadersPatch =
            const CredentialValuePatch<Map<String, String>>.keep();
      } else if (pendingSensitiveEntries.isEmpty) {
        sensitiveHeadersPatch =
            const CredentialValuePatch<Map<String, String>>.clear();
      } else {
        final nextSensitiveMap = <String, String>{};
        final needsExistingRead = pendingSensitiveEntries.any(
          (e) => e.hasStoredSecret && e.value.trim().isEmpty,
        );
        TranslationProviderCredentials? existingCreds;
        if (needsExistingRead) {
          existingCreds = await widget.credentialStore.readCredentials(
            _providerId,
          );
        }
        for (final entry in pendingSensitiveEntries) {
          final v = entry.value.trim();
          if (v.isNotEmpty) {
            nextSensitiveMap[entry.name] = v;
          } else if (existingCreds != null) {
            final prevVal = existingCreds.headerValueCaseInsensitive(
              entry.name,
            );
            if (prevVal != null && prevVal.trim().isNotEmpty) {
              nextSensitiveMap[entry.name] = prevVal;
            }
          }
        }
        sensitiveHeadersPatch = nextSensitiveMap.isEmpty
            ? const CredentialValuePatch<Map<String, String>>.clear()
            : CredentialValuePatch<Map<String, String>>.set(nextSensitiveMap);
      }

      final baseCaps = _protocol == TranslationProtocols.customHttpBatch
          ? (widget.existing?.protocol == TranslationProtocols.customHttpBatch
                ? widget.existing!.capabilities
                : TranslationProviderCapabilities.customHttpBatchDefault)
          : (widget.existing?.protocol == TranslationProtocols.openAiCompatible
                ? widget.existing!.capabilities
                : TranslationProviderCapabilities.openAiCompatibleDefault);

      final capabilities = baseCaps.copyWith(
        supportsUnauthenticatedRequests: _allowUnauthenticated,
        supportsStructuredJsonOutput:
            _protocol == TranslationProtocols.openAiCompatible
            ? _useJsonResponseFormat
            : false,
      );

      final mapping = CustomHttpBatchMapping(
        method: _httpMethod,
        sourceLanguageField: _sourceLangFieldCtrl.text.trim(),
        targetLanguageField: _targetLangFieldCtrl.text.trim(),
        textsField: _textsFieldCtrl.text.trim(),
        indexedItems: _indexedItems,
        itemIndexField: _itemIndexFieldCtrl.text.trim(),
        itemTextField: _itemTextFieldCtrl.text.trim(),
        responseTranslationsPath: _respPathCtrl.text.trim(),
        responseItemIndexField: _respItemIndexFieldCtrl.text.trim(),
        responseItemTextField: _respItemTextFieldCtrl.text.trim(),
        extraBodyFields: _extraBodyFields,
      );

      final metadata = TranslationProviderMetadata(
        providerId: _providerId,
        displayName: displayName,
        protocol: _protocol,
        baseUrl: _baseUrlCtrl.text,
        endpoint: _endpointCtrl.text,
        model: _protocol == TranslationProtocols.openAiCompatible
            ? _modelCtrl.text
            : '',
        authHeaderName: _protocol == TranslationProtocols.customHttpBatch
            ? _authHeaderNameCtrl.text
            : 'Authorization',
        authScheme: _protocol == TranslationProtocols.customHttpBatch
            ? _authSchemeCtrl.text
            : 'Bearer',
        headers: split.nonSensitiveHeaders,
        sensitiveHeaderNames: split.sensitiveHeaderNames,
        timeoutMs: timeoutMs,
        requestParameters: _protocol == TranslationProtocols.openAiCompatible
            ? _requestParameters
            : const <String, Object?>{},
        sceneInstruction: _protocol == TranslationProtocols.openAiCompatible
            ? _sceneInstructionCtrl.text
            : null,
        useJsonResponseFormat:
            _protocol == TranslationProtocols.openAiCompatible &&
            _useJsonResponseFormat,
        customHttpMapping: mapping,
        capabilities: capabilities,
        requiresApiKey: !_allowUnauthenticated,
      );

      await widget.providerStore.saveProvider(
        metadata,
        credentialPatch: TranslationCredentialPatch(
          apiKey: apiKeyPatch,
          sensitiveHeaders: sensitiveHeadersPatch,
        ),
        setAsActive: _setAsActive,
      );

      if (!mounted) return;
      Navigator.pop(context, true);
    } on TranslationCredentialStorageException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _formError =
            'Keyring storage failed (${LogSanitizer.redact(e.message)}). '
            'Unlock Secret Service and retry; credentials are never downgraded to plaintext.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _formError = LogSanitizer.redact('Failed to save provider: $e');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOpenAi = _protocol == TranslationProtocols.openAiCompatible;
    return Scaffold(
      appBar: Appbar(
        title: Text(_isNew ? 'Add Provider' : 'Edit Provider'),
        actions: [
          TextButton(
            key: const Key('provider_editor_save_btn'),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving...' : 'Save'.tl),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_formError != null)
            Card(
              key: const Key('provider_editor_error_banner'),
              color: context.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_formError!),
              ),
            ),
          if (_apiKeyLoadingFailed && _credentialLoadError != null)
            Card(
              color: context.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'Keyring read failed: $_credentialLoadError. Leaving API key blank will keep existing state if available.',
                ),
              ),
            ),
          TextField(
            key: const Key('provider_display_name_input'),
            controller: _displayNameCtrl,
            decoration: InputDecoration(labelText: 'Display Name *'.tl),
          ),
          const SizedBox(height: 12),
          Text('Protocol'.tl, style: TextStyle(fontWeight: FontWeight.w600)),
          RadioGroup<String>(
            groupValue: _protocol,
            onChanged: (v) {
              if (v != null) setState(() => _protocol = v);
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<String>(
                  key: Key('protocol_radio_openai'),
                  title: Text('OpenAI-Compatible (/chat/completions)'.tl),
                  value: TranslationProtocols.openAiCompatible,
                ),
                RadioListTile<String>(
                  key: Key('protocol_radio_custom_http'),
                  title: Text('Custom HTTP Batch'.tl),
                  value: TranslationProtocols.customHttpBatch,
                ),
              ],
            ),
          ),
          SwitchListTile(
            key: const Key('provider_set_active_switch'),
            title: Text('Set as Active Provider'.tl),
            value: _setAsActive,
            onChanged: (v) => setState(() => _setAsActive = v),
          ),
          const Divider(),
          if (isOpenAi) ...[
            TextField(
              key: const Key('provider_base_url_input'),
              controller: _baseUrlCtrl,
              decoration: InputDecoration(
                labelText: 'Base URL (e.g. https://api.openai.com)'.tl,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('provider_endpoint_input'),
              controller: _endpointCtrl,
              decoration: InputDecoration(
                labelText: 'Explicit Endpoint URL (optional override)'.tl,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('provider_model_input'),
              controller: _modelCtrl,
              decoration: InputDecoration(labelText: 'Model *'.tl),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              key: const Key('provider_json_mode_switch'),
              title: Text('Use Structured JSON Response Format'.tl),
              subtitle: Text(
                'Sends response_format: {"type": "json_object"} when enabled.'
                    .tl,
              ),
              value: _useJsonResponseFormat,
              onChanged: (v) => setState(() => _useJsonResponseFormat = v),
            ),
            TextField(
              key: const Key('provider_scene_instruction_input'),
              controller: _sceneInstructionCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: 'Scene Instruction (optional)'.tl,
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.info_outline),
              title: Text('Authentication Header'.tl),
              subtitle: Text(
                'OpenAI-Compatible always uses Authorization: Bearer <apiKey>.'
                    .tl,
              ),
            ),
          ] else ...[
            TextField(
              key: const Key('provider_endpoint_input'),
              controller: _endpointCtrl,
              decoration: InputDecoration(
                labelText: 'Endpoint URL * (HTTP/HTTPS)'.tl,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('provider_auth_header_name_input'),
              controller: _authHeaderNameCtrl,
              decoration: InputDecoration(
                labelText: 'Auth Header Name (default Authorization)'.tl,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('provider_auth_scheme_input'),
              controller: _authSchemeCtrl,
              decoration: InputDecoration(
                labelText:
                    'Auth Scheme (e.g. Bearer, leave empty for raw key)'.tl,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Custom HTTP Batch Mapping'.tl,
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('HTTP Method'.tl),
              trailing: DropdownButton<String>(
                key: const Key('custom_http_method_dropdown'),
                value: <String>{'POST', 'PUT', 'PATCH'}.contains(_httpMethod)
                    ? _httpMethod
                    : 'POST',
                items: const <String>['POST', 'PUT', 'PATCH']
                    .map(
                      (m) => DropdownMenuItem<String>(value: m, child: Text(m)),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _httpMethod = v);
                },
              ),
            ),
            TextField(
              key: const Key('custom_http_source_field_input'),
              controller: _sourceLangFieldCtrl,
              decoration: InputDecoration(
                labelText: 'Source Language Field *'.tl,
              ),
            ),
            TextField(
              key: const Key('custom_http_target_field_input'),
              controller: _targetLangFieldCtrl,
              decoration: InputDecoration(
                labelText: 'Target Language Field *'.tl,
              ),
            ),
            TextField(
              key: const Key('custom_http_texts_field_input'),
              controller: _textsFieldCtrl,
              decoration: InputDecoration(labelText: 'Texts Field *'.tl),
            ),
            SwitchListTile(
              key: const Key('custom_http_indexed_items_switch'),
              contentPadding: EdgeInsets.zero,
              title: Text('Indexed Request Items'.tl),
              value: _indexedItems,
              onChanged: (v) => setState(() => _indexedItems = v),
            ),
            if (_indexedItems) ...[
              TextField(
                controller: _itemIndexFieldCtrl,
                decoration: InputDecoration(labelText: 'Item Index Field'.tl),
              ),
              TextField(
                controller: _itemTextFieldCtrl,
                decoration: InputDecoration(labelText: 'Item Text Field'.tl),
              ),
            ],
            TextField(
              controller: _respPathCtrl,
              decoration: InputDecoration(
                labelText: 'Response Translations Path (empty for root)'.tl,
              ),
            ),
            TextField(
              controller: _respItemIndexFieldCtrl,
              decoration: InputDecoration(
                labelText: 'Response Item Index Field'.tl,
              ),
            ),
            TextField(
              key: const Key('custom_http_resp_text_field_input'),
              controller: _respItemTextFieldCtrl,
              decoration: InputDecoration(
                labelText: 'Response Item Text Field *'.tl,
              ),
            ),
          ],
          const SizedBox(height: 8),
          TextField(
            key: const Key('provider_timeout_input'),
            controller: _timeoutCtrl,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: 'Timeout (ms)'.tl),
          ),
          const Divider(),
          SwitchListTile(
            key: const Key('provider_unauth_switch'),
            contentPadding: EdgeInsets.zero,
            title: Text('Allow Unauthenticated Requests (No API Key)'.tl),
            value: _allowUnauthenticated,
            onChanged: (v) => setState(() => _allowUnauthenticated = v),
          ),
          TextField(
            key: const Key('provider_api_key_input'),
            controller: _apiKeyCtrl,
            obscureText: true,
            enabled: !_clearSavedApiKey,
            decoration: InputDecoration(
              labelText: 'API Key (never shown once saved)'.tl,
              helperText: _clearSavedApiKey
                  ? 'Saved API Key will be cleared on save.'
                  : (_hasSavedApiKey
                        ? 'Key is saved in keyring. Leave blank to keep unchanged.'
                        : 'Enter API key to store in secure keyring.'),
            ),
            onChanged: (val) {
              if (_clearSavedApiKey && val.isNotEmpty) {
                setState(() => _clearSavedApiKey = false);
              }
            },
          ),
          if (_hasSavedApiKey || _clearSavedApiKey)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('clear_api_key_btn'),
                onPressed: () {
                  setState(() {
                    _clearSavedApiKey = !_clearSavedApiKey;
                    if (_clearSavedApiKey) {
                      _apiKeyCtrl.clear();
                    }
                  });
                },
                child: Text(
                  _clearSavedApiKey
                      ? 'Undo Clear API Key'
                      : 'Clear Saved API Key',
                ),
              ),
            ),
          const Divider(),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Additional HTTP Headers'.tl,
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              TextButton.icon(
                key: const Key('add_header_btn'),
                onPressed: () => _addOrEditHeader(),
                icon: const Icon(Icons.add, size: 18),
                label: Text('Add'.tl),
              ),
            ],
          ),
          if (_headers.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('No custom headers configured.'.tl),
            )
          else
            for (var i = 0; i < _headers.length; i++)
              ListTile(
                key: Key('header_row_${_headers[i].name}'),
                contentPadding: EdgeInsets.zero,
                title: Text(_headers[i].name),
                subtitle: Text(
                  _headers[i].isSensitive
                      ? (_headers[i].hasStoredSecret &&
                                _headers[i].value.isEmpty
                            ? '•••••• (Stored in keyring)'
                            : '•••••• (Sensitive — stored in keyring)')
                      : _headers[i].value,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: Key('edit_header_btn_${_headers[i].name}'),
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () =>
                          _addOrEditHeader(editing: _headers[i], index: i),
                    ),
                    IconButton(
                      key: Key('delete_header_btn_${_headers[i].name}'),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      onPressed: () => _deleteHeader(i),
                    ),
                  ],
                ),
              ),
          const Divider(),
          Row(
            children: [
              Expanded(
                child: Text(
                  isOpenAi ? 'Request Parameters' : 'Extra Body Fields',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              TextButton.icon(
                onPressed: () => _addOrEditKeyValueParam(
                  target: isOpenAi ? _requestParameters : _extraBodyFields,
                  title: isOpenAi
                      ? 'Add Request Parameter'
                      : 'Add Extra Body Field',
                ),
                icon: const Icon(Icons.add, size: 18),
                label: Text('Add'.tl),
              ),
            ],
          ),
          for (final entry
              in (isOpenAi ? _requestParameters : _extraBodyFields).entries)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(entry.key),
              subtitle: Text(jsonEncode(entry.value)),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () {
                  setState(() {
                    if (isOpenAi) {
                      _requestParameters.remove(entry.key);
                    } else {
                      _extraBodyFields.remove(entry.key);
                    }
                  });
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _SourceLanguageDialog extends StatefulWidget {
  const _SourceLanguageDialog({required this.initialLanguage});

  final String initialLanguage;

  @override
  State<_SourceLanguageDialog> createState() => _SourceLanguageDialogState();
}

class _SourceLanguageDialogState extends State<_SourceLanguageDialog> {
  late String _choice;
  final TextEditingController _customController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _choice = widget.initialLanguage;
  }

  @override
  void dispose() {
    _customController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Source Language'.tl),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Select a single source language (auto-detection is not enabled).'
                    .tl,
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              RadioGroup<String>(
                groupValue: _choice,
                onChanged: (v) {
                  if (v != null) {
                    setState(() {
                      _choice = v;
                      _customController.clear();
                    });
                  }
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final option in _kCommonSourceLanguages)
                      RadioListTile<String>(
                        dense: true,
                        value: option.code,
                        title: Text(option.label),
                      ),
                  ],
                ),
              ),
              const Divider(),
              TextField(
                key: const Key('translation_custom_source_lang_input'),
                controller: _customController,
                decoration: InputDecoration(
                  labelText: 'Custom language code (e.g. en, ja, ko)'.tl,
                ),
                onChanged: (val) {
                  final trimmed = val.trim();
                  if (trimmed.isNotEmpty) {
                    setState(() => _choice = trimmed);
                  }
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel'.tl),
        ),
        FilledButton(
          key: const Key('translation_source_lang_save_btn'),
          onPressed: () {
            final custom = _customController.text.trim();
            final result = custom.isNotEmpty ? custom : _choice;
            Navigator.pop(context, result);
          },
          child: Text('OK'.tl),
        ),
      ],
    );
  }
}

class _HeaderEditorDialog extends StatefulWidget {
  const _HeaderEditorDialog({
    required this.editing,
    required this.existingHeaders,
    required this.editingIndex,
  });

  final _HeaderDraftEntry? editing;
  final List<_HeaderDraftEntry> existingHeaders;
  final int? editingIndex;

  @override
  State<_HeaderEditorDialog> createState() => _HeaderEditorDialogState();
}

class _HeaderEditorDialogState extends State<_HeaderEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _valueCtrl;
  late bool _forceSensitive;
  String? _dialogError;

  @override
  void initState() {
    super.initState();
    final editing = widget.editing;
    _nameCtrl = TextEditingController(text: editing?.name ?? '');
    _valueCtrl = TextEditingController(
      text: (editing != null && !editing.isSensitive) ? editing.value : '',
    );
    _forceSensitive = editing?.isSensitive ?? false;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _valueCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.editing;
    final detectedSensitive =
        _forceSensitive || isSensitiveTranslationHeader(_nameCtrl.text);
    return AlertDialog(
      title: Text(editing == null ? 'Add HTTP Header' : 'Edit Header'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('header_name_input'),
              controller: _nameCtrl,
              decoration: InputDecoration(labelText: 'Header Name'.tl),
              onChanged: (_) => setState(() => _dialogError = null),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('header_value_input'),
              controller: _valueCtrl,
              obscureText: detectedSensitive,
              decoration: InputDecoration(
                labelText: (editing != null && editing.hasStoredSecret)
                    ? 'Header Value (leave blank to keep stored secret)'
                    : 'Header Value',
              ),
              onChanged: (_) => setState(() => _dialogError = null),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              key: const Key('header_sensitive_switch'),
              contentPadding: EdgeInsets.zero,
              title: Text('Store value in secure keyring'.tl),
              value: detectedSensitive,
              onChanged: isSensitiveTranslationHeader(_nameCtrl.text)
                  ? null
                  : (val) => setState(() => _forceSensitive = val),
            ),
            if (_dialogError != null)
              Text(
                _dialogError!,
                style: TextStyle(
                  color: context.colorScheme.error,
                  fontSize: 12,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel'.tl),
        ),
        FilledButton(
          key: const Key('header_dialog_save_btn'),
          onPressed: () {
            final name = _nameCtrl.text.trim();
            final value = _valueCtrl.text;
            if (name.isEmpty) {
              setState(
                () => _dialogError = 'Header name must not be empty.'.tl,
              );
              return;
            }
            final lower = name.toLowerCase();
            for (var i = 0; i < widget.existingHeaders.length; i++) {
              if (i == widget.editingIndex) continue;
              if (widget.existingHeaders[i].name.trim().toLowerCase() ==
                  lower) {
                setState(() => _dialogError = 'Duplicate header "$name".');
                return;
              }
            }
            final isSens =
                _forceSensitive || isSensitiveTranslationHeader(name);
            final canKeepBlank =
                editing != null &&
                editing.hasStoredSecret &&
                isSens &&
                value.trim().isEmpty;
            if (!canKeepBlank && value.trim().isEmpty) {
              setState(
                () => _dialogError = 'Header value must not be empty.'.tl,
              );
              return;
            }
            Navigator.pop(
              context,
              _HeaderDraftEntry(
                name: name,
                value: isSens ? value.trim() : value,
                isSensitive: isSens,
                hasStoredSecret: canKeepBlank,
                modified: !canKeepBlank,
              ),
            );
          },
          child: Text('OK'.tl),
        ),
      ],
    );
  }
}

class _KeyValueParamDialog extends StatefulWidget {
  const _KeyValueParamDialog({required this.title});

  final String title;

  @override
  State<_KeyValueParamDialog> createState() => _KeyValueParamDialogState();
}

class _KeyValueParamDialogState extends State<_KeyValueParamDialog> {
  final TextEditingController _keyCtrl = TextEditingController();
  final TextEditingController _valueCtrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _keyCtrl.dispose();
    _valueCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _keyCtrl,
            decoration: InputDecoration(labelText: 'Key'.tl),
            onChanged: (_) => setState(() => _error = null),
          ),
          TextField(
            controller: _valueCtrl,
            decoration: InputDecoration(labelText: 'Value (JSON or string)'.tl),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _error!,
                style: TextStyle(color: context.colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel'.tl),
        ),
        FilledButton(
          onPressed: () {
            final k = _keyCtrl.text.trim();
            final lower = k.toLowerCase();
            if (k.isEmpty) {
              setState(() => _error = 'Key must not be empty.'.tl);
              return;
            }
            if (lower != 'max_tokens' &&
                lower != 'max_completion_tokens' &&
                (lower == 'apikey' ||
                    lower == 'api_key' ||
                    lower.contains('secret') ||
                    lower.contains('password') ||
                    lower.contains('token'))) {
              setState(
                () => _error = 'Secret keys are not allowed in metadata.'.tl,
              );
              return;
            }
            final rawVal = _valueCtrl.text.trim();
            Object? parsedVal = rawVal;
            try {
              parsedVal = jsonDecode(rawVal);
            } catch (_) {
              parsedVal = rawVal;
            }
            Navigator.pop(context, MapEntry(k, parsedVal));
          },
          child: Text('Add'.tl),
        ),
      ],
    );
  }
}
