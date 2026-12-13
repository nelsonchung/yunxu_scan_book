import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yunxu_scan_book/store.dart';

void main() {
  late Directory root;
  late ScanStore store;
  late File temp;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('scan_store_');
    store = ScanStore(root);
    temp = File('${root.path}/capture.jpg');
  });
  tearDown(() => root.delete(recursive: true));

  test('empty batches are lazy; photos and batches reopen in order', () async {
    final first = store.create();
    expect(await root.list().toList(), isEmpty);
    expect(await store.list(), isEmpty);
    for (var i = 1; i <= 12; i++) {
      await store.save(first, await temp.writeAsString('$i'));
      expect(await temp.exists(), isFalse);
    }
    final second = store.create();
    await store.save(second, await temp.writeAsString('new'));
    await File('${second.files.single.path}.pending').writeAsString('partial');

    final reopened = await ScanStore(root).list();
    expect(reopened.map((b) => b.created), [second.created, first.created]);
    expect(reopened.first.files, hasLength(1));
    expect(
      await Future.wait(reopened.last.files.map((f) => f.readAsString())),
      List.generate(12, (i) => '${i + 1}'),
    );
  });

  test('retake only changes the last photo after successful write', () async {
    final batch = store.create();
    await expectLater(store.save(batch, temp, replace: true), throwsStateError);
    await store.save(batch, await temp.writeAsString('first'));
    await store.save(batch, await temp.writeAsString('last'));
    await temp.writeAsString('');
    await expectLater(
      store.save(batch, temp, replace: true),
      throwsA(isA<FileSystemException>()),
    );
    expect(await batch.files.last.readAsString(), 'last');
    await store.save(batch, await temp.writeAsString('retake'), replace: true);
    expect(batch.files, hasLength(2));
    expect(await temp.exists(), isFalse);
    final files = (await store.list()).single.files;
    expect(await files.first.readAsString(), 'first');
    expect(await files.last.readAsString(), 'retake');
  });

  test(
    'staging failures preserve the original and release the save lock',
    () async {
      final batch = store.create();
      await store.save(batch, await temp.writeAsString('original'));
      final blocker = await Directory('${batch.files.last.path}.pending')
          .create();
      await temp.writeAsString('new');
      await expectLater(
        store.save(batch, temp, replace: true),
        throwsA(isA<FileSystemException>()),
      );
      expect(await batch.files.last.readAsString(), 'original');
      await blocker.delete();
      await store.save(batch, temp, replace: true);
      expect(await batch.files.last.readAsString(), 'new');
    },
  );
}
