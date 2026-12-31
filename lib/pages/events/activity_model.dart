abstract class Activity {
  final String id;
  final int timestamp;
  final String? sourceKey;

  /// The underlying event IDs that form this activity.
  ///
  /// The purpose is auditing, debugging and future re-aggregation. The
  /// activity model itself should not store direct database row objects.
  final List<String> eventIds;

  Activity({
    required this.id,
    required this.timestamp,
    this.sourceKey,
    List<String> eventIds = const [],
  }) : eventIds = List.unmodifiable(eventIds);
}

class ImageFavoriteAttachment {
  final int page;
  final String imageKey;
  final String? eid;
  final int? ep;
  final String epName;
  final int time;
  final String eventId;

  const ImageFavoriteAttachment({
    required this.page,
    required this.imageKey,
    this.eid,
    this.ep,
    required this.epName,
    required this.time,
    required this.eventId,
  });
}

class ReadingActivity extends Activity {
  final String comicId;
  final String title;
  final String? cover;
  final String? chapterId;
  final int? page;
  final int? durationMs;
  final List<ImageFavoriteAttachment> collectedImages;

  ReadingActivity({
    required super.id,
    required super.timestamp,
    super.sourceKey,
    super.eventIds,
    required this.comicId,
    required this.title,
    this.cover,
    this.chapterId,
    this.page,
    this.durationMs,
    List<ImageFavoriteAttachment> collectedImagesValue = const [],
  }) : collectedImages = List.unmodifiable(collectedImagesValue);
}

class BrowseComicItem {
  final String comicId;
  final String title;
  final String? cover;
  final String? sourceKey;
  final String? author;
  final List<String>? tags;
  final int lastViewTime;
  final int viewCount;
  final List<String> eventIds;

  BrowseComicItem({
    required this.comicId,
    required this.title,
    this.cover,
    this.sourceKey,
    this.author,
    this.tags,
    required this.lastViewTime,
    required this.viewCount,
    List<String> eventIdsValue = const [],
  }) : eventIds = List.unmodifiable(eventIdsValue);

  factory BrowseComicItem.fromMap(Map<String, dynamic> map) {
    return BrowseComicItem(
      comicId: map['comicId']?.toString() ?? 'unknown',
      title: map['title']?.toString() ?? 'Unknown Comic',
      cover: map['cover'] as String?,
      sourceKey: map['sourceKey'] as String?,
      author: map['author'] as String?,
      tags: (map['tags'] as List?)?.map((e) => e.toString()).toList(),
      lastViewTime: (map['lastViewTime'] as num?)?.toInt() ?? 0,
      viewCount: (map['viewCount'] as num?)?.toInt() ?? 1,
      eventIdsValue:
          (map['eventIds'] as List?)?.map((e) => e.toString()).toList() ??
          const [],
    );
  }
}

class BrowseActivity extends Activity {
  final List<BrowseComicItem> items;
  final int totalViewCount;

  BrowseActivity({
    required super.id,
    required super.timestamp,
    super.sourceKey,
    super.eventIds,
    required List<BrowseComicItem> itemsValue,
    required this.totalViewCount,
  }) : items = List.unmodifiable(itemsValue);
}

class FavoriteActivity extends Activity {
  final bool isAdd;
  final List<BrowseComicItem> items;

  FavoriteActivity({
    required super.id,
    required super.timestamp,
    super.sourceKey,
    super.eventIds,
    required this.isAdd,
    required List<BrowseComicItem> itemsValue,
  }) : items = List.unmodifiable(itemsValue);

  String? get firstTitle => items.isNotEmpty ? items.first.title : null;
  String? get firstCover => items.isNotEmpty ? items.first.cover : null;
}

class ImageFavoriteActivity extends Activity {
  final String comicId;
  final String title;
  final String? chapterId;
  final String epName;
  final List<ImageFavoriteAttachment> images;

  ImageFavoriteActivity({
    required super.id,
    required super.timestamp,
    super.sourceKey,
    super.eventIds,
    required this.comicId,
    required this.title,
    this.chapterId,
    required this.epName,
    List<ImageFavoriteAttachment> imagesValue = const [],
  }) : images = List.unmodifiable(imagesValue);
}

class ImageCaptureActivity extends Activity {
  final String comicId;
  final int? comicType;
  final String title;
  final String? cover;
  final List<String> imagePaths;
  final int createdAt;

  String get imagePath => imagePaths.isNotEmpty ? imagePaths.first : '';

  ImageCaptureActivity({
    required super.id,
    required super.timestamp,
    super.sourceKey,
    super.eventIds,
    required this.comicId,
    this.comicType,
    required this.title,
    this.cover,
    List<String> imagePaths = const [],
    required this.createdAt,
  }) : imagePaths = List.unmodifiable(imagePaths);
}

class SearchActivity extends Activity {
  final String query;
  final bool isAggregatedSearch;
  final List<Object?> rawOptions;

  SearchActivity({
    required super.id,
    required super.timestamp,
    super.sourceKey,
    super.eventIds,
    required this.query,
    required this.isAggregatedSearch,
    List<Object?> rawOptionsValue = const [],
  }) : rawOptions = List.unmodifiable(rawOptionsValue);
}

class FallbackActivity extends Activity {
  final String rawType;
  final String description;
  final Map<String, dynamic>? rawMetadata;

  FallbackActivity({
    required super.id,
    required super.timestamp,
    super.sourceKey,
    super.eventIds,
    required this.rawType,
    required this.description,
    Map<String, dynamic>? rawMetadataValue,
  }) : rawMetadata = rawMetadataValue == null
           ? null
           : Map.unmodifiable(rawMetadataValue);
}
