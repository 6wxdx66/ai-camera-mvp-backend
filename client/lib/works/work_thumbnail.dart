import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'work_store.dart';

class WorkThumbnail extends StatefulWidget {
  const WorkThumbnail({super.key, required this.work, required this.store});
  final SavedWork work;
  final WorkStore store;
  @override
  State<WorkThumbnail> createState() => _WorkThumbnailState();
}

class _WorkThumbnailState extends State<WorkThumbnail> {
  late Future<String?> _image;
  String get _source =>
      '${widget.work.path}:${widget.work.metadata?['renderedPath']}:${widget.work.metadata?['renderStatus']}';
  @override
  void initState() {
    super.initState();
    _image = widget.store.thumbnail(widget.work);
  }

  @override
  void didUpdateWidget(covariant WorkThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old =
        '${oldWidget.work.path}:${oldWidget.work.metadata?['renderedPath']}:${oldWidget.work.metadata?['renderStatus']}';
    if (old != _source) _image = widget.store.thumbnail(widget.work);
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
      color: Colors.white10,
      child: FutureBuilder<String?>(
        key: ObjectKey(_image),
        future: _image,
        builder: (context, snapshot) => snapshot.hasData
            ? Image.file(File(snapshot.data!),
                fit: BoxFit.cover,
                cacheWidth: 320,
                errorBuilder: (_, __, ___) =>
                    const Center(child: Icon(Icons.broken_image_outlined)))
            : Center(
                child: Icon(
                    snapshot.hasError
                        ? Icons.broken_image_outlined
                        : Icons.photo_outlined,
                    color: Colors.white54)),
      ));
}
