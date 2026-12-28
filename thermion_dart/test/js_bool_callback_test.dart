@TestOn('js')
library;

import 'package:test/test.dart';

import '../lib/src/bindings/src/js_interop.dart';

void main() {
  test('boolean jobs share a table entry and route out-of-order results by ID', () async {
    final signatures = <String>[];
    final requests = <int>[];
    final pointers = <int>[];
    late JSFunction complete;
    final module = JSObject();
    module.setProperty(
      'addFunction'.toJS,
      ((JSFunction callback, JSString signature) {
        signatures.add(signature.toDart);
        complete = callback;
        return 42;
      }).toJS,
    );
    module.setProperty(
      '_View_isScreenSpaceRefractionEnabledJobThread'.toJS,
      ((int thread, int view, int requestId, int callback) {
        requests.add(requestId);
        pointers.add(callback);
      }).toJS,
    );
    NativeLibrary.instance = module as NativeLibrary;

    Future<bool> query() =>
        withBoolCallback((id, cb) => View_isScreenSpaceRefractionEnabledJobThread(nullptr, nullptr, id, cb));

    final first = query();
    final second = query();
    expect(signatures, ['vii']);
    expect(pointers, [42, 42]);
    expect(requests[0], isNot(requests[1]));
    complete.callAsFunction(null, requests[1].toJS, 0.toJS);
    complete.callAsFunction(null, requests[1].toJS, 1.toJS);
    complete.callAsFunction(null, requests[0].toJS, 1.toJS);
    expect(await Future.wait([first, second]), [true, false]);
  });
}
