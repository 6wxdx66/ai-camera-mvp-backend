import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'filter_controller.dart';

class FilterPanel extends StatelessWidget {
  const FilterPanel(
      {super.key,
      required this.controller,
      this.thumbnail,
      this.enabled = true});
  final bool enabled;
  final FilterController controller;
  final String? thumbnail;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: controller,
      builder: (context, _) => Material(
            color: Colors.black87,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(
                      height: 86,
                      child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          itemCount: controller.choices.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (context, i) {
                            final filter = controller.choices[i];
                            return Semantics(
                              selected: controller.selectedId == filter.id,
                              child: InkWell(
                                  key: ValueKey('filter-${filter.id}'),
                                  onTap: enabled && filter.available
                                      ? () => controller.select(filter.id)
                                      : null,
                                  child: Container(
                                      width: 84,
                                      padding: const EdgeInsets.all(3),
                                      decoration: BoxDecoration(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          border: Border.all(
                                              width: 2,
                                              color: controller.selectedId ==
                                                      filter.id
                                                  ? Colors.white
                                                  : Colors.transparent)),
                                      child: Column(children: [
                                        SizedBox(
                                            width: 54,
                                            height: 40,
                                            child: thumbnail == null ||
                                                    filter.id != 'original'
                                                ? Image.asset(
                                                    filter.available
                                                        ? (filter.thumbnail ??
                                                            'assets/filters/neutral_thumbnail.png')
                                                        : 'assets/filters/neutral_thumbnail.png',
                                                    fit: BoxFit.cover)
                                                : Image.file(File(thumbnail!),
                                                    cacheWidth: 108,
                                                    fit: BoxFit.cover,
                                                    errorBuilder: (_, __,
                                                            ___) =>
                                                        const Icon(
                                                            Icons
                                                                .photo_outlined,
                                                            color: Colors
                                                                .white54))),
                                        Text(filter.name,
                                            style: TextStyle(
                                                color: filter.available
                                                    ? Colors.white
                                                    : Colors.white38,
                                                fontSize: 12)),
                                        if (!filter.available)
                                          const Text('未就绪',
                                              style: TextStyle(
                                                  color: Colors.white38,
                                                  fontSize: 10)),
                                      ]))),
                            );
                          })),
                  if (controller.selectedId != 'original') ...[
                    Text('强度 ${controller.percent.round()}%',
                        style: const TextStyle(color: Colors.white)),
                    Slider(
                        key: const ValueKey('filter-strength'),
                        value: controller.percent.clamp(0, 100),
                        min: 0,
                        max: 100,
                        onChanged: enabled ? controller.setPercent : null,
                        onChangeEnd: (_) => controller.flush()),
                  ],
                  if (controller.applying)
                    const Text('正在应用…',
                        style: TextStyle(color: Colors.white70, fontSize: 11)),
                  if (controller.error != null)
                    Text(controller.error!,
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 11)),
                ])),
          ));
}
