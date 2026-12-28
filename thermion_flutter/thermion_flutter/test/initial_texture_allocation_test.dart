import 'dart:async';

import 'package:flutter/widgets.dart' hide View;
import 'package:flutter_test/flutter_test.dart';
import 'package:thermion_flutter/src/platform/src/platform_texture_descriptor.dart';
import 'package:thermion_flutter/thermion_flutter.dart';

void main() {
  late _Plugin plugin;
  late List<View> preparedViews;
  final view = _View();

  setUp(() {
    preparedViews = [];
    plugin = _Plugin();
    ThermionFlutterPlugin.instance = plugin;
  });
  tearDown(() => ThermionFlutterPlugin.instance = null);

  Widget surface(double width, {View? replacement}) => MediaQuery(
    data: const MediaQueryData(),
    child: Center(
      child: SizedBox(
        width: width,
        height: 50,
        child: ThermionWidgetInternal(
          key: const ValueKey('surface'),
          view: replacement ?? view,
          onTexturePreparing: (_) async =>
              preparedViews.add(replacement ?? view),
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
    plugin.initialTextureCompleter.complete(_Texture(100));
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
    plugin.initialTextureCompleter.complete(_Texture(100));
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

  testWidgets('zero size cancels a resize queued behind creation', (
    tester,
  ) async {
    await tester.pumpWidget(surface(100));
    await tester.pumpWidget(surface(200));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(surface(0));

    plugin.initialTextureCompleter.complete(_Texture(100));
    await tester.pump();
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
    plugin.initialTextureCompleter.complete(_Texture(100));
    await tester.pump();
    expect(plugin.calls, ['create 100', 'resize 200']);
  });

  testWidgets(
    'disposal during creation skips preparation and releases the binding once',
    (tester) async {
      await tester.pumpWidget(surface(100));
      await tester.pumpWidget(const SizedBox());
      expect(plugin.destroyedViews, isEmpty);

      plugin.initialTextureCompleter.complete(_Texture(100));
      await tester.pump();
      expect(preparedViews, isEmpty);
      expect(plugin.destroyedViews, [view]);
    },
  );

  testWidgets('a replacement view gets its own texture at the same size', (
    tester,
  ) async {
    final replacement = _View();
    await tester.pumpWidget(surface(100));
    await tester.pumpWidget(surface(100, replacement: replacement));
    plugin.initialTextureCompleter.complete(_Texture(100));
    await tester.pump();

    expect(plugin.createdViews, [view, replacement]);
    expect(preparedViews, [replacement]);
    expect(plugin.destroyedViews, [view]);

    await tester.pumpWidget(const SizedBox());
    expect(plugin.destroyedViews, [view, replacement]);
  });

  testWidgets('returning to the first view discards its outdated creation', (
    tester,
  ) async {
    await tester.pumpWidget(surface(100));
    await tester.pumpWidget(surface(100, replacement: _View()));
    await tester.pumpWidget(surface(100));
    plugin.initialTextureCompleter.complete(_Texture(100));
    await tester.pump();

    expect(plugin.createdViews, [view, view]);
    expect(preparedViews, [view]);
  });

  testWidgets('can retry after the platform returns no surface', (
    tester,
  ) async {
    plugin.initialTextureCompleter.complete(null);
    await tester.pumpWidget(surface(100));
    await tester.pumpWidget(surface(100));
    expect(plugin.calls, ['create 100', 'create 100']);
    expect(preparedViews, [view]);
  });
}

class _Plugin implements ThermionFlutterPlugin {
  late final initialTextureCompleter = Completer<PlatformTextureDescriptor?>();
  final calls = <String>[];
  final createdViews = <View>[];
  final destroyedViews = <View>[];

  @override
  bool get supportsStagedTextureResize => false;

  @override
  Future<PlatformTextureDescriptor?> createTextureAndBindToView(
    View view,
    int width,
    int height,
  ) {
    calls.add('create $width');
    createdViews.add(view);
    return createdViews.length == 1
        ? initialTextureCompleter.future
        : Future.value(_Texture(width));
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
  Future<void> destroyTextureForView(View view) async {
    destroyedViews.add(view);
  }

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
