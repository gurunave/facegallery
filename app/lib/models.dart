class Face {
  const Face({
    required this.id,
    required this.personId,
    required this.bbox,
    required this.thumbUrl,
  });

  final int id;
  final int personId;
  final List<double> bbox;
  final String thumbUrl;

  factory Face.fromJson(Map<String, dynamic> j) => Face(
    id: j['id'] as int,
    personId: j['person_id'] as int,
    bbox: [for (final v in j['bbox'] as List) (v as num).toDouble()],
    thumbUrl: j['thumb_url'] as String,
  );
}

class Photo {
  const Photo({
    required this.id,
    required this.url,
    required this.width,
    required this.height,
    required this.createdAt,
    required this.faces,
    this.hidden = false,
  });

  final int id;
  final String url;
  final int width;
  final int height;
  final DateTime createdAt;
  final List<Face> faces;

  /// Hidden from guests: not in the gallery, the live screen or downloads.
  final bool hidden;

  /// A smaller copy for grids.
  String get previewUrl => '/photos/$id/preview';

  factory Photo.fromJson(Map<String, dynamic> j) => Photo(
    id: j['id'] as int,
    url: j['url'] as String,
    width: j['width'] as int,
    height: j['height'] as int,
    createdAt: DateTime.parse(j['created_at'] as String),
    hidden: j['hidden'] as bool? ?? false,
    faces: [
      for (final f in j['faces'] as List)
        Face.fromJson(f as Map<String, dynamic>),
    ],
  );
}

class Person {
  const Person({
    required this.id,
    required this.name,
    required this.faceCount,
    required this.photoCount,
    required this.coverUrl,
  });

  final int id;
  final String? name;
  final int faceCount;
  final int photoCount;
  final String coverUrl;

  String get displayName => name ?? 'Person $id';

  factory Person.fromJson(Map<String, dynamic> j) => Person(
    id: j['id'] as int,
    name: j['name'] as String?,
    faceCount: j['face_count'] as int,
    photoCount: j['photo_count'] as int,
    coverUrl: j['cover_url'] as String,
  );
}

class PersonDetail {
  const PersonDetail({required this.person, required this.photos});

  final Person person;
  final List<Photo> photos;

  factory PersonDetail.fromJson(Map<String, dynamic> j) => PersonDetail(
    person: Person.fromJson(j),
    photos: [
      for (final p in j['photos'] as List)
        Photo.fromJson(p as Map<String, dynamic>),
    ],
  );
}

/// This phone's place on the team: asked for access, or approved by the host.
class TeamAccess {
  const TeamAccess({
    required this.id,
    required this.name,
    required this.approved,
    required this.code,
    this.whatsappUrl,
    this.token,
    this.galleryUrl,
  });

  final int id;
  final String name;
  final bool approved;

  /// Short code the team member sends the host, so the host can match the request.
  final String code;

  /// Opens WhatsApp with the request written out to the host; null until the
  /// host has set their number.
  final String? whatsappUrl;

  /// The phone's secret key. Only in the answer to the request.
  final String? token;

  /// The gallery's address for guests, for the booth's QR code.
  final String? galleryUrl;

  factory TeamAccess.fromJson(Map<String, dynamic> j) => TeamAccess(
    id: j['id'] as int,
    name: j['name'] as String,
    approved: j['status'] == 'approved',
    code: j['code'] as String,
    whatsappUrl: j['whatsapp_url'] as String?,
    token: j['token'] as String?,
    galleryUrl: j['gallery_url'] as String?,
  );
}
