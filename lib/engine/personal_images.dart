import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Decode once at import time. Reading and shelf animations only use the
/// bounded, application-owned still image, never the picker URI or original.
Future<Uint8List> preparePersonalImage(
  String path, {
  bool cover = false,
}) async {
  final file = File(path);
  final bytes = await file.length();
  if (bytes == 0 || bytes > 20 * 1024 * 1024) {
    throw const FormatException('请选择 20 MiB 以内的图片');
  }
  final buffer = await ui.ImmutableBuffer.fromFilePath(path);
  return _prepareImageBuffer(buffer, cover: cover);
}

Future<Uint8List> preparePersonalImageBytes(
  Uint8List bytes, {
  bool cover = false,
}) async {
  if (bytes.isEmpty || bytes.length > 20 * 1024 * 1024) {
    throw const FormatException('请选择 20 MiB 以内的图片');
  }
  return _prepareImageBuffer(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    cover: cover,
  );
}

Future<Uint8List> _prepareImageBuffer(
  ui.ImmutableBuffer buffer, {
  required bool cover,
}) async {
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width, height = descriptor.height;
    if (width <= 0 || height <= 0 || width * height > 80000000) {
      throw const FormatException('图片尺寸过大，请先缩小图片');
    }
    final limit = cover ? 1440 : 2048;
    final scale = (limit / (width > height ? width : height)).clamp(0.0, 1.0);
    codec = await descriptor.instantiateCodec(
      targetWidth: (width * scale).round().clamp(1, limit),
      targetHeight: (height * scale).round().clamp(1, limit),
    );
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null || data.lengthInBytes > 16 * 1024 * 1024) {
      throw const FormatException('图片处理未完成，请选择较小的图片');
    }
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException('无法读取这张图片，请选择 PNG、JPEG 或 WebP 图片');
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
