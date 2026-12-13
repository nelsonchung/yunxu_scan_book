import 'package:material_ui/material_ui.dart';

import 'scanner.dart';
import 'store.dart';

enum _Layout { whole, leftFirst, rightFirst }

class Review extends StatefulWidget {
  const Review({super.key, required this.store, required this.batch});
  final ScanStore store;
  final Batch batch;

  @override
  State<Review> createState() => _ReviewState();
}

class _ReviewState extends State<Review> {
  var pages = PageController(keepPage: false);
  int index = 0;
  bool configuring = false;
  bool saving = false;
  String? result;
  _Layout layout = _Layout.whole;
  int percent = 50;
  bool get split => layout != _Layout.whole;
  int get count => widget.batch.files.length;

  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  Future<void> resume() async {
    final before = count;
    final route = MaterialPageRoute<void>(
      builder: (_) => Scanner(store: widget.store, batch: widget.batch),
    );
    await Navigator.push(context, route);
    if (!mounted || count == before) return;
    final previous = pages;
    setState(() {
      index = count - 1;
      pages = PageController(initialPage: index, keepPage: false);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
  }

  Future<void> export() async {
    if (saving) return;
    setState(() => saving = true);
    String message;
    try {
      final saved = await camera.invokeMethod<bool>('exportPdf', {
        'paths': widget.batch.files.map((file) => file.path).toList(),
        'split': split ? percent / 100 : 0.0,
        'rtl': layout == _Layout.rightFirst,
      });
      message = saved == true ? 'PDF 已儲存' : '已取消匯出';
    } catch (_) {
      message = '匯出失敗，請確認照片可讀取且儲存空間足夠。';
    }
    if (!mounted) return;
    setState(() {
      saving = false;
      result = message;
    });
  }

  Widget photo(int i) => Center(
    child: Stack(
      children: [
        Image.file(
          widget.batch.files[i],
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const Text('無法讀取照片'),
        ),
        if (configuring && split)
          Positioned.fill(
            child: LayoutBuilder(
              builder: (_, size) => Stack(
                children: [
                  Positioned(
                    left: size.maxWidth * percent / 100 - 1.5,
                    top: 0,
                    bottom: 0,
                    child: const ColoredBox(
                      color: Color(0xff00ffcb),
                      child: SizedBox(width: 3),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final total = count * (split ? 2 : 1);
    return PopScope(
      canPop: !saving && !configuring,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !saving) setState(() => configuring = false);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: configuring
              ? IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: '關閉設定',
                  onPressed: saving
                      ? null
                      : () => setState(() => configuring = false),
                )
              : null,
          title: Text('第 ${index + 1} 張，共 $count 張'),
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: PageView.builder(
                  key: ValueKey(pages),
                  controller: pages,
                  itemCount: count,
                  onPageChanged: (i) => setState(() => index = i),
                  itemBuilder: (_, i) => configuring
                      ? photo(i)
                      : InteractiveViewer(maxScale: 6, child: photo(i)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: saving
                    ? const Column(
                        children: [
                          LinearProgressIndicator(),
                          SizedBox(height: 12),
                          Text('正在匯出 PDF，請稍候…'),
                        ],
                      )
                    : configuring
                    ? Column(
                        children: [
                          if (result != null)
                            Text(result!, textAlign: TextAlign.center),
                          SegmentedButton<_Layout>(
                            segments: const [
                              ButtonSegment(
                                value: _Layout.whole,
                                label: Text('整張'),
                              ),
                              ButtonSegment(
                                value: _Layout.leftFirst,
                                label: Text('左頁先'),
                              ),
                              ButtonSegment(
                                value: _Layout.rightFirst,
                                label: Text('右頁先'),
                              ),
                            ],
                            showSelectedIcon: false,
                            selected: {layout},
                            onSelectionChanged: (value) =>
                                setState(() => layout = value.single),
                          ),
                          const SizedBox(height: 12),
                          if (split) ...[
                            Text('整本共用分割線 $percent% · 左右滑動檢查各張'),
                            Slider(
                              value: percent.toDouble(),
                              min: 20,
                              max: 80,
                              divisions: 60,
                              onChanged: (value) =>
                                  setState(() => percent = value.round()),
                            ),
                          ] else
                            const Text('每張照片輸出一頁，保留原圖'),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(50),
                            ),
                            onPressed: export,
                            icon: const Icon(Icons.save_alt),
                            label: Text('儲存 PDF（$total 頁）'),
                          ),
                        ],
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: resume,
                              icon: const Icon(Icons.add_a_photo_outlined),
                              label: const Text('繼續掃描'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: () => setState(() {
                                configuring = true;
                                result = null;
                              }),
                              icon: const Icon(Icons.picture_as_pdf_outlined),
                              label: const Text('匯出 PDF'),
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
