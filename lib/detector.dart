import 'dart:typed_data';

/// Consumes 160 × 120 luminance samples. All thresholds are initial estimates
/// for a stationary camera and need calibration against physical books.
class PageDetector {
  static const _width = 160;
  static const _height = 120;
  static const _settle = Duration(milliseconds: 800);
  static const _maxGap = Duration(milliseconds: 400);

  Uint8List? _saved;
  Uint8List? _anchor;
  Duration? _lastTime;
  Duration _since = Duration.zero;
  bool _pending = false;
  String _status = '等待畫面穩定';
  String get status => _status;

  /// Resume or retry without discarding the last successful capture.
  void reset() {
    _anchor = null;
    _lastTime = null;
    _pending = false;
    _status = _saved == null ? '等待畫面穩定' : '等待翻頁';
  }

  /// Call only once the photo is safely stored, including manual captures.
  void commit(Uint8List frame) {
    _validate(frame);
    _saved = Uint8List.fromList(frame);
    reset();
  }

  /// Returns true just once until [commit] or [reset]. Pass monotonic time.
  bool add(Uint8List frame, Duration elapsed) {
    _validate(frame);
    if (_pending) return false;

    final previous = _lastTime;
    _lastTime = elapsed;
    final anchor = _anchor;
    // Compare to the beginning of the stable interval, so slow movement
    // cannot accumulate unnoticed across many individually small steps.
    if (anchor == null ||
        previous == null ||
        elapsed < previous ||
        elapsed - previous > _maxGap ||
        _changedTiles(anchor, frame) >= 2) {
      _anchor = Uint8List.fromList(frame);
      _since = elapsed;
    }

    final saved = _saved;
    if (saved != null) {
      final changed = _changedTiles(saved, frame);
      if (changed < 6) {
        _status = changed < 2 ? '等待翻頁' : '變化較小，可手動拍攝';
        return false;
      }
    }
    if (elapsed - _since < _settle) {
      _status = '等待畫面穩定';
      return false;
    }
    if (!_hasDetail(frame)) {
      _status = '請確認對焦或手動拍攝';
      return false;
    }
    _status = '拍攝中';
    _pending = true;
    return true;
  }

  static void _validate(Uint8List frame) {
    if (frame.length != _width * _height) {
      throw ArgumentError.value(
        frame.length,
        'frame.length',
        '需要 160 × 120 灰階影格',
      );
    }
  }

  // Discount local brightness shifts from auto-exposure or soft shadows.
  // Require changes across several tiles to ignore isolated fingers or glare.
  static int _changedTiles(Uint8List a, Uint8List b) {
    const w = _width ~/ 4;
    const h = _height ~/ 4;
    var tiles = 0;
    for (var y = 0; y < _height; y += h) {
      for (var x = 0; x < _width; x += w) {
        var sum = 0;
        var squares = 0;
        for (var row = y; row < y + h; row++) {
          final start = row * _width + x;
          for (var i = start; i < start + w; i++) {
            final d = a[i] - b[i];
            sum += d;
            squares += d * d;
          }
        }
        const count = w * h;
        final variance = squares / count - (sum / count) * (sum / count);
        if (variance > 14 * 14) tiles++;
      }
    }
    return tiles;
  }

  // A coarse Laplacian rejects flat or heavily defocused frames. This is
  // not a full-resolution focus measurement.
  static bool _hasDetail(Uint8List frame) {
    var edges = 0;
    for (var y = 1; y < _height - 1; y++) {
      for (var x = 1; x < _width - 1; x++) {
        final i = y * _width + x;
        final laplacian =
            4 * frame[i] -
            frame[i - 1] -
            frame[i + 1] -
            frame[i - _width] -
            frame[i + _width];
        if (laplacian.abs() >= 48) edges++;
      }
    }
    return edges > frame.length ~/ 50;
  }
}
