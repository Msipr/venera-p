import 'package:venera/foundation/event_manager.dart';
import 'package:venera/pages/events/activity_model.dart';

const int _browseGapMs = 15 * 60 * 1000;
const int _browseToReadingGapMs = 2 * 60 * 1000;
const int _favoriteTimeWindowMs = 15 * 60 * 1000;
const int _captureTimeWindowMs = 15 * 60 * 1000;

class ActivityAggregator {
  static List<Activity> resolve(List<EventRecord> records) {
    final normalized = [...records]
      ..sort((a, b) {
        final byTime = a.time.compareTo(b.time);
        if (byTime != 0) return byTime;
        return a.id.compareTo(b.id);
      });

    final activities = <Activity>[];
    final fallbackEvents = <FallbackActivity>[];
    final standaloneFavorites = <_PendingFavorite>[];
    final favoriteEvents = <_PendingFavoriteEvent>[];
    _ActiveReadingSession? currentSession;
    _BrowseBucket? currentBrowse;
    _BrowseBucket? recentBrowse;
    EventRecord? previousHandledRecord;

    void finalizeReadingSession() {
      if (currentSession == null) return;
      final session = currentSession!;
      currentSession = null;

      final finalIds = <String>{...session.eventIds}.toList();
      final finalImages = List<ImageFavoriteAttachment>.unmodifiable(
        session.collectedImages,
      );

      activities.add(
        ReadingActivity(
          id: session.sessionId,
          timestamp: session.lastReferenceTime,
          sourceKey: session.sourceKey,
          eventIds: finalIds,
          comicId: session.comicId,
          title: session.title,
          cover: session.cover,
          chapterId: session.chapterId,
          page: session.page,
          durationMs: session.endTime == null
              ? null
              : (session.effectiveSeconds != null &&
                        session.effectiveSeconds! >= 0
                    ? session.effectiveSeconds! * 1000
                    : session.endTime! - session.startTime),
          collectedImagesValue: finalImages,
        ),
      );
    }

    void finalizeBrowseSequence() {
      if (currentBrowse == null) return;
      final bucket = currentBrowse!;
      currentBrowse = null;
      if (bucket.events.isEmpty) return;

      final items = <BrowseComicItem>[];
      for (final entry in bucket.items.values) {
        items.add(
          BrowseComicItem(
            comicId: entry.comicId,
            title: entry.title,
            cover: entry.cover,
            sourceKey: entry.sourceKey,
            lastViewTime: entry.lastViewTime,
            viewCount: entry.viewCount,
            eventIdsValue: List<String>.unmodifiable(entry.eventIds),
          ),
        );
      }

      if (items.isEmpty) return;

      final total = items.fold<int>(0, (sum, item) => sum + item.viewCount);
      final browseId =
          'browse-${bucket.comicId ?? 'unknown'}-${bucket.sourceKey ?? 'mixed'}-${bucket.lastViewTime}';
      activities.add(
        BrowseActivity(
          id: browseId,
          timestamp: bucket.lastViewTime,
          sourceKey: bucket.sourceKey,
          eventIds: List<String>.unmodifiable(bucket.eventIds),
          itemsValue: items,
          totalViewCount: total,
        ),
      );
      recentBrowse = bucket;
    }

    void flushFavoriteActivities() {
      if (favoriteEvents.isEmpty) return;

      final sorted = [...favoriteEvents]
        ..sort((left, right) => left.time.compareTo(right.time));

      final groups = <_FavoriteActivityGroup>[];
      for (final favorite in sorted) {
        final lastGroup = groups.isEmpty ? null : groups.last;
        if (lastGroup != null &&
            lastGroup.isAdd == favorite.isAdd &&
            favorite.time - lastGroup.lastTime <= _favoriteTimeWindowMs) {
          lastGroup.add(favorite.item);
          lastGroup.lastTime = favorite.time;
          lastGroup.eventIds.add(favorite.eventId);
          continue;
        }

        groups.add(
          _FavoriteActivityGroup(
            isAdd: favorite.isAdd,
            items: [favorite.item],
            eventIds: [favorite.eventId],
            lastTime: favorite.time,
          ),
        );
      }

      for (final group in groups) {
        if (group.items.isEmpty) continue;
        activities.add(
          FavoriteActivity(
            id: 'favorite-${group.isAdd ? 'add' : 'remove'}-${group.lastTime}-${group.items.length}',
            timestamp: group.lastTime,
            sourceKey: group.items.first.sourceKey,
            eventIds: List<String>.unmodifiable(group.eventIds),
            isAdd: group.isAdd,
            itemsValue: group.items,
          ),
        );
      }
    }

    void flushStandaloneFavorites() {
      if (standaloneFavorites.isEmpty) return;

      final sorted = [...standaloneFavorites]
        ..sort((left, right) => left.time.compareTo(right.time));

      final groups = <_StandaloneFavoriteGroup>[];
      for (final favorite in sorted) {
        final lastGroup = groups.isEmpty ? null : groups.last;
        final lastFavorite = lastGroup == null || lastGroup.favorites.isEmpty
            ? null
            : lastGroup.favorites.last;

        if (lastGroup != null &&
            lastFavorite != null &&
            _sameFavoriteIdentity(lastFavorite, favorite) &&
            favorite.time - lastFavorite.time <= _favoriteTimeWindowMs) {
          lastGroup.add(favorite);
          continue;
        }

        final group = _StandaloneFavoriteGroup();
        group.add(favorite);
        groups.add(group);
      }

      for (final group in groups) {
        if (group.favorites.isEmpty) continue;
        final first = group.favorites.first;
        final last = group.favorites.last;
        final images = group.favorites
            .map(
              (favorite) => ImageFavoriteAttachment(
                page: favorite.page ?? 0,
                imageKey: favorite.imageKey,
                eid: favorite.eid,
                ep: favorite.ep,
                epName: favorite.epName,
                time: favorite.time,
                eventId: favorite.eventId,
              ),
            )
            .toList();

        activities.add(
          ImageFavoriteActivity(
            id: 'favorite-${first.comicId}-${first.sourceKey ?? 'mixed'}-${first.time}',
            timestamp: last.time,
            sourceKey: first.sourceKey,
            eventIds: List<String>.unmodifiable(
              group.favorites.map((favorite) => favorite.eventId).toList(),
            ),
            comicId: first.comicId,
            title: first.title,
            chapterId: first.chapterId,
            epName: first.epName,
            imagesValue: images,
          ),
        );
      }
    }

    void pushFallback(EventRecord record, String description) {
      fallbackEvents.add(
        FallbackActivity(
          id: record.id,
          timestamp: record.time,
          sourceKey: _metadataSourceKey(record.metadata),
          eventIds: [record.id],
          rawType: record.type,
          description: description,
          rawMetadataValue: record.metadata == null
              ? null
              : Map<String, dynamic>.unmodifiable(record.metadata!),
        ),
      );
    }

    void attachFavoriteToSession(
      _PendingFavorite favorite,
      _ActiveReadingSession session,
    ) {
      assert(
        session.sessionId == favorite.sessionId || favorite.sessionId == null,
      );
      final attachment = ImageFavoriteAttachment(
        page: favorite.page ?? 0,
        imageKey: favorite.imageKey,
        eid: favorite.eid,
        ep: favorite.ep,
        epName: favorite.epName,
        time: favorite.time,
        eventId: favorite.eventId,
      );
      session.collectedImages.add(attachment);
      session.eventIds.add(favorite.eventId);
      session.lastReferenceTime = favorite.time;
    }

    for (final record in normalized) {
      final previousView = previousHandledRecord;
      if (currentBrowse != null &&
          previousView != null &&
          previousView.type == 'COMIC_DETAIL_VIEW' &&
          record.type != 'COMIC_DETAIL_VIEW' &&
          record.type != 'READING_START') {
        finalizeBrowseSequence();
      }

      switch (record.type) {
        case 'READING_START':
          if (currentSession != null) {
            finalizeReadingSession();
          }

          final titleFromMetadata = _metadataString(record.metadata, 'title');
          final sessionTitle =
              titleFromMetadata ?? record.comicId ?? 'Unknown Comic';
          final sessionSource = _metadataSourceKey(record.metadata);
          final sessionCover = _metadataString(record.metadata, 'cover');
          final sessionChapter =
              record.chapterId ?? _metadataString(record.metadata, 'chapterId');
          final sessionPage =
              record.page ?? _metadataInt(record.metadata, 'page');

          currentSession = _ActiveReadingSession(
            sessionId: record.sessionId ?? record.id,
            comicId: record.comicId ?? 'unknown',
            sourceKey: sessionSource,
            title: sessionTitle,
            cover: sessionCover,
            chapterId: sessionChapter,
            page: sessionPage,
            startTime: record.time,
            startEventId: record.id,
          );
          final activeSession = currentSession;
          if (activeSession == null) break;
          activeSession.eventIds.add(record.id);
          activeSession.lastReferenceTime = record.time;

          final prevRecord = previousHandledRecord;
          if (prevRecord != null &&
              prevRecord.type == 'COMIC_DETAIL_VIEW' &&
              _sameComicIdentity(
                prevRecord.comicId ?? 'unknown',
                _metadataSourceKey(prevRecord.metadata),
                activeSession.comicId,
                activeSession.sourceKey,
              )) {
            final gap = record.time - prevRecord.time;
            if (gap >= 0 && gap <= _browseToReadingGapMs) {
              final browseBucket = currentBrowse ?? recentBrowse;
              if (browseBucket != null) {
                final key = _comicKey(
                  prevRecord.comicId ?? 'unknown',
                  _metadataSourceKey(prevRecord.metadata),
                );
                final browseEntry = browseBucket.items[key];
                if (browseEntry != null) {
                  activeSession.eventIds.addAll(browseEntry.eventIds);
                  browseBucket.eventIds.removeWhere(
                    (eventId) => browseEntry.eventIds.contains(eventId),
                  );
                  browseBucket.events.removeWhere(
                    (event) => browseEntry.eventIds.contains(event.id),
                  );
                  browseBucket.items.remove(key);
                  browseBucket.totalCount = browseBucket.items.values.fold<int>(
                    0,
                    (sum, item) => sum + item.viewCount,
                  );
                  activeSession.lastReferenceTime = browseEntry.lastViewTime;
                }
              }
            }
          }
          break;

        case 'READING_END':
          final activeSession = currentSession;
          if (activeSession != null &&
              record.sessionId != null &&
              record.sessionId == activeSession.sessionId) {
            activeSession.endTime = record.time;
            activeSession.effectiveSeconds = _metadataInt(
              record.metadata,
              'effectiveSeconds',
            );
            activeSession.endEventId = record.id;
            activeSession.eventIds.add(record.id);
            activeSession.lastReferenceTime = record.time;
            finalizeReadingSession();
          } else {
            pushFallback(
              record,
              activeSession == null
                  ? 'READING_END without active session'
                  : 'READING_END session mismatch',
            );
          }
          break;

        case 'FAVORITE_ADD':
        case 'FAVORITE_REMOVE':
          favoriteEvents.add(
            _PendingFavoriteEvent(
              isAdd: record.type == 'FAVORITE_ADD',
              item: BrowseComicItem(
                comicId: record.comicId ?? 'unknown',
                title:
                    _metadataString(record.metadata, 'title') ??
                    record.comicId ??
                    'Unknown Comic',
                cover: _metadataString(record.metadata, 'cover'),
                sourceKey: _metadataSourceKey(record.metadata),
                lastViewTime: record.time,
                viewCount: 1,
                eventIdsValue: [record.id],
              ),
              eventId: record.id,
              time: record.time,
            ),
          );
          break;

        case 'IMAGE_FAVORITE_ADD':
          final pending = _PendingFavorite(
            comicId: record.comicId ?? 'unknown',
            sourceKey: _metadataSourceKey(record.metadata),
            title:
                _metadataString(record.metadata, 'title') ??
                record.comicId ??
                'Unknown Comic',
            cover: _metadataString(record.metadata, 'cover'),
            chapterId:
                record.chapterId ??
                _metadataString(record.metadata, 'chapterId'),
            page: record.page ?? _metadataInt(record.metadata, 'page'),
            eid: record.chapterId,
            ep: _metadataInt(record.metadata, 'ep'),
            epName:
                _metadataString(record.metadata, 'epName') ??
                record.chapterId ??
                'Unknown Chapter',
            imageKey: _metadataString(record.metadata, 'imageKey') ?? record.id,
            time: record.time,
            eventId: record.id,
            sessionId: record.sessionId,
          );

          final activeSession = currentSession;
          if (activeSession != null &&
              record.sessionId != null &&
              record.sessionId == activeSession.sessionId) {
            attachFavoriteToSession(pending, activeSession);
            break;
          }

          if (activeSession != null &&
              record.sessionId == null &&
              _sameComicIdentity(
                activeSession.comicId,
                activeSession.sourceKey,
                pending.comicId,
                pending.sourceKey,
              )) {
            final age = record.time - activeSession.startTime;
            if (age >= 0 && age <= _favoriteTimeWindowMs) {
              attachFavoriteToSession(pending, activeSession);
              break;
            }
          }

          if (activeSession != null &&
              record.sessionId != null &&
              record.sessionId != activeSession.sessionId) {
            standaloneFavorites.add(pending);
            break;
          }

          standaloneFavorites.add(pending);
          break;

        case 'COMIC_DETAIL_VIEW':
          final comicId = record.comicId ?? 'unknown';
          final sourceKey = _metadataSourceKey(record.metadata);
          final title = _metadataString(record.metadata, 'title') ?? comicId;
          final cover = _metadataString(record.metadata, 'cover');

          final browseBucket = currentBrowse;
          if (browseBucket == null) {
            currentBrowse = _BrowseBucket(
              comicId: comicId,
              sourceKey: sourceKey,
              title: title,
              cover: cover,
            );
          } else {
            final gap = record.time - browseBucket.lastViewTime;
            final prevRecord = previousHandledRecord;
            if (prevRecord == null ||
                prevRecord.type != 'COMIC_DETAIL_VIEW' ||
                gap > _browseGapMs) {
              finalizeBrowseSequence();
              currentBrowse = _BrowseBucket(
                comicId: comicId,
                sourceKey: sourceKey,
                title: title,
                cover: cover,
              );
            }
          }

          final activeBrowse = currentBrowse;
          if (activeBrowse == null) break;
          activeBrowse.addRecord(
            record,
            comicId: comicId,
            sourceKey: sourceKey,
            title: title,
            cover: cover,
          );
          break;

        case 'IMAGE_CAPTURE':
          final comicId = record.comicId ?? 'unknown';
          final sourceKey = _metadataSourceKey(record.metadata) ?? 'unknown';
          final title =
              _metadataString(record.metadata, 'title') ??
              'Captured background';
          final cover = _metadataString(record.metadata, 'cover');
          final imagePath =
              _metadataString(record.metadata, 'imagePath') ?? 'unknown';

          final previousCapture =
              activities.isNotEmpty && activities.last is ImageCaptureActivity
              ? activities.last as ImageCaptureActivity
              : null;

          if (previousCapture != null &&
              previousCapture.comicId == comicId &&
              (record.time - previousCapture.timestamp <=
                  _captureTimeWindowMs)) {
            final mergedPaths = [...previousCapture.imagePaths];
            if (!mergedPaths.contains(imagePath)) {
              mergedPaths.add(imagePath);
            }

            activities[activities.length - 1] = ImageCaptureActivity(
              id: previousCapture.id,
              timestamp: record.time,
              sourceKey: previousCapture.sourceKey ?? sourceKey,
              eventIds: [...previousCapture.eventIds, record.id],
              comicId: previousCapture.comicId,
              comicType: previousCapture.comicType ?? record.comicType,
              title: previousCapture.title.isNotEmpty
                  ? previousCapture.title
                  : title,
              cover: previousCapture.cover ?? cover,
              imagePaths: mergedPaths,
              createdAt: previousCapture.createdAt,
            );
            break;
          }

          activities.add(
            ImageCaptureActivity(
              id: 'image-capture-${record.id}',
              timestamp: record.time,
              sourceKey: sourceKey,
              eventIds: [record.id],
              comicId: comicId,
              comicType: record.comicType,
              title: title,
              cover: cover,
              imagePaths: [imagePath],
              createdAt: record.time,
            ),
          );
          break;

        case 'SEARCH':
          final query = _metadataString(record.metadata, 'query') ?? '';
          final options = _metadataRawList(record.metadata, 'options');
          final aggregated = _metadataBool(record.metadata, 'aggregated');
          final sourceKey =
              _metadataSourceKey(record.metadata) ??
              _metadataString(record.metadata, 'source');
          activities.add(
            SearchActivity(
              id: 'search-${record.id}',
              timestamp: record.time,
              sourceKey: sourceKey,
              eventIds: [record.id],
              query: query,
              isAggregatedSearch: aggregated,
              rawOptionsValue: options,
            ),
          );
          break;

        default:
          pushFallback(record, 'Unhandled event type');
          break;
      }

      previousHandledRecord = record;
    }

    if (currentSession != null) {
      finalizeReadingSession();
    }
    if (currentBrowse != null) {
      finalizeBrowseSequence();
    }

    flushFavoriteActivities();
    flushStandaloneFavorites();
    for (final fallback in fallbackEvents) {
      activities.add(fallback);
    }

    activities.sort((a, b) {
      final byTime = b.timestamp.compareTo(a.timestamp);
      if (byTime != 0) return byTime;
      return b.id.compareTo(a.id);
    });
    return activities;
  }

  static bool _sameComicIdentity(
    String leftComicId,
    String? leftSource,
    String rightComicId,
    String? rightSource,
  ) {
    if (leftComicId != rightComicId) return false;
    if (leftSource == null && rightSource == null) return true;
    if (leftSource != null && rightSource != null) {
      return leftSource == rightSource;
    }
    return false;
  }

  static bool _sameFavoriteIdentity(
    _PendingFavorite left,
    _PendingFavorite right,
  ) {
    if (left.comicId != right.comicId) return false;
    if (left.chapterId != right.chapterId) return false;
    if (left.sourceKey == null && right.sourceKey == null) return true;
    if (left.sourceKey == null || right.sourceKey == null) return false;
    return left.sourceKey == right.sourceKey;
  }

  static String _comicKey(String comicId, String? sourceKey) {
    return '$comicId|${sourceKey ?? 'null'}';
  }

  static String? _metadataSourceKey(Map<String, dynamic>? metadata) {
    if (metadata == null || metadata.isEmpty) return null;
    final value = metadata['sourceKey'] ?? metadata['source'];
    if (value is String && value.isNotEmpty) return value;
    return null;
  }

  static String? _metadataString(Map<String, dynamic>? metadata, String key) {
    if (metadata == null || metadata.isEmpty) return null;
    final value = metadata[key];
    if (value is String && value.isNotEmpty) return value;
    return null;
  }

  static int? _metadataInt(Map<String, dynamic>? metadata, String key) {
    if (metadata == null || metadata.isEmpty) return null;
    final value = metadata[key];
    if (value is int) return value;
    if (value is num) return value.toInt();
    return null;
  }

  static bool _metadataBool(Map<String, dynamic>? metadata, String key) {
    if (metadata == null || metadata.isEmpty) return false;
    final value = metadata[key];
    if (value is bool) return value;
    return false;
  }

  static List<Object?> _metadataRawList(
    Map<String, dynamic>? metadata,
    String key,
  ) {
    if (metadata == null || metadata.isEmpty) return const [];
    final value = metadata[key];
    if (value is List) return List<Object?>.unmodifiable(value);
    return const <Object?>[];
  }
}

class _ActiveReadingSession {
  final String sessionId;
  final String comicId;
  final String? sourceKey;
  final String title;
  final String? cover;
  final String? chapterId;
  final int? page;
  final int startTime;
  int? endTime;
  int? effectiveSeconds;
  final String startEventId;
  String? endEventId;
  int lastReferenceTime;
  final List<String> eventIds;
  final List<ImageFavoriteAttachment> collectedImages;

  _ActiveReadingSession({
    required this.sessionId,
    required this.comicId,
    required this.sourceKey,
    required this.title,
    required this.cover,
    required this.chapterId,
    required this.page,
    required this.startTime,
    required this.startEventId,
  }) : endTime = null,
       endEventId = null,
       lastReferenceTime = startTime,
       eventIds = [startEventId],
       collectedImages = <ImageFavoriteAttachment>[];
}

class _BrowseBucket {
  String? comicId;
  String? sourceKey;
  String title;
  String? cover;
  final List<EventRecord> events;
  final List<String> eventIds;
  final Map<String, _BrowseEntry> items;
  int lastViewTime;
  int totalCount;

  _BrowseBucket({
    required this.comicId,
    required this.sourceKey,
    required this.title,
    required this.cover,
  }) : events = <EventRecord>[],
       eventIds = <String>[],
       items = <String, _BrowseEntry>{},
       lastViewTime = 0,
       totalCount = 0;

  void addRecord(
    EventRecord record, {
    required String comicId,
    required String? sourceKey,
    required String title,
    required String? cover,
  }) {
    this.comicId ??= comicId;
    this.sourceKey ??= sourceKey;
    this.title = title;
    this.cover = cover;

    final key = ActivityAggregator._comicKey(comicId, sourceKey);
    final entry = items.putIfAbsent(
      key,
      () => _BrowseEntry(
        comicId: comicId,
        title: title,
        cover: cover,
        sourceKey: sourceKey,
        lastViewTime: record.time,
        viewCount: 0,
        eventIds: <String>[],
      ),
    );

    entry.title = title;
    entry.cover = cover;
    entry.sourceKey = sourceKey;
    entry.lastViewTime = record.time;
    entry.viewCount += 1;
    entry.eventIds.add(record.id);
    events.add(record);
    eventIds.add(record.id);
    lastViewTime = record.time;
    totalCount += 1;
  }
}

class _BrowseEntry {
  final String comicId;
  String title;
  String? cover;
  String? sourceKey;
  int lastViewTime;
  int viewCount;
  final List<String> eventIds;

  _BrowseEntry({
    required this.comicId,
    required this.title,
    required this.cover,
    required this.sourceKey,
    required this.lastViewTime,
    required this.viewCount,
    required this.eventIds,
  });
}

class _PendingFavorite {
  final String comicId;
  final String? sourceKey;
  final String title;
  final String? cover;
  final String? chapterId;
  final int? page;
  final String? eid;
  final int? ep;
  final String epName;
  final String imageKey;
  final int time;
  final String eventId;
  final String? sessionId;

  const _PendingFavorite({
    required this.comicId,
    required this.sourceKey,
    required this.title,
    required this.cover,
    required this.chapterId,
    required this.page,
    required this.eid,
    required this.ep,
    required this.epName,
    required this.imageKey,
    required this.time,
    required this.eventId,
    required this.sessionId,
  });
}

class _PendingFavoriteEvent {
  final bool isAdd;
  final BrowseComicItem item;
  final String eventId;
  final int time;

  const _PendingFavoriteEvent({
    required this.isAdd,
    required this.item,
    required this.eventId,
    required this.time,
  });
}

class _FavoriteActivityGroup {
  final bool isAdd;
  final List<BrowseComicItem> items;
  final List<String> eventIds;
  int lastTime;

  _FavoriteActivityGroup({
    required this.isAdd,
    required List<BrowseComicItem> items,
    required List<String> eventIds,
    required this.lastTime,
  }) : items = List<BrowseComicItem>.from(items, growable: true),
       eventIds = List<String>.from(eventIds, growable: true);

  void add(BrowseComicItem item) {
    items.add(item);
  }
}

class _StandaloneFavoriteGroup {
  final List<_PendingFavorite> favorites = <_PendingFavorite>[];

  void add(_PendingFavorite favorite) {
    favorites.add(favorite);
  }
}
