import 'dart:typed_data';

import 'package:photo_manager/photo_manager.dart';

/// A photo in the phone's gallery.
class GalleryItem {
  const GalleryItem({
    required this.id,
    required this.name,
    required this.added,
    this.mimeType,
  });

  final String id;
  final String name;
  final DateTime added;
  final String? mimeType;

  /// Whether the server can read it. Cameras often save RAW files too
  /// (.CR3, .NEF, .ARW); those are skipped.
  bool get isUploadable {
    final mime = mimeType?.toLowerCase();
    if (mime != null && mime.isNotEmpty) {
      return mime == 'image/jpeg' ||
          mime == 'image/jpg' ||
          mime == 'image/png' ||
          mime == 'image/webp';
    }
    final lower = name.toLowerCase();
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp');
  }
}

/// A folder of photos in the phone's gallery, such as "Camera Connect".
class GalleryAlbum {
  const GalleryAlbum(this.id, this.name);

  final String id;
  final String name;
}

enum GalleryAccess { all, some, none }

/// The phone's photo gallery, as far as DSLR mode needs it.
abstract class PhoneGallery {
  /// Asks to see the phone's photos.
  Future<GalleryAccess> askAccess();

  /// Opens the phone's settings for this app.
  Future<void> openSettings();

  /// The phone's photo folders.
  Future<List<GalleryAlbum>> albums();

  /// Photos added to the gallery at or after [since], newest first.
  /// Only from [albumId] when it is given.
  Future<List<GalleryItem>> addedSince(DateTime since, {String? albumId});

  /// The photo as a JPEG, at most about [maxSide] pixels on its short side.
  Future<Uint8List> read(String id, {int maxSide});
}

/// The real gallery, through the photo_manager plugin (Android MediaStore).
class DevicePhoneGallery implements PhoneGallery {
  static const _imagesOnly = RequestType.image;

  @override
  Future<GalleryAccess> askAccess() async {
    final state = await PhotoManager.requestPermissionExtend(
      requestOption: const PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: _imagesOnly,
          mediaLocation: false,
        ),
      ),
    );
    return switch (state) {
      PermissionState.authorized => GalleryAccess.all,
      PermissionState.limited => GalleryAccess.some,
      _ => GalleryAccess.none,
    };
  }

  @override
  Future<void> openSettings() => PhotoManager.openSetting();

  @override
  Future<List<GalleryAlbum>> albums() async {
    final paths = await PhotoManager.getAssetPathList(
      type: _imagesOnly,
      hasAll: false,
    );
    final albums = [for (final p in paths) GalleryAlbum(p.id, p.name)];
    albums.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return albums;
  }

  @override
  Future<List<GalleryItem>> addedSince(
    DateTime since, {
    String? albumId,
  }) async {
    final filter = FilterOptionGroup(
      imageOption: const FilterOption(
        sizeConstraint: SizeConstraint(ignoreSize: true),
      ),
      // On Android "create date" is when the file was added to the gallery,
      // not when the camera took it, so a camera with a wrong clock still works.
      createTimeCond: DateTimeCond(
        min: since,
        max: DateTime.now().add(const Duration(days: 1)),
      ),
      orders: [const OrderOption(type: OrderOptionType.createDate)],
    );
    final paths = await PhotoManager.getAssetPathList(
      type: _imagesOnly,
      hasAll: albumId == null,
      onlyAll: albumId == null,
      filterOption: filter,
    );
    final path = albumId == null
        ? paths.firstOrNull
        : paths.where((p) => p.id == albumId).firstOrNull;
    if (path == null) return const [];
    final assets = await path.getAssetListPaged(page: 0, size: 100);
    return [
      for (final a in assets)
        GalleryItem(
          id: a.id,
          name: a.title ?? await a.titleAsync,
          added: a.createDateTime,
          mimeType: a.mimeType,
        ),
    ];
  }

  @override
  Future<Uint8List> read(String id, {int maxSide = 2048}) async {
    final asset = await AssetEntity.fromId(id);
    if (asset == null) {
      throw const GalleryReadError('The photo is gone from the phone.');
    }
    // A shrunken copy: DSLR photos are 10–25 MB, the server keeps 2048 px.
    // It is turned the right way up, as the camera held it.
    final bytes = await asset.thumbnailDataWithSize(
      ThumbnailSize(maxSide, maxSide),
      quality: 90,
    );
    if (bytes != null && bytes.isNotEmpty) return bytes;
    final original = await asset.originBytes;
    if (original != null && original.isNotEmpty) return original;
    throw const GalleryReadError("The photo couldn't be read.");
  }
}

class GalleryReadError implements Exception {
  const GalleryReadError(this.message);
  final String message;

  @override
  String toString() => message;
}
