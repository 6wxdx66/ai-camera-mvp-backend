import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'work_store.dart';
import 'work_thumbnail.dart';
import 'work_review_page.dart';

class WorkGalleryPage extends StatefulWidget {
  const WorkGalleryPage({super.key, required this.store});
  final WorkStore store;
  @override
  State<WorkGalleryPage> createState() => _WorkGalleryPageState();
}

class _WorkGalleryPageState extends State<WorkGalleryPage> {
  final _scroll = ScrollController();
  List<SavedWork> _works = [];
  bool _loading = true;
  String? _error;
  int _query = 0;
  @override
  void initState() {
    super.initState();
    widget.store.addListener(_changed);
    _changed();
  }

  void _changed() => unawaited(_load());
  Future<void> _load() async {
    final query = ++_query;
    try {
      final works = await widget.store.load();
      if (mounted && query == _query)
        setState(() {
          _works = works;
          _loading = false;
          _error = null;
        });
    } catch (_) {
      if (mounted && query == _query)
        setState(() {
          _loading = false;
          _error = '相册暂时无法读取，照片文件已保留';
        });
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_changed);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Theme(
      data: ThemeData.dark(),
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(title: const Text('相册')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(_error!),
                    TextButton(onPressed: _load, child: const Text('重试'))
                  ]))
                : _works.isEmpty
                    ? Center(
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.photo_library_outlined, size: 40),
                        const SizedBox(height: 16),
                        const Text('还没有照片'),
                        const Text('拍下你的第一张照片'),
                        TextButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('返回拍摄'))
                      ]))
                    : Column(children: [
                        if (widget.store.loadWarnings.isNotEmpty)
                          const Padding(
                              padding: EdgeInsets.all(8),
                              child: Text('部分记录读取异常，原文件已保留。其他照片仍可查看。')),
                        Expanded(child: LayoutBuilder(builder: (context, box) {
                          final columns = MediaQuery.orientationOf(context) ==
                                  Orientation.portrait
                              ? 3
                              : (box.maxWidth / 150).floor().clamp(3, 7);
                          return GridView.builder(
                              key: const PageStorageKey('work-grid'),
                              controller: _scroll,
                              padding: const EdgeInsets.all(3),
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: columns,
                                      crossAxisSpacing: 3,
                                      mainAxisSpacing: 3),
                              itemCount: _works.length,
                              itemBuilder: (context, i) {
                                final work = _works[i];
                                final status = work.metadata?['renderStatus'];
                                final renderedPath =
                                    work.metadata?['renderedPath'];
                                final label = status == 'processing'
                                    ? '处理中'
                                    : status == 'failed'
                                        ? '处理失败'
                                        : status == 'ready'
                                            ? (renderedPath is String &&
                                                    File(renderedPath)
                                                        .existsSync()
                                                ? null
                                                : '成片缺失')
                                            : renderedPath == null
                                                ? '原片'
                                                : '状态未知';
                                return Semantics(
                                    label: '照片 ${i + 1}',
                                    button: true,
                                    child: InkWell(
                                        key: ValueKey('work-${work.requestId}'),
                                        onTap: () async {
                                          await Navigator.of(context).push(
                                              MaterialPageRoute(
                                                  builder: (_) =>
                                                      WorkDetailPager(
                                                          works:
                                                              List.of(_works),
                                                          initialIndex: i,
                                                          store:
                                                              widget.store)));
                                          if (mounted) _changed();
                                        },
                                        child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              WorkThumbnail(
                                                  work: work,
                                                  store: widget.store),
                                              if (label != null)
                                                Positioned(
                                                    left: 4,
                                                    bottom: 4,
                                                    child: DecoratedBox(
                                                        decoration:
                                                            const BoxDecoration(
                                                                color: Colors
                                                                    .black54),
                                                        child: Padding(
                                                            padding:
                                                                const EdgeInsets
                                                                    .all(3),
                                                            child: Text(label,
                                                                style: const TextStyle(
                                                                    fontSize:
                                                                        11,
                                                                    color: Colors
                                                                        .white))))),
                                            ])));
                              });
                        })),
                      ]),
      ));
}

class WorkDetailPager extends StatefulWidget {
  const WorkDetailPager(
      {super.key,
      required this.works,
      required this.initialIndex,
      required this.store});
  final List<SavedWork> works;
  final int initialIndex;
  final WorkStore store;
  @override
  State<WorkDetailPager> createState() => _WorkDetailPagerState();
}

class _WorkDetailPagerState extends State<WorkDetailPager> {
  late final PageController _pages;
  bool _zoomed = false;
  @override
  void initState() {
    super.initState();
    _pages = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Theme(
      data: ThemeData.dark(),
      child: PageView.builder(
          controller: _pages,
          itemCount: widget.works.length,
          physics: _zoomed
              ? const NeverScrollableScrollPhysics()
              : const PageScrollPhysics(),
          onPageChanged: (_) => setState(() => _zoomed = false),
          itemBuilder: (context, i) => WorkReviewPage(
              key: ValueKey(widget.works[i].requestId),
              work: widget.works[i],
              store: widget.store,
              onZoomChanged: (value) {
                if (mounted && value != _zoomed)
                  setState(() => _zoomed = value);
              })));
}
