import 'dart:async';

import 'package:flutter/widgets.dart' hide View;
import 'package:flutter_test/flutter_test.dart';
import 'package:thermion_flutter/src/platform/src/platform_texture_descriptor.dart';
import 'package:thermion_flutter/thermion_flutter.dart';

void main() {
  late _Plugin plugin;
  final view = _View();

  setUp(() {
    plugin = _Plugin();
    ThermionFlutterPlugin.instance = plugin;
  });
  tearDown(() => ThermionFlutterPlugin.instance = null);

  Widget surface(double width) => MediaQuery(
    data: const MediaQueryData(),
    child: Center(
      child: SizedBox(
        width: width,
        height: 50,
        child: ThermionWidgetInternal(
          view: view,
          surfaceWidgetBuilder: (_, _) => const SizedBox.expand(),
        ),
      ),
    ),
  );

  testWidgets('creates once on first layout, then debounces resizes', (
    tester,
  ) async {
    await tester.pumpWidget(surface(0));
    expect(plugin.calls, isEmpty);
    await tester.pumpWidget(surface(100));
    expect(plugin.calls, ['create 100']);
    await tester.pumpWidget(surface(100));
    await tester.pumpWidget(surface(200));
    await tester.pump(const Duration(milliseconds: 110));
    await tester.pumpWidget(surface(100));
    plugin.first.complete(_Texture(100));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    expect(plugin.calls, ['create 100']);

    await tester.pumpWidget(surface(200));
    await tester.pump(const Duration(milliseconds: 99));
    expect(plugin.calls, ['create 100']);
    await tester.pump(const Duration(milliseconds: 1));
    expect(plugin.calls, ['create 100', 'resize 200']);
  });

  testWidgets('returning to the current size cancels a pending resize', (
    tester,
  ) async {
    plugin.first.complete(_Texture(100));
    await tester.pumpWidget(surface(100));
    await tester.pump();

    await tester.pumpWidget(surface(200));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpWidget(surface(100));
    await tester.pump(const Duration(milliseconds: 110));
    expect(plugin.calls, ['create 100']);

    await tester.pumpWidget(surface(200));
    await tester.pump(const Duration(milliseconds: 100));
    expect(plugin.calls, ['create 100', 'resize 200']);
  });

  testWidgets('keeps a resize requested while the first create is pending', (
    tester,
  ) async {
    await tester.pumpWidget(surface(100));
    await tester.pumpWidget(surface(200));
    await tester.pump(const Duration(milliseconds: 110));
    expect(plugin.calls, ['create 100']);
    plugin.first.complete(_Texture(100));
    await tester.pump();
    expect(plugin.calls, ['create 100', 'resize 200']);
  });

  testWidgets('can retry after the platform returns no surface', (
    tester,
  ) async {
    plugin.first.complete(null);
    await tester.pumpWidget(surface(100));
    await tester.pumpWidget(surface(100));
    expect(plugin.calls, ['create 100', 'create 100']);
  });
}

class _Plugin implements ThermionFlutterPlugin {
  late final first = Completer<PlatformTextureDescriptor?>();
  final calls = <String>[];

  @override
  bool get supportsStagedTextureResize => false;

  @override
  Future<PlatformTextureDescriptor?> createTextureAndBindToView(
    View view,
    int width,
    int height,
  ) {
    calls.add('create $width');
    return first.future;
  }

  @override
  Future<PlatformTextureDescriptor> resizeTexture(
    PlatformTextureDescriptor texture,
    View view,
    int width,
    int height,
  ) async {
    calls.add('resize $width');
    return _Texture(width);
  }

  @override
  Future<void> destroyTextureForView(View view) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _View implements View {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Texture extends PlatformTextureDescriptor {
  _Texture(int width)
    : super(flutterTextureId: 1, hardwareId: 1, width: width, height: 50);
  @override
  Future<void> destroy() async {}
  @override
  Future<void> markTextureFrameAvailable() async {}
}
