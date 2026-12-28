import 'package:web/web.dart';

/// The Thermion release this gallery was built from, injected at compile time
/// by `dart compile wasm -DTHERMION_VERSION=<version>` (see tool/build.dart).
/// Falls back to 'dev' when compiled without the define (e.g. local builds).
const _kThermionVersion = String.fromEnvironment(
  'THERMION_VERSION',
  defaultValue: 'dev',
);

/// The Filament release bundled with this build. Kept in sync by hand with
/// thermion_dart/lib/filament_version.dart (generated from filament.version);
/// the gallery only displays it, so a stale value is cosmetic, not functional.
const _kFilamentVersion = String.fromEnvironment(
  'FILAMENT_VERSION',
  defaultValue: 'v1.77.2',
);

/// The rendering backend of this gallery build (`--backend`, see
/// tool/build.dart). Only the experimental WebGPU copy at /gallery/webgpu/
/// compiles with `webgpu`; WebGL2 builds leave the default.
const _kBackend =
    String.fromEnvironment('THERMION_BACKEND', defaultValue: 'opengl');

/// Path of the WebGPU copy, defined by tool/build.dart only when the same
/// deploy built it (deploy.yml). Empty for local builds and for deploys whose
/// WebGPU part failed, so the badge never links to a missing gallery.
const _kWebGPUGallery = String.fromEnvironment('THERMION_WEBGPU_GALLERY');

/// The WebGL2 gallery the WebGPU copy links back to.
const _kWebGLGallery = '/gallery/';

/// Populate the bottom-right version badge in index.html.
///
/// In embed mode (docs-site showcase iframes) the badge is hidden by CSS so it
/// doesn't duplicate the docs header; the standalone gallery page shows it.
/// The WebGPU copy marks itself experimental and links back to the WebGL2
/// gallery (on the same scene); a WebGL2 build links to the WebGPU copy only
/// when this deploy built one.
void installVersionBadge() {
  final el = document.getElementById('version-badge');
  if (el == null) return;
  final isWebGPU = _kBackend == 'webgpu';
  final backendLabel = isWebGPU ? ' · WebGPU (experimental)' : '';
  el.textContent =
      'Thermion v$_kThermionVersion · Filament $_kFilamentVersion$backendLabel';
  el.setAttribute('title', 'Built from Thermion v$_kThermionVersion');

  final example = Uri.base.queryParameters['example'];
  final queryParameters = example == null ? null : {'example': example};
  final HTMLAnchorElement? link;
  if (isWebGPU) {
    link = HTMLAnchorElement()
      ..href = Uri(
        path: _kWebGLGallery,
        queryParameters: queryParameters,
      ).toString()
      ..textContent = 'WebGL2 gallery';
  } else if (_kWebGPUGallery.isNotEmpty) {
    link = HTMLAnchorElement()
      ..href = Uri(
        path: _kWebGPUGallery,
        queryParameters: queryParameters,
      ).toString()
      ..textContent = 'WebGPU (experimental)';
  } else {
    link = null;
  }
  if (link != null) {
    // The badge is pointer-events: none unless it carries a link (index.html).
    el.classList.add('with-link');
    el.append(Text(' · '));
    el.append(link);
  }
}
