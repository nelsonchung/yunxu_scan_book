import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:yunxu_scan_book/detector.dart';

Uint8List page(int shift) => Uint8List.fromList(
  List.generate(160 * 120, (i) {
    final x = i % 160;
    final y = i ~/ 160;
    return (y + shift) % 8 < 2 && x % 10 < 8 ? 40 : 210;
  }),
);

void main() {
  late PageDetector detector;
  final first = page(0);
  final second = page(3);
  final blank = Uint8List(160 * 120)..fillRange(0, 160 * 120, 190);
  bool add(Uint8List f, int ms) => detector.add(f, Duration(milliseconds: ms));
  int replay(Uint8List f, int start, int count) => List.generate(
    count,
    (i) => add(f, start + i * 125),
  ).where((fired) => fired).length;

  setUp(() => detector = PageDetector());

  test(
    'first page needs 800ms and capture remains locked until acknowledged',
    () {
      expect(replay(first, 0, 7), 0);
      expect(add(first, 800), isTrue);
      expect(replay(second, 900, 12), 0);
      detector.commit(first);
      expect(replay(first, 2500, 12), 0);
      expect(replay(second, 4000, 12), 1);
    },
  );

  test(
    'transient obstruction and exposure changes do not duplicate the page',
    () {
      detector.commit(first);
      expect(replay(blank, 0, 4), 0);
      expect(replay(first, 500, 12), 0);
      final brighter = Uint8List.fromList(first.map((v) => v + 20).toList());
      expect(replay(brighter, 2000, 12), 0);
      final covered = Uint8List.fromList(first)..fillRange(0, 160 * 20, 30);
      expect(replay(covered, 3500, 12), 0);
    },
  );

  test('blur and pauses in the stream cannot establish stability', () {
    expect(replay(blank, 0, 12), 0);
    expect(detector.status, contains('對焦'));
    expect(add(first, 1500), isFalse);
    expect(add(first, 3000), isFalse);
    expect(replay(first, 3125, 6), 0);
    expect(add(first, 3875), isTrue);
  });

  test('failed capture retries after reset and preserves the saved page', () {
    final buffer = Uint8List.fromList(first);
    detector.commit(buffer);
    buffer.setAll(0, second);
    expect(replay(buffer, 0, 8), 1);
    detector.reset();
    expect(replay(first, 1000, 8), 0);
    expect(replay(second, 2000, 8), 1);
    detector.commit(second);
    expect(replay(second, 3000, 8), 0);
  });

  test('motion restarts the stable interval', () {
    expect(replay(first, 0, 5), 0);
    expect(replay(second, 625, 5), 0);
    expect(replay(first, 1250, 7), 0);
    expect(add(first, 2050), isTrue);
  });

  test('rejects invalid input before storing it', () {
    expect(() => detector.commit(Uint8List(1)), throwsArgumentError);
    expect(() => add(Uint8List(1), 0), throwsArgumentError);
  });

  test('50 synthetic turns produce 51 captures including the first spread', () {
    var captures = 0;
    var ms = 0;
    void feed(Uint8List frame) {
      if (add(frame, ms)) {
        captures++;
        detector.commit(frame);
      }
      ms += 125;
    }

    for (var spread = 0; spread <= 50; spread++) {
      if (spread > 0) {
        for (var i = 0; i < 4; i++) {
          feed(page(spread + i));
        }
      }
      final stable = page(spread * 3);
      for (var i = 0; i < 18; i++) {
        feed(stable);
      }
      expect(captures, spread + 1);
    }
  });
}
