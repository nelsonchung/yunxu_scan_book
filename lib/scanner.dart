import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'detector.dart';
import 'store.dart';

const camera = MethodChannel('book/camera');

Widget thumbnail(File file) => ClipRRect(
  borderRadius: BorderRadius.circular(8),
  child: Image.file(
    file,
    width: 48,
    height: 54,
    cacheWidth: 144,
    fit: BoxFit.cover,
    errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
  ),
);

class Scanner extends StatefulWidget {
  const Scanner({
    super.key,
    required this.store,
    required this.batch,
    this.elapsed,
  });
  final ScanStore store;
  final Duration Function()? elapsed;
  final Batch batch;
  @override
  State<Scanner> createState() => _ScannerState();
}

class _ScannerState extends State<Scanner> with WidgetsBindingObserver {
  final detector = PageDetector();
  final clock = Stopwatch()..start();
  Map<dynamic, dynamic>? preview;
  bool active = false, busy = false, opening = false, background = false;
  String? error;
  Uint8List? latest;
  String status = '對齊書頁後開始掃描';
  int revision = 0;
  late final int initialCount;
  List<File> get files => widget.batch.files;

  @override
  void initState() {
    super.initState();
    initialCount = files.length;
    if (initialCount > 0) status = '請翻到下一頁再開始，首張會直接追加';
    WidgetsBinding.instance.addObserver(this);
    camera.setMethodCallHandler(receive);
    start();
  }

  Future<void> start() async {
    if (opening || background || !mounted) return;
    setState(() {
      opening = true;
      error = null;
    });
    try {
      final result = await camera.invokeMapMethod('start');
      if (mounted && !background) setState(() => preview = result);
    } catch (e) {
      if (mounted && !background) {
        setState(
          () => error = e is PlatformException && e.code == 'permission'
              ? '請在系統設定中允許使用相機'
              : '無法啟動相機，請重試',
        );
      }
    } finally {
      opening = false;
    }
  }

  Future<void> stop() async {
    try {
      await camera.invokeMethod('stop');
    } on PlatformException {
      /* Camera may already be disconnected. */
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      setState(() {
        background = true;
        active = false;
        preview = null;
        latest = null;
        detector.reset();
        status = '已暫停';
      });
      stop();
    } else if (state == AppLifecycleState.resumed && background) {
      background = false;
      start();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    camera.setMethodCallHandler(null);
    stop();
    super.dispose();
  }

  Future<void> receive(MethodCall call) async {
    if (!mounted || background) return;
    if (call.method == 'error') {
      setState(() {
        active = false;
        preview = null;
        latest = null;
        error = '相機連線中斷，請重試';
      });
      await stop();
      return;
    }
    if (call.method != 'frame' || preview == null || busy) return;
    final frame = call.arguments as Uint8List;
    if (frame.length != 19200) return;
    latest = frame;
    if (!active) return;
    if (detector.add(frame, widget.elapsed?.call() ?? clock.elapsed)) {
      unawaited(capture());
    } else if (status != detector.status) {
      setState(() => status = detector.status);
    }
  }

  void toggle() {
    setState(() {
      active = !active;
      detector.reset();
      status = active ? '等待畫面穩定' : '已暫停';
    });
  }

  Future<void> capture({bool replace = false}) async {
    if (busy || preview == null) return;
    final frame = latest;
    setState(() => busy = true);
    try {
      final path = await camera.invokeMethod<String>('capture');
      await widget.store.save(widget.batch, File(path!), replace: replace);
      if (frame != null) detector.commit(frame);
      if (replace) {
        await ResizeImage.resizeIfNeeded(
          144,
          null,
          FileImage(files.last),
        ).evict();
      }
      revision++;
      status = active ? '等待翻頁' : '已儲存';
      try {
        await camera.invokeMethod('beep');
      } on PlatformException {
        /* Photo already saved. */
      }
    } catch (e) {
      active = false;
      detector.reset();
      status = '拍攝或儲存失敗，請檢查空間後補拍';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = preview;
    final ready = data != null && !busy;
    return PopScope(
      canPop: !busy,
      child: Theme(
        data: ThemeData.dark(),
        child: Scaffold(
          backgroundColor: const Color(0xff101816),
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: Text('已儲存 ${files.length} 張'),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(context),
                child: const Text('完成'),
              ),
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: Center(
                    child: error != null
                        ? TextButton.icon(
                            onPressed: start,
                            icon: const Icon(Icons.refresh),
                            label: Text(error!),
                          )
                        : data == null
                        ? const CircularProgressIndicator()
                        : AspectRatio(
                            aspectRatio: data['width'] / data['height'],
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                RotatedBox(
                                  quarterTurns: data['quarterTurns'] ?? 0,
                                  child: Texture(textureId: data['texture']),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      border: Border.all(color: Colors.white54),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    busy ? '正在儲存…' : status,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xff9ce8ca),
                      fontSize: 16,
                    ),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    TextButton(
                      onPressed: ready && files.length > initialCount
                          ? () => capture(replace: true)
                          : null,
                      child: Column(
                        children: [
                          if (files.isNotEmpty)
                            KeyedSubtree(
                              key: ValueKey(revision),
                              child: thumbnail(files.last),
                            )
                          else
                            const Icon(Icons.photo_outlined),
                          const Text('重拍上張'),
                        ],
                      ),
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xff9ce8ca),
                        foregroundColor: Colors.black,
                        minimumSize: const Size(120, 56),
                      ),
                      onPressed: ready ? toggle : null,
                      icon: Icon(active ? Icons.pause : Icons.play_arrow),
                      label: Text(
                        active
                            ? '暫停'
                            : files.isEmpty
                            ? '開始掃描'
                            : '繼續掃描',
                      ),
                    ),
                    TextButton(
                      onPressed: ready ? capture : null,
                      child: const Column(
                        children: [
                          Icon(Icons.camera_alt_outlined),
                          Text('手動拍攝'),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
