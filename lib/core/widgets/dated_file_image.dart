import 'package:flutter/painting.dart';

/// A picture of the disk that counts as another picture once its file is
/// written again. Flutter keeps decoded pictures by path: a file exported
/// twice under the same name would go on showing the first one.
class DatedFileImage extends FileImage {
  final DateTime modified;

  const DatedFileImage(super.file, this.modified);

  @override
  bool operator ==(Object other) =>
      super == other && other is DatedFileImage && other.modified == modified;

  @override
  int get hashCode => Object.hash(super.hashCode, modified);
}
