import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'scanner.dart';
import 'store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: '雲序掃書',
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff086458)),
      scaffoldBackgroundColor: const Color(0xfff6f7f3),
    ),
    home: const Library(),
  );
}

class Library extends StatefulWidget {
  const Library({super.key});
  @override
  State<Library> createState() => _LibraryState();
}

class _LibraryState extends State<Library> {
  late ScanStore store;
  List<Batch>? batches;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final path = await camera.invokeMethod<String>('directory');
      store = ScanStore(Directory(path!));
      final items = await store.list();
      if (mounted) {
        setState(() {
          batches = items;
          error = null;
        });
      }
    } on MissingPluginException {
      if (mounted) setState(() => error = '請在 iPhone 或 Android 手機上開啟掃描器。');
    } catch (e) {
      if (mounted) setState(() => error = '無法讀取本機掃描紀錄，請檢查儲存空間。');
    }
  }

  Future<void> scan() async {
    final batch = store.create();
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scanner(store: store, batch: batch),
      ),
    );
    if (batch.files.isEmpty || !mounted) return;
    load();
    review(batch);
  }

  void review(Batch batch) => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => Review(batch: batch)),
  );

  @override
  Widget build(BuildContext context) {
    final items = batches;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 26, 22, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '掃描紀錄',
                style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              const Text('照片依拍攝順序保存在這部手機。'),
              const SizedBox(height: 24),
              Expanded(
                child: error != null
                    ? Center(
                        child: TextButton(onPressed: load, child: Text(error!)),
                      )
                    : items == null
                    ? const Center(child: CircularProgressIndicator())
                    : items.isEmpty
                    ? const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.menu_book_rounded,
                              size: 72,
                              color: Color(0xff086458),
                            ),
                            SizedBox(height: 20),
                            Text(
                              '把手機固定在書本正上方',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            SizedBox(height: 8),
                            Text(
                              '讓左右兩頁完整入鏡。\n開始後，聽到提示音再翻頁。',
                              textAlign: TextAlign.center,
                              style: TextStyle(height: 1.6),
                            ),
                          ],
                        ),
                      )
                    : ListView.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const Divider(),
                        itemBuilder: (_, i) {
                          final batch = items[i];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: thumbnail(batch.files.first),
                            title: Text(
                              batch.created.toLocal().toString().substring(
                                0,
                                16,
                              ),
                            ),
                            subtitle: Text('${batch.files.length} 張'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => review(batch),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(56),
            ),
            onPressed: items == null || error != null ? null : scan,
            icon: const Icon(Icons.document_scanner_outlined),
            label: const Text('新增掃描'),
          ),
        ),
      ),
    );
  }
}

class Review extends StatefulWidget {
  const Review({super.key, required this.batch});
  final Batch batch;
  @override
  State<Review> createState() => _ReviewState();
}

class _ReviewState extends State<Review> {
  int index = 0;
  @override
  Widget build(BuildContext context) {
    final files = widget.batch.files;
    return Scaffold(
      appBar: AppBar(title: Text('第 ${index + 1} 張，共 ${files.length} 張')),
      body: PageView.builder(
        itemCount: files.length,
        onPageChanged: (i) => setState(() => index = i),
        itemBuilder: (_, i) => InteractiveViewer(
          maxScale: 6,
          child: Image.file(
            files[i],
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const Center(child: Text('無法讀取照片')),
          ),
        ),
      ),
    );
  }
}
