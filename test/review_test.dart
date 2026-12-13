import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yunxu_scan_book/review.dart';
import 'package:yunxu_scan_book/scanner.dart';
import 'package:yunxu_scan_book/store.dart';

class _Store extends ScanStore {
  _Store() : super(Directory('test'));
  @override
  Future<void> save(Batch batch, File temporary, {bool replace = false}) async {
    expect(replace, isFalse);
    batch.files.add(temporary);
  }
}

void main() {
  late _Store store;
  late Batch batch;
  late List<dynamic> exports;
  setUp(() {
    store = _Store();
    batch = store.create()..files.addAll([File('1.jpg'), File('2.jpg')]);
    exports = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(camera, (call) async {
          switch (call.method) {
            case 'start':
              return {'texture': 0, 'width': 480, 'height': 640};
            case 'capture':
              return '3.jpg';
            case 'exportPdf':
              exports.add(call.arguments);
              if (exports.length == 3) throw PlatformException(code: 'storage');
              return exports.length != 1;
            default:
              return null;
          }
        });
  });

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('resume appends to same batch and focuses the new photo', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Review(store: store, batch: batch),
      ),
    );
    await tap(tester, '繼續掃描');
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '重拍上張'))
          .onPressed,
      isNull,
    );
    await tap(tester, '手動拍攝');
    await tap(tester, '完成');
    expect(find.text('第 3 張，共 3 張'), findsOneWidget);
    expect(batch.files.map((file) => file.path), ['1.jpg', '2.jpg', '3.jpg']);
  });

  testWidgets(
    'ordered export handles whole, split direction, cancel and failure',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Review(store: store, batch: batch),
        ),
      );
      await tap(tester, '匯出 PDF');
      await tap(tester, '儲存 PDF（2 頁）');
      expect(find.text('已取消匯出'), findsOneWidget);
      expect(exports.single, {
        'paths': ['1.jpg', '2.jpg'],
        'split': 0.0,
        'rtl': false,
      });
      await tap(tester, '右頁先');
      tester.widget<Slider>(find.byType(Slider)).onChanged!(43);
      await tester.pump();
      await tap(tester, '儲存 PDF（4 頁）');
      expect(exports.last, {
        'paths': ['1.jpg', '2.jpg'],
        'split': 0.43,
        'rtl': true,
      });
      await tap(tester, '左頁先');
      await tap(tester, '儲存 PDF（4 頁）');
      expect(exports.last['rtl'], false);
      expect(find.textContaining('匯出失敗'), findsOneWidget);
      await tester.tap(find.byTooltip('關閉設定'));
      await tester.pumpAndSettle();
      expect(find.text('繼續掃描'), findsOneWidget);
    },
  );
}
