import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../camera/capture_request.dart';
import '../works/work_store.dart';
import 'edit_recipe.dart';
import 'editor_controller.dart';
import 'editor_filter_catalog.dart';
import 'editor_render_adapter.dart';
import 'crop_surface.dart';
import '../native/camera_bridge.dart';

class PhotoEditorPage extends StatefulWidget {
  const PhotoEditorPage({super.key, required this.work, required this.store});
  final SavedWork work;
  final WorkStore store;
  @override
  State<PhotoEditorPage> createState() => _PhotoEditorPageState();
}

class _PhotoEditorPageState extends State<PhotoEditorPage> {
  EditSession? _session;
  EditorController? _editor;
  ImageProvider? _provider;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  Size? _imageSize;
  String? _error;
  bool _busy = false, _allowPop = false, _prompt = false;
  String _ratio = '自由';
  int _loadGeneration = 0;
  EditorRenderAdapter _renderer = EditorRenderAdapter();
  bool get _formal => _renderer.supportsFormalRender;
  EditorFilterCatalog _filters =
      const EditorFilterCatalog([EditorFilterCatalog.original]);
  EditRecipe? _savedRecipe;
  bool _filterCatalogFailed = false;
  bool _confirmCrop = false;
  Timer? _previewTimer;
  int _previewSequence = 0;
  String? _previewPath, _previewError;
  EditRecipe? _previewIntent;

  void _invalidatePreview() {
    ++_previewSequence;
    _previewTimer?.cancel();
    final path = _previewPath;
    _previewPath = null;
    if (path != null) unawaited(_deletePreview(path));
  }

  Future<void> _deletePreview(String path) async {
    final file = File(path);
    unawaited(FileImage(file).evict());
    try {
      await file.delete();
    } on FileSystemException {
      // Android may already have evicted this temporary file.
    }
  }

  void _schedulePreview() {
    if (!_formal || _editor == null || _busy) return;
    final recipe = _editor!.current;
    if (_previewIntent?.same(recipe) == true) return;
    _confirmCrop = false;
    _invalidatePreview();
    _previewError = null;
    _previewIntent = recipe;
    if (!_filters.supports(recipe.filter)) return;
    final sequence = _previewSequence;
    final work = widget.work;
    _previewTimer = Timer(const Duration(milliseconds: 350), () async {
      String? ownedPath;
      try {
        final cache = await getTemporaryDirectory();
        if (!mounted || sequence != _previewSequence) return;
        final request = _renderer.formalRequest(recipe);
        final renderId = 'preview_${CaptureRequest.newId()}';
        final result = await CameraBridge.renderCombined({
          ...request,
          'inputPath': work.path,
          'requestId': work.requestId,
          'renderId': renderId,
          'preview': true
        });
        final path = result['renderedPath'];
        if (path is String &&
            p.equals(p.dirname(p.normalize(path)), p.normalize(cache.path)) &&
            RegExp(r'^edit_preview_[0-9a-f-]+\.jpg$')
                .hasMatch(p.basename(path))) {
          ownedPath = path;
        }
        if (!mounted || sequence != _previewSequence) return;
        if (ownedPath == null ||
            result['success'] != true ||
            result['renderVersion'] != 2 ||
            result['renderId'] != renderId ||
            result['requestId'] != work.requestId ||
            result['originalPath'] is! String ||
            !p.equals(result['originalPath'] as String, work.path) ||
            !EditorRenderAdapter.matchesRecipe(result, request, recipe) ||
            !await File(ownedPath).exists()) {
          throw StateError('预览回执与本次编辑不匹配');
        }
        if (!mounted || sequence != _previewSequence) return;
        setState(() => _previewPath = ownedPath);
        ownedPath = null;
      } catch (error) {
        if (mounted && sequence == _previewSequence) {
          setState(() => _previewError = _renderError(error, preview: true));
        }
      } finally {
        if (ownedPath != null) await _deletePreview(ownedPath);
      }
    });
  }

  String _renderError(Object error, {required bool preview}) {
    if (error is PlatformException &&
        const {'UNKNOWN_FILTER', 'LUT_LOAD_FAILED', 'FILTER_NOT_READY'}
            .contains(error.code)) {
      return '滤镜资源不可用，请重试或选择其他滤镜';
    }
    return preview ? '正式预览未完成，请重试' : '成片保存失败，原片、旧成片和草稿已保留，请重试';
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    try {
      final renderer = EditorRenderAdapter(
          capabilities: await CameraBridge.getRenderCapabilities()
              .catchError((Object _) => <String, dynamic>{}));
      EditorFilterCatalog? catalog;
      try {
        catalog = await EditorFilterCatalog.load();
      } catch (_) {
        // The original and the user's existing photos remain available.
      }
      final session = await widget.store.loadEditSession(widget.work);
      if (!await File(widget.work.path).exists())
        throw StateError('原片已丢失，暂时无法编辑；已有成片仍可在详情查看');
      if (!mounted || generation != _loadGeneration) return;
      _renderer = renderer;
      _filters =
          catalog ?? const EditorFilterCatalog([EditorFilterCatalog.original]);
      _filterCatalogFailed = catalog == null;
      EditRecipe resolved(EditRecipe recipe) =>
          recipe.copy(filter: _filters.resolve(recipe.filter));
      _savedRecipe = resolved(session.savedRecipe);
      _session = session;
      _editor?.dispose();
      _editor = EditorController(resolved(session.initial))
        ..addListener(_changed);
      _previewIntent = null;
      _schedulePreview();
      if (_listener != null) _stream?.removeListener(_listener!);
      _error = null;
      _imageSize = null;
      _provider = ResizeImage(FileImage(File(widget.work.path)),
          width: 1280, height: 1280, policy: ResizeImagePolicy.fit);
      _stream = _provider!.resolve(ImageConfiguration.empty);
      _listener = ImageStreamListener((info, sync) {
        if (mounted && generation == _loadGeneration)
          setState(() => _imageSize =
              Size(info.image.width.toDouble(), info.image.height.toDouble()));
      }, onError: (Object error, StackTrace? stack) {
        if (mounted && generation == _loadGeneration)
          setState(() => _error = '原片无法解码，未修改作品');
      });
      _stream!.addListener(_listener!);
      setState(() {});
      if (session.warning != null)
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted)
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(session.warning!)));
        });
    } catch (error) {
      if (mounted && generation == _loadGeneration)
        setState(() => _error = '无法开始编辑：$error');
    }
  }

  void _changed() {
    if (_editor != null) {
      _schedulePreview();
    }
    if (mounted) setState(() {});
  }

  Future<void> _exit() async {
    if (!mounted) return;
    setState(() => _allowPop = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _save({bool exit = true}) async {
    if (_busy || _editor == null || _error != null || _imageSize == null)
      return;
    setState(() => _busy = true);
    try {
      final recipe = _editor!.current;
      await widget.store.saveEditDraft(
          widget.work,
          EditDraft(
              workId: widget.work.requestId,
              requestId: widget.work.requestId,
              originalReference: _session!.originalReference,
              recipe: recipe,
              updatedAt: DateTime.now().toUtc(),
              captureRecipe: _session!.captureRecipe,
              committedAtEntry: _session!.committedRecipe));
      if (!mounted) return;
      _editor!.saved();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('编辑草稿已保存，照片未重新渲染')));
      if (exit) await _exit();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('草稿保存失败，原片和成片未改变，请重试')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _back() async {
    if (_busy || _prompt) return;
    if (_editor?.dirty != true) {
      await _exit();
      return;
    }
    _prompt = true;
    final route = DialogRoute<String>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('保留编辑草稿？'),
                content: const Text('照片尚未改变。可以保存草稿，或放弃本次草稿。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, 'continue'),
                      child: const Text('继续编辑')),
                  TextButton(
                      onPressed: () => Navigator.pop(context, 'discard'),
                      child: const Text('放弃修改')),
                  TextButton(
                      onPressed: () => Navigator.pop(context, 'save'),
                      child: const Text('保存草稿'))
                ]));
    final choice = await Navigator.of(context, rootNavigator: true).push(route);
    await route.completed;
    _prompt = false;
    if (!mounted) return;
    if (choice == 'save') {
      await _save();
    }
    if (choice == 'discard') {
      setState(() => _busy = true);
      try {
        await widget.store.discardEditDraft(widget.work);
        await _exit();
      } catch (_) {
        if (mounted)
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('放弃草稿未能写入，请重试')));
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _commit() async {
    final recipe = _editor?.current;
    if (_busy ||
        _error != null ||
        recipe == null ||
        !_filters.supports(recipe.filter) ||
        recipe.same(_savedRecipe!)) return;
    setState(() => _busy = true);
    _invalidatePreview();
    _previewIntent = null;
    try {
      await widget.store.commitEdit(widget.work, recipe);
      if (!mounted) return;
      _editor!.saved();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('高清成片已保存')));
      await _exit();
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(_renderError(error, preview: false))));
    } finally {
      if (mounted && !_allowPop) {
        setState(() => _busy = false);
        _schedulePreview();
      }
    }
  }

  Future<void> _restore() async {
    final action = await showModalBottomSheet<String>(
        context: context,
        builder: (context) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                  title: const Text('重置当前工具'),
                  onTap: () => Navigator.pop(context, 'tool')),
              ListTile(
                  title: const Text('恢复进入编辑时的状态'),
                  onTap: () => Navigator.pop(context, 'entry')),
              ListTile(
                  title: const Text('恢复原片（仅修改草稿）'),
                  onTap: () => Navigator.pop(context, 'original'))
            ])));
    if (!mounted || _editor == null) return;
    if (action == 'tool') {
      if (_editor!.tool == EditTool.crop) _ratio = '自由';
      _editor!.resetCurrent();
    }
    if (action == 'entry') {
      _ratio = '自由';
      _editor!.restoreEntry();
    }
    if (action == 'original') {
      _ratio = '自由';
      _editor!.restoreOriginal();
    }
  }

  @override
  void dispose() {
    _invalidatePreview();
    ++_loadGeneration;
    if (_listener != null) _stream?.removeListener(_listener!);
    _editor?.removeListener(_changed);
    _editor?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final editor = _editor;
    final usable = editor != null && _imageSize != null && _error == null;
    final supported =
        editor != null && _filters.supports(editor.current.filter);
    const tools = {
      EditTool.crop: '裁剪',
      EditTool.exposure: '曝光',
      EditTool.contrast: '对比度',
      EditTool.saturation: '饱和度',
      EditTool.filter: '滤镜',
    };
    return PopScope(
        canPop: _allowPop || (!_busy && editor?.dirty != true),
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) unawaited(_back());
        },
        child: Theme(
            data: ThemeData.dark(),
            child: Scaffold(
              backgroundColor: Colors.black,
              appBar: AppBar(
                  leading: IconButton(
                      tooltip: '取消编辑',
                      onPressed: _busy ? null : _back,
                      icon: const Icon(Icons.close)),
                  title: const Text('编辑'),
                  actions: [
                    if (_formal)
                      TextButton(
                          onPressed: usable &&
                                  !_busy &&
                                  supported &&
                                  !editor.current.same(_savedRecipe!)
                              ? _commit
                              : null,
                          child: const Text('保存成片')),
                    TextButton(
                        onPressed:
                            usable && !_busy && editor.dirty ? _save : null,
                        child: Text(_busy ? '保存中…' : '保存草稿'))
                  ]),
              body: SafeArea(
                  child: Column(children: [
                if (usable)
                  Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                              !supported
                                  ? '原有滤镜不可用，请明确选择替换滤镜'
                                  : _previewError ??
                                      (!_formal
                                          ? '交互预览 · 当前只能保存草稿'
                                          : _filterCatalogFailed
                                              ? '滤镜目录读取失败'
                                              : _previewPath != null &&
                                                      (editor.tool !=
                                                              EditTool.crop ||
                                                          _confirmCrop)
                                                  ? '正式算法降采样预览'
                                                  : '交互预览 · 等待正式算法确认'),
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.white70)),
                          if (supported && _previewError != null)
                            TextButton(
                                onPressed: _busy
                                    ? null
                                    : () {
                                        _previewIntent = null;
                                        _changed();
                                      },
                                child: const Text('重试预览')),
                        ],
                      )),
                Expanded(
                    child: _error != null
                        ? Center(
                            child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(_error!,
                                          textAlign: TextAlign.center),
                                      TextButton(
                                          onPressed: _load,
                                          child: const Text('重试读取'))
                                    ])))
                        : !usable
                            ? const Center(child: CircularProgressIndicator())
                            : Padding(
                                padding: const EdgeInsets.all(16),
                                child: _previewPath != null &&
                                        (editor.tool != EditTool.crop ||
                                            _confirmCrop)
                                    ? Image.file(File(_previewPath!),
                                        fit: BoxFit.contain,
                                        errorBuilder: (_, __, ___) => Center(
                                            child: TextButton(
                                                onPressed: _busy
                                                    ? null
                                                    : () {
                                                        _previewIntent = null;
                                                        _changed();
                                                      },
                                                child:
                                                    const Text('预览图片无法打开，重试'))))
                                    : CropSurface(
                                        imageSize: _imageSize!,
                                        crop: editor.current.crop,
                                        ratio:
                                            CropMath.ratio(_ratio, _imageSize!),
                                        active: editor.tool == EditTool.crop,
                                        onChanged: (crop) {
                                          if (!_busy)
                                            editor.update(editor.current
                                                .copy(crop: crop));
                                        },
                                        image: ColorFiltered(
                                            colorFilter: ColorFilter.matrix(
                                                EditorRenderAdapter()
                                                    .previewMatrix(
                                                        editor.preview)),
                                            child: Image(
                                                image: _provider!,
                                                fit: BoxFit.fill))))),
                if (usable && _formal && editor.tool == EditTool.crop)
                  TextButton(
                      onPressed: _previewPath == null
                          ? null
                          : () => setState(() => _confirmCrop = !_confirmCrop),
                      child: Text(_confirmCrop ? "返回裁剪" : "查看正式预览")),
                if (usable) ...[
                  if (editor.tool == EditTool.crop)
                    SizedBox(
                        height: 52,
                        child: ListView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            children: [
                              for (final choice in [
                                '自由',
                                '原始',
                                '1:1',
                                '4:3',
                                '16:9'
                              ])
                                Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 3),
                                    child: ChoiceChip(
                                        label: Text(_imageSize!.width <
                                                _imageSize!.height
                                            ? choice == '4:3'
                                                ? '3:4'
                                                : choice == '16:9'
                                                    ? '9:16'
                                                    : choice
                                            : choice),
                                        selected: _ratio == choice,
                                        onSelected: _busy
                                            ? null
                                            : (_) {
                                                setState(() => _ratio = choice);
                                                editor.update(editor.current
                                                    .copy(
                                                        crop: CropMath.fitRatio(
                                                            editor.current.crop,
                                                            CropMath.ratio(
                                                                choice,
                                                                _imageSize!),
                                                            _imageSize!
                                                                .aspectRatio)));
                                              })),
                              TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () {
                                          setState(() => _ratio = '自由');
                                          editor.resetCurrent();
                                        },
                                  child: const Text('重置裁剪'))
                            ]))
                  else if (editor.tool == EditTool.filter)
                    _filterControls(editor, supported)
                  else
                    SizedBox(
                        height: 88,
                        child: Column(children: [
                          Text(
                              '${tools[editor.tool]} ${(editor.value * 100).round()}'),
                          Row(children: [
                            Expanded(
                                child: Slider(
                                    key: ValueKey('edit-${editor.tool.name}'),
                                    value: editor.value,
                                    min: -1,
                                    max: 1,
                                    onChanged: _busy ? null : editor.setValue)),
                            TextButton(
                                onPressed: _busy ? null : editor.resetCurrent,
                                child: const Text('重置'))
                          ])
                        ])),
                  SizedBox(
                      height: 56,
                      child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          children: [
                            for (final tool in EditTool.values)
                              Padding(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 3),
                                  child: ChoiceChip(
                                      label: Text(tools[tool]!),
                                      selected: editor.tool == tool,
                                      onSelected: _busy
                                          ? null
                                          : (_) => editor.select(tool))),
                            TextButton(
                                onPressed: _busy ? null : _restore,
                                child: const Text('恢复'))
                          ])),
                ],
              ])),
            )));
  }

  Widget _filterControls(EditorController editor, bool supported) {
    final selected = _filters.find(editor.current.filter['id']);
    final strength = editor.current.filter['strength'];
    final percent = strength is num ? strength.toDouble() * 100 : 0.0;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SizedBox(
        height: 67,
        child: ListView.separated(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          scrollDirection: Axis.horizontal,
          itemCount: _filters.filters.length,
          separatorBuilder: (_, __) => const SizedBox(width: 6),
          itemBuilder: (context, index) {
            final filter = _filters.filters[index];
            return ChoiceChip(
              key: ValueKey('editor-filter-${filter.id}'),
              selected: supported && filter.id == selected?.id,
              onSelected: _busy ? null : (_) => editor.selectFilter(filter),
              showCheckmark: false,
              label: Column(mainAxisSize: MainAxisSize.min, children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Image.asset(filter.thumbnail,
                      width: 43,
                      height: 29,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const SizedBox(
                          width: 43,
                          height: 29,
                          child: Icon(Icons.photo_outlined, size: 18))),
                ),
                Text(filter.name, style: const TextStyle(fontSize: 12)),
              ]),
            );
          },
        ),
      ),
      if (supported && selected != null && selected.id != 'original')
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            Text(
                '强度 ${percent.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}%'),
            Expanded(
                child: Slider(
              key: const ValueKey('editor-filter-strength'),
              value: percent.clamp(0, 100),
              min: 0,
              max: 100,
              onChanged: _busy
                  ? null
                  : (value) => editor.setFilterStrength(selected, value),
            )),
          ]),
        ),
    ]);
  }
}
