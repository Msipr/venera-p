import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:venera/foundation/image_processing/image_processing_engine.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';

import 'collab_protocol.dart';

class CollabServerStatus {
  const CollabServerStatus({
    this.isRunning = false,
    this.port = 0,
    this.localAddresses = const [],
    this.processedCount = 0,
    this.queuedCount = 0,
    this.activeCount = 0,
    this.connectedClients = 0,
    this.lastError,
  });

  final bool isRunning;
  final int port;
  final List<String> localAddresses;
  final int processedCount;
  final int queuedCount;
  final int activeCount;
  final int connectedClients;
  final String? lastError;

  CollabServerStatus copyWith({
    bool? isRunning,
    int? port,
    List<String>? localAddresses,
    int? processedCount,
    int? queuedCount,
    int? activeCount,
    int? connectedClients,
    String? lastError,
    bool clearError = false,
  }) {
    return CollabServerStatus(
      isRunning: isRunning ?? this.isRunning,
      port: port ?? this.port,
      localAddresses: localAddresses ?? this.localAddresses,
      processedCount: processedCount ?? this.processedCount,
      queuedCount: queuedCount ?? this.queuedCount,
      activeCount: activeCount ?? this.activeCount,
      connectedClients: connectedClients ?? this.connectedClients,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

class _ServerProcessTask {
  _ServerProcessTask({
    required this.requestId,
    required this.epoch,
    required this.clientId,
    required this.payload,
    required this.rawBytes,
    required this.cancelToken,
    required this.completer,
    required this.sequence,
  });

  final String requestId;
  final int epoch;
  final String clientId;
  final ProcessPageRequestPayload payload;
  final Uint8List rawBytes;
  final ProcessingCancelToken cancelToken;
  final Completer<LogicalPageResult> completer;
  final int sequence;
}

/// Desktop LAN image processing server (Mode A: processing server).
///
/// Receives `ProcessPage` & `SyncProfile` requests from e-ink / client readers,
/// runs the shared [ImageProcessingEngine], and returns `TransferResult` without
/// ever pushing page-turn commands or interfering with client reading state.
class CollabServer {
  CollabServer({
    ImageProcessingEngine? engine,
    this.maxConcurrent = 2,
    this.serverName = 'Venera-P Desktop',
  }) : _engine = engine ?? ImageProcessingEngine.instance;

  static CollabServer? _instance;
  static CollabServer get instance => _instance ??= CollabServer();

  final ImageProcessingEngine _engine;
  final int maxConcurrent;
  final String serverName;

  final ValueNotifier<CollabServerStatus> statusNotifier = ValueNotifier(
    const CollabServerStatus(),
  );

  HttpServer? _httpServer;
  String _pairingToken = '';
  ImageProcessingRecipe _activeRecipe = ImageProcessingRecipe.passthrough;
  ImageProcessingRecipe Function()? _recipeReader;

  final Set<WebSocket> _wsClients = {};
  final Map<String, DateTime> _recentHttpClients = {};
  final List<_ServerProcessTask> _queue = [];
  final Set<_ServerProcessTask> _inFlight = {};
  int _activeWorkers = 0;
  int _processedCount = 0;
  int _seq = 0;

  CollabServerStatus get status => statusNotifier.value;
  bool get isRunning => _httpServer != null;
  int get port => _httpServer?.port ?? 0;

  ImageProcessingRecipe get activeRecipe =>
      _recipeReader != null ? _recipeReader!() : _activeRecipe;

  void updateActiveRecipe(ImageProcessingRecipe recipe) {
    _activeRecipe = recipe.normalized();
    _recipeReader = null;
    _broadcastWsProfile();
  }

  void bindRecipeReader(ImageProcessingRecipe Function()? reader) {
    _recipeReader = reader;
  }

  static Future<List<String>> discoverLocalIpv4Addresses() async {
    final result = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && addr.address.isNotEmpty) {
            result.add(addr.address);
          }
        }
      }
    } catch (_) {}
    return result;
  }

  Future<void> start({
    int port = 18765,
    String pairingToken = '',
    InternetAddress? bindAddress,
    ImageProcessingRecipe? initialRecipe,
  }) async {
    if (_httpServer != null) {
      if (_httpServer!.port == port && port != 0) {
        _pairingToken = pairingToken;
        if (initialRecipe != null) {
          _activeRecipe = initialRecipe.normalized();
        }
        return;
      }
      await stop();
    }
    _pairingToken = pairingToken.trim();
    if (initialRecipe != null) {
      _activeRecipe = initialRecipe.normalized();
    }
    try {
      final server = await HttpServer.bind(
        bindAddress ?? InternetAddress.anyIPv4,
        port,
        shared: false,
      );
      _httpServer = server;
      final addrs = await discoverLocalIpv4Addresses();
      server.listen(
        _handleHttpRequest,
        onError: (Object err) {
          _updateStatus(lastError: err.toString());
        },
      );
      statusNotifier.value = CollabServerStatus(
        isRunning: true,
        port: server.port,
        localAddresses: addrs,
        processedCount: _processedCount,
        queuedCount: _queue.length,
        activeCount: _inFlight.length,
        connectedClients: _countConnectedClients(),
      );
    } catch (e) {
      statusNotifier.value = statusNotifier.value.copyWith(
        isRunning: false,
        lastError: e.toString(),
      );
      rethrow;
    }
  }

  Future<void> stop() async {
    final server = _httpServer;
    _httpServer = null;
    for (final task in List<_ServerProcessTask>.of(_queue)) {
      task.cancelToken.cancel();
      if (!task.completer.isCompleted) {
        task.completer.completeError(
          const ProcessingCancelledException('Server stopped'),
        );
      }
    }
    _queue.clear();
    for (final task in List<_ServerProcessTask>.of(_inFlight)) {
      task.cancelToken.cancel();
      if (!task.completer.isCompleted) {
        task.completer.completeError(
          const ProcessingCancelledException('Server stopped'),
        );
      }
    }
    _inFlight.clear();
    for (final ws in List<WebSocket>.of(_wsClients)) {
      try {
        await ws.close();
      } catch (_) {}
    }
    _wsClients.clear();
    _recentHttpClients.clear();
    if (server != null) {
      try {
        await server.close(force: true);
      } catch (_) {}
    }
    statusNotifier.value = CollabServerStatus(
      isRunning: false,
      port: 0,
      localAddresses: const [],
      processedCount: _processedCount,
    );
  }

  int _countConnectedClients() {
    final cutoff = DateTime.now().subtract(const Duration(seconds: 30));
    _recentHttpClients.removeWhere((_, ts) => ts.isBefore(cutoff));
    return _wsClients.length + _recentHttpClients.length;
  }

  void _recordHttpClient(HttpRequest request) {
    final cid = request.headers.value('X-Venera-Client-Id') ??
        request.connectionInfo?.remoteAddress.address ??
        'client';
    _recentHttpClients[cid] = DateTime.now();
  }

  void _updateStatus({String? lastError, bool clearError = false}) {
    statusNotifier.value = statusNotifier.value.copyWith(
      isRunning: _httpServer != null,
      port: _httpServer?.port ?? 0,
      processedCount: _processedCount,
      queuedCount: _queue.length,
      activeCount: _inFlight.length,
      connectedClients: _countConnectedClients(),
      lastError: lastError,
      clearError: clearError,
    );
  }

  bool _isAuthorized(HttpRequest request) {
    if (_pairingToken.isEmpty) return true;
    final token = request.headers.value('X-Venera-Token') ??
        request.uri.queryParameters['token'] ??
        '';
    return token == _pairingToken;
  }

  Future<void> _handleHttpRequest(HttpRequest request) async {
    if (!_isAuthorized(request)) {
      request.response.statusCode = HttpStatus.unauthorized;
      request.response.write(jsonEncode({'error': 'Unauthorized'}));
      await request.response.close();
      return;
    }

    _recordHttpClient(request);
    final path = request.uri.path;
    try {
      if (path == '/ws' && WebSocketTransformer.isUpgradeRequest(request)) {
        final ws = await WebSocketTransformer.upgrade(request);
        _handleWebSocket(ws);
        return;
      }
      if (request.method == 'GET' && path == '/health') {
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'ok': true,
            'serverName': serverName,
            'role': CollabRole.processingServer.wireName,
            'protocolVersion': 1,
            'processedCount': _processedCount,
            'queuedCount': _queue.length,
            'activeCount': _inFlight.length,
            'connectedClients': _countConnectedClients(),
            'capabilities': const ['process_page', 'sync_profile', 'cancel_task'],
            'reservedControlMessages': const [
              'OpenComic',
              'OpenChapter',
              'NavigatePage',
              'SyncReadingState',
            ],
          }),
        );
        await request.response.close();
        _updateStatus(clearError: true);
        return;
      }

      if (request.method == 'GET' && path == '/profile') {
        final payload = SyncProfilePayload(
          profileId: activeRecipe.cacheKey,
          recipe: activeRecipe,
          serverName: serverName,
          role: CollabRole.processingServer,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        );
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(payload.toJson()));
        await request.response.close();
        _updateStatus(clearError: true);
        return;
      }

      if (request.method == 'POST' && path == '/profile') {
        final body = await utf8.decoder.bind(request).join();
        final decoded = jsonDecode(body);
        if (decoded is Map) {
          final sync = SyncProfilePayload.fromJson(
            Map<String, dynamic>.from(decoded),
          );
          updateActiveRecipe(sync.recipe);
        }
        final responsePayload = SyncProfilePayload(
          profileId: activeRecipe.cacheKey,
          recipe: activeRecipe,
          serverName: serverName,
          role: CollabRole.processingServer,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        );
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(responsePayload.toJson()));
        await request.response.close();
        _updateStatus(clearError: true);
        return;
      }

      if (request.method == 'POST' && path == '/cancel') {
        final body = await utf8.decoder.bind(request).join();
        final decoded = body.isEmpty ? const {} : jsonDecode(body);
        final requestId = decoded is Map ? decoded['requestId']?.toString() : null;
        final minEpoch =
            decoded is Map ? (decoded['minEpoch'] as num?)?.toInt() : null;
        final clientId = decoded is Map ? decoded['clientId']?.toString() : null;
        final cancelled = _cancelMatchingTasks(
          requestId: requestId,
          minEpoch: minEpoch,
          clientId: clientId,
        );
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'ok': true, 'cancelled': cancelled}));
        await request.response.close();
        return;
      }

      if (request.method == 'POST' && path == '/process-page') {
        await _handleProcessPageHttp(request);
        return;
      }

      request.response.statusCode = HttpStatus.notFound;
      request.response.write(jsonEncode({'error': 'Not found'}));
      await request.response.close();
    } catch (e) {
      _updateStatus(lastError: e.toString());
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        request.response.write(jsonEncode({'error': e.toString()}));
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> _handleProcessPageHttp(HttpRequest request) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in request) {
      builder.add(chunk);
    }
    final frameBytes = builder.takeBytes();
    final frame = CollabFrameCodec.decode(frameBytes);
    if (frame.envelope.type != CollabMessageType.processPage) {
      request.response.statusCode = HttpStatus.badRequest;
      request.response.write(jsonEncode({'error': 'Expected ProcessPage'}));
      await request.response.close();
      return;
    }

    final reqPayload = ProcessPageRequestPayload.fromJson(frame.envelope.payload);
    final cancelToken = ProcessingCancelToken();
    try {
      final result = await _enqueueProcessTask(
        requestId: frame.envelope.requestId,
        epoch: frame.envelope.epoch,
        clientId: reqPayload.clientId,
        payload: reqPayload,
        rawBytes: frame.binaryPayload,
        cancelToken: cancelToken,
      );

      final transfer = TransferResultPayload(
        logicalPageId: reqPayload.page.logicalPageId,
        appliedRecipeKey: result.appliedRecipeKey,
        width: result.width,
        height: result.height,
        isCropped: result.isCropped,
        elapsedMs: result.elapsedMs,
        ok: true,
      );
      final respFrame = CollabFrameCodec.encode(
        CollabEnvelope(
          type: CollabMessageType.transferResult,
          requestId: frame.envelope.requestId,
          epoch: frame.envelope.epoch,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          payload: transfer.toJson(),
        ),
        result.bytes,
      );
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType = ContentType.binary;
      request.response.add(respFrame);
      await request.response.close();
    } on ProcessingCancelledException {
      try {
        request.response.statusCode = 499;
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<LogicalPageResult> _enqueueProcessTask({
    required String requestId,
    required int epoch,
    required String clientId,
    required ProcessPageRequestPayload payload,
    required Uint8List rawBytes,
    required ProcessingCancelToken cancelToken,
  }) {
    final completer = Completer<LogicalPageResult>();
    final task = _ServerProcessTask(
      requestId: requestId,
      epoch: epoch,
      clientId: clientId,
      payload: payload,
      rawBytes: rawBytes,
      cancelToken: cancelToken,
      completer: completer,
      sequence: ++_seq,
    );
    cancelToken.addListener(() {
      _queue.remove(task);
      if (!completer.isCompleted) {
        completer.completeError(const ProcessingCancelledException());
      }
      _updateStatus();
    });

    _queue.add(task);
    _queue.sort((a, b) {
      final prio = a.payload.priority.rank.compareTo(b.payload.priority.rank);
      if (prio != 0) return prio;
      final ep = b.epoch.compareTo(a.epoch);
      if (ep != 0) return ep;
      return a.sequence.compareTo(b.sequence);
    });
    _updateStatus();
    _pumpQueue();
    return completer.future;
  }

  void _pumpQueue() {
    while (_activeWorkers < maxConcurrent && _queue.isNotEmpty) {
      final task = _queue.removeAt(0);
      if (task.cancelToken.isCancelled) {
        if (!task.completer.isCompleted) {
          task.completer.completeError(const ProcessingCancelledException());
        }
        continue;
      }
      _activeWorkers++;
      _inFlight.add(task);
      _updateStatus();
      _runTask(task);
    }
  }

  Future<void> _runTask(_ServerProcessTask task) async {
    try {
      final result = await _engine.processRawBytesLocal(
        page: task.payload.page,
        rawBytes: task.rawBytes,
        recipe: task.payload.recipe,
        cancelToken: task.cancelToken,
        writeCache: true,
      );
      _processedCount++;
      if (!task.completer.isCompleted) {
        task.completer.complete(result);
      }
    } catch (e, s) {
      if (!task.completer.isCompleted) {
        task.completer.completeError(e, s);
      }
    } finally {
      _inFlight.remove(task);
      _activeWorkers = math.max(0, _activeWorkers - 1);
      _updateStatus(clearError: true);
      scheduleMicrotask(_pumpQueue);
    }
  }

  int _cancelMatchingTasks({
    String? requestId,
    int? minEpoch,
    String? clientId,
  }) {
    bool matches(_ServerProcessTask task) {
      if (requestId != null && requestId.isNotEmpty) {
        return task.requestId == requestId;
      }
      if (minEpoch != null) {
        final sameClient =
            clientId == null || clientId.isEmpty || task.clientId == clientId;
        return sameClient && task.epoch < minEpoch;
      }
      return false;
    }

    int count = 0;
    for (final task in _queue.where(matches).toList(growable: false)) {
      _queue.remove(task);
      task.cancelToken.cancel();
      if (!task.completer.isCompleted) {
        task.completer.completeError(const ProcessingCancelledException());
      }
      count++;
    }
    for (final task in _inFlight.where(matches).toList(growable: false)) {
      task.cancelToken.cancel();
      if (!task.completer.isCompleted) {
        task.completer.completeError(const ProcessingCancelledException());
      }
      count++;
    }
    _updateStatus();
    return count;
  }

  void _handleWebSocket(WebSocket ws) {
    _wsClients.add(ws);
    _updateStatus();

    ws.listen(
      (dynamic data) async {
        try {
          if (data is String) {
            final decoded = jsonDecode(data);
            if (decoded is! Map) return;
            final env = CollabEnvelope.fromJson(
              Map<String, dynamic>.from(decoded),
            );
            await _handleWsEnvelope(ws, env, null);
          } else if (data is List<int>) {
            final frame = CollabFrameCodec.decode(Uint8List.fromList(data));
            await _handleWsEnvelope(ws, frame.envelope, frame.binaryPayload);
          }
        } catch (e) {
          _sendWsJson(
            ws,
            CollabEnvelope(
              type: CollabMessageType.error,
              requestId: '',
              payload: {'message': e.toString()},
            ),
          );
        }
      },
      onDone: () {
        _wsClients.remove(ws);
        _updateStatus();
      },
      onError: (_) {
        _wsClients.remove(ws);
        _updateStatus();
      },
    );
  }

  Future<void> _handleWsEnvelope(
    WebSocket ws,
    CollabEnvelope env,
    Uint8List? binaryPayload,
  ) async {
    switch (env.type) {
      case CollabMessageType.hello:
      case CollabMessageType.heartbeat:
        _sendWsJson(
          ws,
          CollabEnvelope(
            type: CollabMessageType.ack,
            requestId: env.requestId,
            epoch: env.epoch,
            timestampMs: DateTime.now().millisecondsSinceEpoch,
            payload: {
              'serverName': serverName,
              'role': CollabRole.processingServer.wireName,
            },
          ),
        );
      case CollabMessageType.syncProfile:
        if (env.payload.containsKey('recipe')) {
          final sync = SyncProfilePayload.fromJson(env.payload);
          updateActiveRecipe(sync.recipe);
        }
        _sendWsJson(
          ws,
          CollabEnvelope(
            type: CollabMessageType.syncProfile,
            requestId: env.requestId,
            timestampMs: DateTime.now().millisecondsSinceEpoch,
            payload: SyncProfilePayload(
              profileId: activeRecipe.cacheKey,
              recipe: activeRecipe,
              serverName: serverName,
              role: CollabRole.processingServer,
              updatedAtMs: DateTime.now().millisecondsSinceEpoch,
            ).toJson(),
          ),
        );
      case CollabMessageType.cancelTask:
        _cancelMatchingTasks(
          requestId: env.payload['requestId']?.toString(),
          minEpoch: (env.payload['minEpoch'] as num?)?.toInt(),
          clientId: env.payload['clientId']?.toString(),
        );
      case CollabMessageType.processPage:
        final reqPayload = ProcessPageRequestPayload.fromJson(env.payload);
        final token = ProcessingCancelToken();
        try {
          final result = await _enqueueProcessTask(
            requestId: env.requestId,
            epoch: env.epoch,
            clientId: reqPayload.clientId,
            payload: reqPayload,
            rawBytes: binaryPayload ?? Uint8List(0),
            cancelToken: token,
          );
          final frame = CollabFrameCodec.encode(
            CollabEnvelope(
              type: CollabMessageType.transferResult,
              requestId: env.requestId,
              epoch: env.epoch,
              timestampMs: DateTime.now().millisecondsSinceEpoch,
              payload: TransferResultPayload(
                logicalPageId: reqPayload.page.logicalPageId,
                appliedRecipeKey: result.appliedRecipeKey,
                width: result.width,
                height: result.height,
                isCropped: result.isCropped,
                elapsedMs: result.elapsedMs,
              ).toJson(),
            ),
            result.bytes,
          );
          ws.add(frame);
        } on ProcessingCancelledException {
          // Cancelled silently.
        }
      case CollabMessageType.openComic:
      case CollabMessageType.openChapter:
      case CollabMessageType.navigatePage:
      case CollabMessageType.syncReadingState:
        // Reserved for Mode B; server never enforces reading control in MVP.
        _sendWsJson(
          ws,
          CollabEnvelope(
            type: CollabMessageType.ack,
            requestId: env.requestId,
            payload: {
              'reserved': true,
              'type': env.type.wireName,
              'applied': false,
            },
          ),
        );
      case CollabMessageType.ack:
      case CollabMessageType.error:
      case CollabMessageType.transferResult:
        break;
    }
  }

  void _sendWsJson(WebSocket ws, CollabEnvelope envelope) {
    try {
      ws.add(jsonEncode(envelope.toJson()));
    } catch (_) {}
  }

  void _broadcastWsProfile() {
    if (_wsClients.isEmpty) return;
    final env = CollabEnvelope(
      type: CollabMessageType.syncProfile,
      requestId: 'broadcast_${DateTime.now().millisecondsSinceEpoch}',
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      payload: SyncProfilePayload(
        profileId: activeRecipe.cacheKey,
        recipe: activeRecipe,
        serverName: serverName,
        role: CollabRole.processingServer,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ).toJson(),
    );
    for (final ws in List<WebSocket>.of(_wsClients)) {
      _sendWsJson(ws, env);
    }
  }
}
