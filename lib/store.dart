import 'dart:io';

class Batch {
  Batch._(this.created, this._directory, this.files);

  final DateTime created;
  final Directory _directory;
  final List<File> files;
  bool _saving = false;
}

class ScanStore {
  ScanStore(Directory root) : _scans = Directory('${root.path}/scans');

  final Directory _scans;
  static final _photoName = RegExp(r'/(\d+)\.jpg$');

  Batch create() {
    final now = DateTime.now();
    final directory = Directory('${_scans.path}/${now.microsecondsSinceEpoch}');
    return Batch._(now, directory, []);
  }

  static int _number(File file) =>
      int.parse(_photoName.firstMatch(file.path)![1]!);

  Future<List<Batch>> list() async {
    final batches = <Batch>[];
    if (!await _scans.exists()) return batches;
    await for (final folder in _scans.list(followLinks: false)) {
      if (folder is! Directory) continue;
      final id = int.tryParse(folder.path.split('/').last);
      if (id == null || id < 0 || id > 8640000000000000000) continue;
      final files = <File>[];
      await for (final file in folder.list(followLinks: false)) {
        if (file is File && _photoName.hasMatch(file.path)) files.add(file);
      }
      if (files.isEmpty) continue;
      files.sort((a, b) => _number(a).compareTo(_number(b)));
      batches.add(
        Batch._(DateTime.fromMicrosecondsSinceEpoch(id), folder, files),
      );
    }
    return batches..sort((a, b) => b.created.compareTo(a.created));
  }

  Future<void> save(Batch batch, File temporary, {bool replace = false}) async {
    if (batch._saving) throw StateError('拍攝尚未完成');
    if (replace && batch.files.isEmpty) throw StateError('沒有可重拍的照片');
    batch._saving = true;
    try {
      if (await temporary.length() == 0) {
        throw const FileSystemException('照片為空');
      }
      final directory = batch._directory;
      await directory.create(recursive: true);
      final next = batch.files.isEmpty ? 1 : _number(batch.files.last) + 1;
      final target = replace
          ? batch.files.last
          : File('${directory.path}/$next.jpg');
      if (!replace && await target.exists()) {
        throw FileSystemException('照片已存在，請重新讀取掃描紀錄', target.path);
      }
      // Stage on the destination volume so a failed copy cannot damage a retake.
      final pending = File('${target.path}.pending');
      try {
        await temporary.copy(pending.path);
        await pending.rename(target.path);
      } finally {
        await _discard(pending);
      }
      if (!replace) batch.files.add(target);
      await _discard(temporary);
    } finally {
      batch._saving = false;
    }
  }

  static Future<void> _discard(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Cache cleanup must not turn a committed photo into a failed capture.
    }
  }
}
