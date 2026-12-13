import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yunxu_scan_book/scanner.dart';
import 'package:yunxu_scan_book/store.dart';

class MemoryStore extends ScanStore {
  MemoryStore() : super(Directory('test'));
  bool fail = true;
  @override
  Future<void> save(Batch batch, File temporary, {bool replace = false}) async {
    if (fail) throw const FileSystemException('full');
    if (!replace) batch.files.add(temporary);
  }
}

void main() {
  testWidgets(
    'failed auto capture pauses, manual retry commits once and suppresses duplicate',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(camera, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'start' => {'texture': 0, 'width': 480, 'height': 640},
          'capture' => 'test.jpg',
          _ => null,
        };
      });
      final store = MemoryStore();
      final batch = store.create();
      int ms = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scanner(
            store: store,
            batch: batch,
            elapsed: () => Duration(milliseconds: ms),
          ),
        ),
      );
      await tester.pump();
      final frame = Uint8List.fromList(
        List.generate(19200, (i) => i ~/ 160 % 6 == 0 ? 40 : 220),
      );
      Future<void> replay() async {
        for (var i = 0; i < 12; i++) {
          ms += 125;
          await messenger.handlePlatformMessage(
            camera.name,
            camera.codec.encodeMethodCall(MethodCall('frame', frame)),
            (_) {},
          );
          await tester.pump();
        }
      }

      await tester.tap(find.text('開始掃描'));
      await replay();
      expect(find.textContaining('儲存失敗'), findsOneWidget);
      expect(calls, ['start', 'capture']);
      store.fail = false;
      await tester.tap(find.text('手動拍攝'));
      await tester.pump();
      await tester.pump();
      expect(find.text('已儲存 1 張'), findsOneWidget);
      await tester.tap(find.text('繼續掃描'));
      await replay();
      expect(calls, ['start', 'capture', 'capture', 'beep']);
      await tester.pumpWidget(const SizedBox());
      expect(calls.last, 'stop');
    },
  );
}
