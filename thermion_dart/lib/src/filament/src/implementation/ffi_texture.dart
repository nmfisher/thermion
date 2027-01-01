import 'package:thermion_dart/thermion_dart.dart';
import 'ffi_filament_app.dart';

class FFITexture extends Texture<Pointer<TRenderTarget>> {
  final Pointer<TEngine> _engine;
  final Pointer<TTexture> pointer;

  final Pointer<TJobThread> _jobThreadHandle;

  /// Whether this wrapper owns [pointer], so that [destroy] destroys it.
  final bool _owned;
  Future<void>? _destroyFuture;

  /// A wrapper that owns [pointer]: [destroy] destroys the native texture.
  FFITexture(this._engine, this.pointer, FFIFilamentApp app) : _jobThreadHandle = app.jobThreadHandle, _owned = true;

  /// A wrapper for a texture owned elsewhere, such as an attachment read
  /// back from a render target or the dirt texture in a view's bloom options.
  ///
  /// [destroy] and [dispose] are no-ops. The owner must keep the texture alive
  /// while the borrowed wrapper or any view or render target refers to it.
  FFITexture.borrowed(this._engine, this.pointer, FFIFilamentApp app)
    : _jobThreadHandle = app.jobThreadHandle,
      _owned = false;

  Future<void> setLinearImage(
    covariant FFILinearImage image,
    PixelDataFormat format,
    PixelDataType type, {
    int level = 0,
  }) async {
    final tPixelDataFormat = format.value;
    final tPixelDataType = type.value;
    final result = await withBoolCallback((requestId, cb) {
      Texture_loadImageJobThread(
        _jobThreadHandle,
        _engine,
        pointer,
        image.pointer,
        tPixelDataFormat,
        tPixelDataType,
        level,
        requestId,
        cb,
      );
    });

    if (!result) {
      throw Exception("Failed to set linear image");
    }
  }

  /// Destroys the native texture, unless this is a borrowed wrapper
  /// (see [FFITexture.borrowed]), in which case the owner keeps it.
  @override
  Future<void> destroy() {
    if (!_owned) return Future<void>.value();
    return _destroyFuture ??= withVoidCallback((requestId, cb) {
      Engine_destroyTextureJobThread(_jobThreadHandle, _engine, pointer, requestId, cb);
    });
  }

  @override
  Future<void> dispose() => destroy();

  @override
  Future<void> generateMipmaps() async {
    await withVoidCallback(
      (requestId, cb) => Texture_generateMipMapsJobThread(_jobThreadHandle, pointer, _engine, requestId, cb),
    );
  }

  @override
  Future<int> getDepth([int level = 0]) async {
    return Texture_getDepth(pointer, level);
  }

  @override
  Future<TextureFormat> getFormat() async {
    return TextureFormat.values[Texture_getFormat(pointer)];
  }

  @override
  Future<int> getHeight([int level = 0]) async {
    return Texture_getHeight(pointer, level);
  }

  @override
  Future<int> getLevels() async {
    return Texture_getLevels(pointer);
  }

  @override
  Future<TextureSamplerType> getTarget() {
    // TODO: implement getTarget
    throw UnimplementedError();
  }

  @override
  Future<int> getWidth([int level = 0]) async {
    return Texture_getWidth(pointer, level);
  }

  @override
  Future<void> setExternalImage(externalImage) {
    // TODO: implement setExternalImage
    throw UnimplementedError();
  }

  @override
  Future<void> setImage(
    int level,
    Uint8List buffer,
    int width,
    int height,
    PixelDataFormat format,
    PixelDataType type, {
    int depth = 1,
    int xOffset = 0,
    int yOffset = 0,
    int zOffset = 0,
  }) async {
    final success = await buffer.pass(
      (bytes) => withBoolCallback((requestId, cb) {
        Texture_setImageJobThread(
          _jobThreadHandle,
          _engine,
          pointer,
          level,
          bytes.address,
          bytes.lengthInBytes,
          xOffset,
          yOffset,
          zOffset,
          width,
          height,
          depth,
          format.index,
          type.index,
          requestId,
          cb,
        );
      }),
    );

    if (!success) {
      throw Exception("Failed to set image");
    }
  }

  @override
  Future<void> setMipChain(List<TextureMipLevel> levels) async {
    if (levels.isEmpty) {
      throw ArgumentError.value(levels, 'levels', 'A mip chain must contain at least one level');
    }
    // Dart only hands out a TypedData's address as a direct argument of a leaf
    // call (the address is guaranteed to stay valid for that call alone), but
    // TMipLevel carries one pointer per level. So the chain is gathered into
    // one native buffer that the descriptors can point at safely. Both that
    // buffer and the descriptor array are only borrowed for the duration of
    // the call: Texture_setMipChainJobThread snapshots them before returning.
    var totalBytes = 0;
    for (final level in levels) {
      totalBytes += level.data.lengthInBytes;
    }
    final pixels = allocate<Uint8>(totalBytes);
    final levelPtrs = allocate<TMipLevel>(levels.length * sizeOf<TMipLevel>());
    try {
      final pixelBytes = pixels.asTypedList(totalBytes);
      final entries = <TMipLevel>[for (var i = 0; i < levels.length; i++) levelPtrs[i]];
      var offset = 0;
      for (var i = 0; i < levels.length; i++) {
        final level = levels[i];
        final size = level.data.lengthInBytes;
        pixelBytes.setRange(offset, offset + size, level.data);
        entries[i]
          ..data = pixels + offset
          ..size = size
          ..width = level.width
          ..height = level.height
          ..depth = level.depth
          ..format = level.format.value
          ..type = level.type.value;
        offset += size;
      }
      final success = await withBoolCallback(
        (requestId, cb) =>
            Texture_setMipChainJobThread(_jobThreadHandle, _engine, pointer, levelPtrs, levels.length, requestId, cb),
      );
      if (!success) {
        throw Exception("Failed to set mip chain");
      }
    } finally {
      free(levelPtrs);
      free(pixels);
    }
  }

  @override
  Future<void> setSubImage(
    int level,
    int xOffset,
    int yOffset,
    int width,
    int height,
    Uint8List buffer,
    PixelDataFormat format,
    PixelDataType type,
  ) {
    // TODO: implement setSubImage
    throw UnimplementedError();
  }

  @override
  getNativeHandle() {
    return pointer;
  }
}

class FFILinearImage extends LinearImage {
  final Pointer<TLinearImage> pointer;

  final Pointer<TJobThread> _jobThreadHandle;

  FFILinearImage(this.pointer, this._jobThreadHandle);

  static Future<FFILinearImage> createEmpty(FFIFilamentApp app, int width, int height, int channels) async {
    final imagePtr = await withPointerCallback<TLinearImage>((cb) {
      Image_createEmptyJobThread(app.jobThreadHandle, width, height, channels, cb);
    });

    return FFILinearImage(imagePtr, app.jobThreadHandle);
  }

  static Future<FFILinearImage> decode(
    FFIFilamentApp app,
    Uint8List data, {
    String name = "image",
    bool requireAlpha = false,
    bool srgb = true,
  }) async {
    final image = await app.decodeImage(data, name: name, requireAlpha: requireAlpha, srgb: srgb);
    return image as FFILinearImage;
  }

  Future<void> destroy() async {
    await withVoidCallback((requestId, cb) {
      Image_destroyJobThread(_jobThreadHandle, this.pointer, requestId, cb);
    });
  }

  @override
  Future<int> getChannels() async {
    return await withUInt32Callback((cb) {
      Image_getChannelsJobThread(_jobThreadHandle, pointer, cb);
    });
  }

  @override
  Future<int> getHeight() async {
    return await withUInt32Callback((cb) {
      Image_getHeightJobThread(_jobThreadHandle, pointer, cb);
    });
  }

  @override
  Future<int> getWidth() async {
    return await withUInt32Callback((cb) {
      Image_getWidthJobThread(_jobThreadHandle, pointer, cb);
    });
  }

  @override
  Future<Float32List> getData() async {
    final height = await getHeight();
    final width = await getWidth();
    final channels = await getChannels();

    final ptr = await withPointerCallback<Float>((cb) {
      Image_getBytesJobThread(_jobThreadHandle, pointer, cb);
    });

    return ptr.asTypedList(height * width * channels);
  }
}

class FFITextureSampler extends TextureSampler {
  final Pointer<TTextureSampler> pointer;

  final Pointer<TJobThread> _jobThreadHandle;

  FFITextureSampler(this.pointer, this._jobThreadHandle);

  static Future<FFITextureSampler> create(FFIFilamentApp app) async {
    final samplerPtr = await withPointerCallback<TTextureSampler>((cb) {
      TextureSampler_createJobThread(app.jobThreadHandle, cb);
    });

    return FFITextureSampler(samplerPtr, app.jobThreadHandle);
  }

  // static Future<FFITextureSampler> createWithFiltering(
  //     SamplerMinFilter minFilter,
  //     SamplerMagFilter magFilter,
  //     SamplerWrapMode wrapS,
  //     SamplerWrapMode wrapT,
  //     SamplerWrapMode wrapR) async {
  //   final samplerPtr = await withPointerCallback<TTextureSampler>((cb) {
  //     TextureSampler_createWithFilteringJobThread(_jobThreadHandle,
  //       TSamplerMinFilter.values[minFilter.index],
  //       TSamplerMagFilter.values[magFilter.index],
  //       TSamplerWrapMode.values[wrapS.index],
  //       TSamplerWrapMode.values[wrapT.index],
  //       TSamplerWrapMode.values[wrapR.index],
  //       cb);
  //   });

  //   return FFITextureSampler(samplerPtr, app.jobThreadHandle);
  // }

  // static Future<FFITextureSampler> createWithComparison(
  //     SamplerCompareMode compareMode,
  //     SamplerCompareFunc compareFunc) async {
  //   final samplerPtr = await withPointerCallback<TTextureSampler>((cb) {
  //     TextureSampler_createWithComparisonJobThread(_jobThreadHandle,
  //       TSamplerCompareMode.values[compareMode.index],
  //       TTextureSamplerCompareFunc.values[compareFunc.index],
  //       cb);
  //   });

  //   return FFITextureSampler(samplerPtr, app.jobThreadHandle);
  // }

  // Future<void> setMinFilter(SamplerMinFilter filter) async {
  //   await withVoidCallback((cb) {
  //     TextureSampler_setMinFilterJobThread(_jobThreadHandle,
  //       pointer,
  //       TSamplerMinFilter.values[filter.index],
  //       cb);
  //   });
  // }

  // Future<void> setMagFilter(SamplerMagFilter filter) async {
  //   await withVoidCallback((cb) {
  //     TextureSampler_setMagFilterJobThread(_jobThreadHandle,
  //       pointer,
  //       TSamplerMagFilter.values[filter.index],
  //       cb);
  //   });
  // }

  // Future<void> setWrapModeS(SamplerWrapMode mode) async {
  //   await withVoidCallback((cb) {
  //     TextureSampler_setWrapModeSJobThread(_jobThreadHandle,
  //       pointer,
  //       TSamplerWrapMode.values[mode.index],
  //       cb);
  //   });
  // }

  // Future<void> setWrapModeT(SamplerWrapMode mode) async {
  //   await withVoidCallback((cb) {
  //     TextureSampler_setWrapModeTJobThread(_jobThreadHandle,
  //       pointer,
  //       TSamplerWrapMode.values[mode.index],
  //       cb);
  //   });
  // }

  // Future<void> setWrapModeR(SamplerWrapMode mode) async {
  //   await withVoidCallback((cb) {
  //     TextureSampler_setWrapModeRJobThread(_jobThreadHandle,
  //       pointer,
  //       TSamplerWrapMode.values[mode.index],
  //       cb);
  //   });
  // }

  Future<void> setAnisotropy(double anisotropy) async {
    await withVoidCallback((requestId, cb) {
      TextureSampler_setAnisotropyJobThread(_jobThreadHandle, pointer, anisotropy, requestId, cb);
    });
  }

  // Future<void> setCompareMode(
  //     SamplerCompareMode mode, SamplerCompareFunc func) async {
  //   await withVoidCallback((cb) {
  //     TextureSampler_setCompareModeJobThread(_jobThreadHandle,
  //       pointer,
  //       TSamplerCompareMode.values[mode.index],
  //       TTextureSamplerCompareFunc.values[func.index],
  //       cb);
  //   });
  // }

  @override
  Future dispose() async {
    await withVoidCallback((requestId, cb) {
      TextureSampler_destroyJobThread(_jobThreadHandle, pointer, requestId, cb);
    });
  }
}
