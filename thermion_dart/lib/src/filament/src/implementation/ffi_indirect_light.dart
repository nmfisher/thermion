import 'package:thermion_dart/src/bindings/heap_buffer.dart' as heap;
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_texture.dart';
import 'package:thermion_dart/thermion_dart.dart';

class FFIIndirectLight extends IndirectLight {
  final Pointer<TEngine> engine;
  final Pointer<TIndirectLight> pointer;
  final Texture? _irradianceTexture;
  final Texture? _reflectionsTexture;

  final FFIFilamentApp _app;

  FFIIndirectLight._(this.engine, this.pointer, this._irradianceTexture, this._reflectionsTexture, this._app);

  static Future<FFIIndirectLight> fromIrradianceTexture(
    FFIFilamentApp app,
    Texture irradianceTexture, {
    Texture? reflectionsTexture,
    double intensity = 30000,
  }) async {
    final engine = app.engine;
    var indirectLight = await withPointerCallback<TIndirectLight>((cb) {
      Engine_buildIndirectLightFromIrradianceTextureJobThread(
        app.jobThreadHandle,
        engine,
        reflectionsTexture?.getNativeHandle() ?? nullptr,
        irradianceTexture.getNativeHandle(),
        intensity,
        cb,
      );
    });
    if (indirectLight == nullptr) {
      throw Exception("Failed to create indirect light");
    }
    return FFIIndirectLight._(engine, indirectLight, irradianceTexture, reflectionsTexture, app);
  }

  static Future<FFIIndirectLight> fromIrradianceHarmonics(
    FFIFilamentApp app,
    Float32List irradianceHarmonics, {
    Texture? reflectionsTexture,
    double intensity = 30000,
  }) async {
    const coefficientCount = 27;
    if (irradianceHarmonics.length != coefficientCount) {
      throw ArgumentError.value(
        irradianceHarmonics.length,
        'irradianceHarmonics.length',
        'Expected 27 floats for nine RGB spherical harmonics coefficients',
      );
    }
    final engine = app.engine;

    final indirectLight = await withPointerCallback<TIndirectLight>((cb) {
      heap.TypedDataListPass([irradianceHarmonics]).passSync((buffers) {
        // The job-thread entry point copies all coefficients before returning.
        final bytes = buffers.single;
        final coefficients = bytes.buffer.asFloat32List(bytes.offsetInBytes, coefficientCount);
        Engine_buildIndirectLightFromIrradianceHarmonicsJobThread(
          app.jobThreadHandle,
          engine,
          (reflectionsTexture as FFITexture?)?.pointer ?? nullptr,
          coefficients.address,
          intensity,
          cb,
        );
      });
    });
    if (indirectLight == nullptr) {
      throw Exception("Failed to create indirect light");
    }
    return FFIIndirectLight._(engine, indirectLight, null, reflectionsTexture, app);
  }

  Future rotate(Matrix3 rotation) async {
    IndirectLight_setRotation(this.pointer, rotation.storage.address);

    if (FILAMENT_WASM) {
      //stackRestore(stackPtr);
      rotation.storage.free();
    }
  }

  Future destroy() async {
    await withVoidCallback(
      (requestId, cb) => Engine_destroyIndirectLightJobThread(_app.jobThreadHandle, engine, pointer, requestId, cb),
    );

    if (_irradianceTexture != null || _reflectionsTexture != null) {
      // The indirect light references these textures. Engine destruction is
      // queued, so drain it before releasing the referenced textures.
      await _app.flush();
    }

    if (_irradianceTexture != null) {
      await withVoidCallback(
        (requestId, cb) => Engine_destroyTextureJobThread(
          _app.jobThreadHandle,
          engine,
          _irradianceTexture.getNativeHandle(),
          requestId,
          cb,
        ),
      );
    }

    if (_reflectionsTexture != null && _reflectionsTexture != _irradianceTexture) {
      await withVoidCallback(
        (requestId, cb) => Engine_destroyTextureJobThread(
          _app.jobThreadHandle,
          engine,
          _reflectionsTexture.getNativeHandle(),
          requestId,
          cb,
        ),
      );
    }
  }
}
