import 'dart:convert';
import 'dart:typed_data';

import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';

/// Multi-mode device collaboration roles.
enum CollabRole {
  /// Desktop acts as a LAN image-processing & pre-warming server (MVP core).
  processingServer('processing_server'),

  /// Reserved: Desktop acts as a remote reading controller (post-MVP).
  readingControllerReserved('reading_controller_reserved'),

  /// Device operates standalone with local processing & local cache.
  standalone('standalone'),

  /// Hybrid: combines local processing and remote server assistance.
  hybrid('hybrid');

  const CollabRole(this.wireName);

  final String wireName;

  static CollabRole fromWireName(dynamic raw) {
    if (raw is String) {
      for (final value in values) {
        if (value.wireName == raw) return value;
      }
    }
    return CollabRole.standalone;
  }
}

/// Unified collaboration protocol message types.
///
/// MVP actively handles connection management (`hello`, `heartbeat`, `ack`,
/// `cancelTask`, `error`), `syncProfile`, `processPage`, and `transferResult`.
/// Reading-control messages (`openComic`, `openChapter`, `navigatePage`,
/// `syncReadingState`) are formally defined & reserved for future phases without
/// allowing remote override of e-ink Reader state in MVP.
enum CollabMessageType {
  hello('Hello'),
  heartbeat('Heartbeat'),
  ack('Ack'),
  error('Error'),
  processPage('ProcessPage'),
  syncProfile('SyncProfile'),
  transferResult('TransferResult'),
  cancelTask('CancelTask'),

  // Reserved reading-control & state-sync messages (Mode B / post-MVP).
  openComic('OpenComic'),
  openChapter('OpenChapter'),
  navigatePage('NavigatePage'),
  syncReadingState('SyncReadingState');

  const CollabMessageType(this.wireName);

  final String wireName;

  bool get isControlReserved =>
      this == CollabMessageType.openComic ||
      this == CollabMessageType.openChapter ||
      this == CollabMessageType.navigatePage ||
      this == CollabMessageType.syncReadingState;

  static CollabMessageType fromWireName(dynamic raw) {
    if (raw is String) {
      for (final value in values) {
        if (value.wireName == raw) return value;
      }
    }
    return CollabMessageType.error;
  }
}

/// Canonical protocol envelope sent over HTTP binary frames and WebSockets.
class CollabEnvelope {
  const CollabEnvelope({
    required this.type,
    required this.requestId,
    this.protocolVersion = 1,
    this.epoch = 0,
    this.timestampMs = 0,
    this.payload = const <String, dynamic>{},
  });

  final int protocolVersion;
  final CollabMessageType type;
  final String requestId;
  final int epoch;
  final int timestampMs;
  final Map<String, dynamic> payload;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'v': protocolVersion,
        'type': type.wireName,
        'requestId': requestId,
        'epoch': epoch,
        'ts': timestampMs,
        'payload': payload,
      };

  factory CollabEnvelope.fromJson(Map<String, dynamic> json) {
    final rawPayload = json['payload'];
    return CollabEnvelope(
      protocolVersion: (json['v'] as num?)?.toInt() ?? 1,
      type: CollabMessageType.fromWireName(json['type']),
      requestId: json['requestId']?.toString() ?? '',
      epoch: (json['epoch'] as num?)?.toInt() ?? 0,
      timestampMs: (json['ts'] as num?)?.toInt() ?? 0,
      payload: rawPayload is Map
          ? Map<String, dynamic>.from(rawPayload)
          : const <String, dynamic>{},
    );
  }
}

/// Binary framing helper:
/// `[4-byte big-endian uint32 headerLen][UTF-8 JSON header][binary payload]`
class CollabFrameCodec {
  const CollabFrameCodec._();

  static Uint8List encode(CollabEnvelope envelope, [Uint8List? binaryPayload]) {
    final headerBytes = utf8.encode(jsonEncode(envelope.toJson()));
    final bin = binaryPayload ?? Uint8List(0);
    final out = Uint8List(4 + headerBytes.length + bin.length);
    final bd = ByteData.sublistView(out);
    bd.setUint32(0, headerBytes.length, Endian.big);
    out.setRange(4, 4 + headerBytes.length, headerBytes);
    if (bin.isNotEmpty) {
      out.setRange(4 + headerBytes.length, out.length, bin);
    }
    return out;
  }

  static ({CollabEnvelope envelope, Uint8List binaryPayload}) decode(
    Uint8List frameBytes,
  ) {
    if (frameBytes.length < 4) {
      throw const FormatException('Collab frame too short (< 4 bytes)');
    }
    final bd = ByteData.sublistView(frameBytes);
    final headerLen = bd.getUint32(0, Endian.big);
    if (headerLen <= 0 || 4 + headerLen > frameBytes.length) {
      throw FormatException('Invalid collab frame header length: $headerLen');
    }
    final headerStr = utf8.decode(
      Uint8List.sublistView(frameBytes, 4, 4 + headerLen),
    );
    final decoded = jsonDecode(headerStr);
    if (decoded is! Map) {
      throw const FormatException('Collab frame header is not a JSON map');
    }
    final envelope = CollabEnvelope.fromJson(
      Map<String, dynamic>.from(decoded),
    );
    final bin = Uint8List.sublistView(frameBytes, 4 + headerLen);
    return (envelope: envelope, binaryPayload: Uint8List.fromList(bin));
  }
}

class ProcessPageRequestPayload {
  const ProcessPageRequestPayload({
    required this.page,
    required this.recipe,
    required this.priority,
    this.clientId = '',
  });

  final LogicalPageRef page;
  final ImageProcessingRecipe recipe;
  final LogicalPagePriority priority;
  final String clientId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'page': page.toJson(),
        'recipe': recipe.toJson(),
        'priority': priority.rank,
        if (clientId.isNotEmpty) 'clientId': clientId,
      };

  factory ProcessPageRequestPayload.fromJson(Map<String, dynamic> json) {
    return ProcessPageRequestPayload(
      page: LogicalPageRef.fromJson(
        Map<String, dynamic>.from(json['page'] as Map? ?? const {}),
      ),
      recipe: ImageProcessingRecipe.fromJson(json['recipe']),
      priority: LogicalPagePriority.fromWire(json['priority']),
      clientId: json['clientId']?.toString() ?? '',
    );
  }
}

class TransferResultPayload {
  const TransferResultPayload({
    required this.logicalPageId,
    required this.appliedRecipeKey,
    required this.width,
    required this.height,
    required this.isCropped,
    required this.elapsedMs,
    this.ok = true,
    this.errorMessage,
  });

  final String logicalPageId;
  final String appliedRecipeKey;
  final int width;
  final int height;
  final bool isCropped;
  final int elapsedMs;
  final bool ok;
  final String? errorMessage;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'logicalPageId': logicalPageId,
        'appliedRecipeKey': appliedRecipeKey,
        'width': width,
        'height': height,
        'isCropped': isCropped,
        'elapsedMs': elapsedMs,
        'ok': ok,
        if (errorMessage != null) 'errorMessage': errorMessage,
      };

  factory TransferResultPayload.fromJson(Map<String, dynamic> json) {
    return TransferResultPayload(
      logicalPageId: json['logicalPageId']?.toString() ?? '',
      appliedRecipeKey: json['appliedRecipeKey']?.toString() ?? '',
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      isCropped: json['isCropped'] == true,
      elapsedMs: (json['elapsedMs'] as num?)?.toInt() ?? 0,
      ok: json['ok'] != false,
      errorMessage: json['errorMessage']?.toString(),
    );
  }
}

class SyncProfilePayload {
  const SyncProfilePayload({
    required this.profileId,
    required this.recipe,
    this.serverName = '',
    this.role = CollabRole.processingServer,
    this.updatedAtMs = 0,
  });

  final String profileId;
  final ImageProcessingRecipe recipe;
  final String serverName;
  final CollabRole role;
  final int updatedAtMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'profileId': profileId,
        'recipe': recipe.toJson(),
        'serverName': serverName,
        'role': role.wireName,
        'updatedAtMs': updatedAtMs,
      };

  factory SyncProfilePayload.fromJson(Map<String, dynamic> json) {
    return SyncProfilePayload(
      profileId: json['profileId']?.toString() ?? 'default',
      recipe: ImageProcessingRecipe.fromJson(json['recipe']),
      serverName: json['serverName']?.toString() ?? '',
      role: CollabRole.fromWireName(json['role']),
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

// ---------------------------------------------------------------------------
// Reserved reading-control & state-sync contracts (Mode B, post-MVP).
// ---------------------------------------------------------------------------

class OpenComicCommand {
  const OpenComicCommand({
    required this.sourceKey,
    required this.comicId,
    this.initialChapter,
    this.initialPage,
  });

  final String sourceKey;
  final String comicId;
  final int? initialChapter;
  final int? initialPage;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'sourceKey': sourceKey,
        'comicId': comicId,
        if (initialChapter != null) 'initialChapter': initialChapter,
        if (initialPage != null) 'initialPage': initialPage,
      };

  factory OpenComicCommand.fromJson(Map<String, dynamic> json) =>
      OpenComicCommand(
        sourceKey: json['sourceKey']?.toString() ?? '',
        comicId: json['comicId']?.toString() ?? '',
        initialChapter: (json['initialChapter'] as num?)?.toInt(),
        initialPage: (json['initialPage'] as num?)?.toInt(),
      );
}

class OpenChapterCommand {
  const OpenChapterCommand({
    required this.chapterIndex,
    this.chapterEid,
    this.toLastPage = false,
  });

  final int chapterIndex;
  final String? chapterEid;
  final bool toLastPage;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'chapterIndex': chapterIndex,
        if (chapterEid != null) 'chapterEid': chapterEid,
        'toLastPage': toLastPage,
      };

  factory OpenChapterCommand.fromJson(Map<String, dynamic> json) =>
      OpenChapterCommand(
        chapterIndex: (json['chapterIndex'] as num?)?.toInt() ?? 1,
        chapterEid: json['chapterEid']?.toString(),
        toLastPage: json['toLastPage'] == true,
      );
}

class NavigatePageCommand {
  const NavigatePageCommand({
    required this.displayPage1Based,
    this.logicalPageId,
  });

  final int displayPage1Based;
  final String? logicalPageId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'displayPage1Based': displayPage1Based,
        if (logicalPageId != null) 'logicalPageId': logicalPageId,
      };

  factory NavigatePageCommand.fromJson(Map<String, dynamic> json) =>
      NavigatePageCommand(
        displayPage1Based: (json['displayPage1Based'] as num?)?.toInt() ?? 1,
        logicalPageId: json['logicalPageId']?.toString(),
      );
}

class SyncReadingStatePayload {
  const SyncReadingStatePayload({
    required this.sourceKey,
    required this.comicId,
    required this.chapterIndex,
    required this.chapterEid,
    required this.displayPage1Based,
    required this.totalScreens,
    this.logicalPageId,
  });

  final String sourceKey;
  final String comicId;
  final int chapterIndex;
  final String chapterEid;
  final int displayPage1Based;
  final int totalScreens;
  final String? logicalPageId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'sourceKey': sourceKey,
        'comicId': comicId,
        'chapterIndex': chapterIndex,
        'chapterEid': chapterEid,
        'displayPage1Based': displayPage1Based,
        'totalScreens': totalScreens,
        if (logicalPageId != null) 'logicalPageId': logicalPageId,
      };

  factory SyncReadingStatePayload.fromJson(Map<String, dynamic> json) =>
      SyncReadingStatePayload(
        sourceKey: json['sourceKey']?.toString() ?? '',
        comicId: json['comicId']?.toString() ?? '',
        chapterIndex: (json['chapterIndex'] as num?)?.toInt() ?? 1,
        chapterEid: json['chapterEid']?.toString() ?? '0',
        displayPage1Based: (json['displayPage1Based'] as num?)?.toInt() ?? 1,
        totalScreens: (json['totalScreens'] as num?)?.toInt() ?? 1,
        logicalPageId: json['logicalPageId']?.toString(),
      );
}

/// Reserved delegate interface for Mode B remote reading control (not active in MVP).
abstract interface class CollabReadingControlDelegate {
  Future<void> onOpenComic(OpenComicCommand command);
  Future<void> onOpenChapter(OpenChapterCommand command);
  Future<void> onNavigatePage(NavigatePageCommand command);
  Future<void> onSyncReadingState(SyncReadingStatePayload state);
}
