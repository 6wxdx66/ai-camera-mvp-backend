import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import '../works/work_store.dart';
import 'edit_recipe.dart';
import 'editor_controller.dart';
import 'editor_render_adapter.dart';
import 'crop_surface.dart';
import '../native/camera_bridge.dart';
import 'dart:convert';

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
  bool _formal = false;
  bool _confirmCrop = false;
  Timer? _previewTimer;
  int _previewSequence = 0;
  String? _previewPath, _previewIntent;
  void _schedulePreview() {
    if (!_formal || _editor == null) return;
    final recipe = _editor!.current;
    final intent = jsonEncode(recipe.toJson());
    if (intent == _previewIntent) return;
    _confirmCrop = false;
    final previous = _previewPath;
    _previewPath = null;
    if (previous != null)
      unawaited(
          File(previous).delete().catchError((Object _) => File(previous)));
    _previewIntent = intent;
    final sequence = ++_previewSequence;
    _previewTimer?.cancel();
    _previewTimer = Timer(const Duration(milliseconds: 350), () async {
      try {
        final caps = await CameraBridge.getRenderCapabilities();
        final result = await CameraBridge.renderCombined({
          ...EditorRenderAdapter(capabilities: caps).formalRequest(recipe),
          'inputPath': widget.work.path,
          'requestId': widget.work.requestId,
          'renderId': 'preview_$sequence',
          'preview': true
        });
        final path = result['renderedPath'];
        if (path is! String || !path.contains('edit_preview_')) return;
        if (!mounted || sequence != _previewSequence) {
          await File(path).delete();
          return;
        }
        final old = _previewPath;
        setState(() => _previewPath = path);
        if (old != null)
          try {
            await File(old).delete();
          } catch (_) {}
      } catch (_) {/* Approximate preview stays explicitly labelled. */}
    });
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    try {
      try {
        _formal = EditorRenderAdapter(
                capabilities: await CameraBridge.getRenderCapabilities())
            .supportsFormalRender;
      } catch (_) {
        _formal = false;
      }
      final session = await widget.store.loadEditSession(widget.work);
      if (!await File(widget.work.path).exists())
        throw StateError('原片已丢失，暂时无法编辑；已有成片仍可在详情查看');
      if (!mounted || generation != _loadGeneration) return;
      _session = session;
      _editor?.dispose();
      _editor = EditorController(session.initial)..addListener(_changed);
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
    if (_busy || _editor == null || _error != null) return;
    setState(() => _busy = true);
    try {
      await widget.store.commitEdit(widget.work, _editor!.current);
      if (!mounted) return;
      _editor!.saved();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('高清成片已保存')));
      await _exit();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('成片保存失败，原片、旧成片和草稿已保留，请重试')));
    } finally {
      if (mounted) setState(() => _busy = false);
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
    final cached = _previewPath;
    if (cached != null)
      unawaited(File(cached).delete().catchError((Object _) => File(cached)));
    ++_previewSequence;
    _previewTimer?.cancel();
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
    const tools = {
      EditTool.crop: '裁剪',
      EditTool.exposure: '曝光',
      EditTool.contrast: '对比度',
      EditTool.saturation: '饱和度'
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
                                  (editor.dirty || _session?.draft != null)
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
                Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                        _previewPath != null &&
                                (editor?.tool != EditTool.crop || _confirmCrop)
                            ? '正式算法降采样预览'
                            : '交互预览 · 等待正式算法确认',
                        style: TextStyle(fontSize: 12, color: Colors.white70))),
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
                                        fit: BoxFit.contain)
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
}
