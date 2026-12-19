import 'dart:io';

import 'package:flutter/material.dart';

/// One image widget for every artwork surface: local file, file:// URI or
/// authenticated remote URL. Keeps WebDAV/Emby posters working without each
/// screen re-implementing the branch.
class WowArt extends StatelessWidget {
  const WowArt({
    super.key,
    required this.url,
    this.headers = const {},
    this.fit = BoxFit.cover,
    this.fallback,
    this.cacheWidth = 480,
  });

  final String? url;
  final Map<String, String> headers;
  final BoxFit fit;
  final Widget? fallback;

  /// 解码宽度上限：避免 2000–4000px 海报直接按全尺寸解码打爆核显显存与主线程。
  final int? cacheWidth;

  @override
  Widget build(BuildContext context) {
    final u = url;
    final placeholder = fallback ?? const SizedBox.shrink();
    if (u == null || u.isEmpty || u.startsWith('seewow:')) return placeholder;
    if (u.startsWith('file://')) {
      final path = Uri.tryParse(u)?.toFilePath();
      if (path == null) return placeholder;
      return Image.file(
        File(path),
        fit: fit,
        cacheWidth: cacheWidth,
        errorBuilder: (_, _, _) => placeholder,
      );
    }
    if (u.startsWith('/')) {
      return Image.file(
        File(u),
        fit: fit,
        cacheWidth: cacheWidth,
        errorBuilder: (_, _, _) => placeholder,
      );
    }
    return Image.network(
      u,
      fit: fit,
      cacheWidth: cacheWidth,
      headers: headers.isEmpty ? null : headers,
      errorBuilder: (_, _, _) => placeholder,
    );
  }
}
