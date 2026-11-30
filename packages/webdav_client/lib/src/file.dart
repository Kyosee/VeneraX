class File {
  String? path;
  bool? isDir;
  String? name;
  String? mimeType;
  int? size;
  String? eTag;
  DateTime? cTime;
  DateTime? mTime;
  final bool _sizeWasOmitted;

  /// Unlike [size], this stays null when the listing omits the content length.
  int? get reportedSize => _sizeWasOmitted ? null : size;

  File({
    this.path,
    this.isDir,
    this.name,
    this.mimeType,
    this.size,
    bool sizeWasOmitted = false,
    this.eTag,
    this.cTime,
    this.mTime,
  }) : _sizeWasOmitted = sizeWasOmitted;
}
