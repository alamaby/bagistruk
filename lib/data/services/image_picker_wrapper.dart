import 'package:image_picker/image_picker.dart';

abstract interface class IImagePicker {
  Future<List<XFile>> pickMultiImage({
    int? imageQuality,
    double? maxWidth,
    double? maxHeight,
  });
  Future<XFile?> pickImage({
    required ImageSource source,
    int? imageQuality,
    double? maxWidth,
    double? maxHeight,
  });
}

class ImagePickerAdapter implements IImagePicker {
  const ImagePickerAdapter(this._inner);

  final ImagePicker _inner;

  @override
  Future<List<XFile>> pickMultiImage({
    int? imageQuality,
    double? maxWidth,
    double? maxHeight,
  }) => _inner.pickMultiImage(
    imageQuality: imageQuality,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
  );

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    int? imageQuality,
    double? maxWidth,
    double? maxHeight,
  }) => _inner.pickImage(
    source: source,
    imageQuality: imageQuality,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
  );
}
