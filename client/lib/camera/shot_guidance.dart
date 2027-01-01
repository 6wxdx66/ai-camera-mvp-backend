import 'package:material_ui/material_ui.dart';

/// One display-ready step supplied by the caller.
@immutable
class ShotGuidance {
  const ShotGuidance({
    required this.id,
    required this.action,
    required this.reason,
    this.explanation,
  });

  final String id, action, reason;
  final String? explanation;

  bool get _isValid =>
      id.trim().isNotEmpty &&
      action.trim().isNotEmpty &&
      reason.trim().isNotEmpty;
}

/// Lives in the camera's safe area and holds dismissal for the page session.
/// A false-to-true [enabled] change explicitly starts a new guidance session.
/// [visible] can temporarily hide the step while camera controls are open.
class ShotGuidanceOverlay extends StatefulWidget {
  const ShotGuidanceOverlay({
    super.key,
    this.guidance,
    this.enabled = false,
    this.visible = true,
  });

  final ShotGuidance? guidance;
  final bool enabled, visible;

  @override
  State<ShotGuidanceOverlay> createState() => _ShotGuidanceOverlayState();
}

class _ShotGuidanceOverlayState extends State<ShotGuidanceOverlay> {
  bool _dismissed = false;

  @override
  void didUpdateWidget(covariant ShotGuidanceOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.enabled && widget.enabled) _dismissed = false;
  }

  @override
  Widget build(BuildContext context) {
    final guidance = widget.guidance;
    if (_dismissed ||
        !widget.enabled ||
        !widget.visible ||
        guidance == null ||
        !guidance._isValid) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final compact = size.width > size.height && size.height <= 360;
        // On short wide screens use the lane between the top buttons and
        // gallery, to the left of zoom/filter/exposure and the shutter.
        final insets = compact
            ? EdgeInsets.fromLTRB(12, 56, size.width / 2 + 112, 104)
            : const EdgeInsets.fromLTRB(68, 60, 68, 196);
        final slot = insets.deflateSize(size);
        final width = slot.width.clamp(0.0, 300.0).toDouble();
        final verticalPadding = compact || width < 200 ? 0.0 : 10.0;
        if (!_ShotGuidanceMessage.fits(
            context, guidance, width, slot.height, verticalPadding)) {
          return const SizedBox.shrink();
        }
        return Stack(
          children: [
            Positioned.fromRect(
              rect: Rect.fromLTWH(
                insets.left + (compact ? 0 : (slot.width - width) / 2),
                insets.top,
                width,
                slot.height,
              ),
              child: Align(
                alignment: Alignment.topCenter,
                child: _ShotGuidanceMessage(
                  key: ValueKey((guidance.id, guidance.action)),
                  guidance: guidance,
                  verticalPadding: verticalPadding,
                  onDismiss: () => setState(() => _dismissed = true),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ShotGuidanceMessage extends StatefulWidget {
  const _ShotGuidanceMessage({
    super.key,
    required this.guidance,
    required this.verticalPadding,
    required this.onDismiss,
  });

  final ShotGuidance guidance;
  final double verticalPadding;
  final VoidCallback onDismiss;

  static const _tapTarget = 48.0;
  static const _textInset = 12.0;
  static const _reasonSpacing = 4.0;
  static const _chevronSize = 18.0;
  static const _actionStyle =
      TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Colors.white);
  static const _reasonStyle = TextStyle(fontSize: 13, color: Colors.white);

  static TextStyle _resolve(BuildContext context, TextStyle style) =>
      DefaultTextStyle.of(context).style.merge(style).copyWith(inherit: false);

  static bool fits(BuildContext context, ShotGuidance guidance, double width,
      double height, double verticalPadding) {
    if (width < 132 || height < _tapTarget) return false;
    double textHeight(String text, TextStyle style, double maxWidth) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: _resolve(context, style)),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
      )..layout(maxWidth: maxWidth);
      final height = painter.height;
      painter.dispose();
      return height;
    }

    final textWidth = width - _tapTarget - _textInset;
    final hasExplanation = guidance.explanation?.trim().isNotEmpty == true;
    final reasonHeight = textHeight(
      guidance.reason,
      _reasonStyle,
      hasExplanation ? textWidth - _reasonSpacing - _chevronSize : textWidth,
    );
    final reasonRowHeight = hasExplanation
        ? reasonHeight.clamp(_tapTarget, double.infinity)
        : _reasonSpacing + reasonHeight;
    final requiredHeight =
        textHeight(guidance.action, _actionStyle, textWidth) +
            reasonRowHeight +
            2 * verticalPadding;
    return requiredHeight <= height;
  }

  @override
  State<_ShotGuidanceMessage> createState() => _ShotGuidanceMessageState();
}

class _ShotGuidanceMessageState extends State<_ShotGuidanceMessage> {
  bool _expanded = false;
  String? get _explanation => widget.guidance.explanation?.trim();

  @override
  void didUpdateWidget(covariant _ShotGuidanceMessage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_explanation?.isNotEmpty != true) _expanded = false;
  }

  @override
  Widget build(BuildContext context) {
    final guidance = widget.guidance;
    final explanation = _explanation;
    final actionStyle = _ShotGuidanceMessage._resolve(
        context, _ShotGuidanceMessage._actionStyle);
    final reasonStyle = _ShotGuidanceMessage._resolve(
        context, _ShotGuidanceMessage._reasonStyle);

    return Stack(
      children: [
        const Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Color(0xD91C2024),
                borderRadius: BorderRadius.all(Radius.circular(14)),
              ),
            ),
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SingleChildScrollView(
                // Passive text and unused space leave the preview reachable.
                // On very short screens the text can scroll within this slot.
                hitTestBehavior: HitTestBehavior.translucent,
                padding: EdgeInsets.fromLTRB(_ShotGuidanceMessage._textInset,
                    widget.verticalPadding, 0, widget.verticalPadding),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    IgnorePointer(
                      child: Text(guidance.action, style: actionStyle),
                    ),
                    if (explanation != null && explanation.isNotEmpty)
                      Semantics(
                        expanded: _expanded,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            alignment: Alignment.centerLeft,
                            padding: EdgeInsets.zero,
                            minimumSize: const Size.square(
                                _ShotGuidanceMessage._tapTarget),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () =>
                              setState(() => _expanded = !_expanded),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                  child: Text(guidance.reason,
                                      style: reasonStyle)),
                              const SizedBox(
                                  width: _ShotGuidanceMessage._reasonSpacing),
                              Icon(
                                  _expanded
                                      ? Icons.expand_less
                                      : Icons.expand_more,
                                  size: _ShotGuidanceMessage._chevronSize,
                                  color: Colors.white),
                            ],
                          ),
                        ),
                      )
                    else
                      IgnorePointer(
                        child: Padding(
                          padding: const EdgeInsets.only(
                              top: _ShotGuidanceMessage._reasonSpacing),
                          child: Text(guidance.reason, style: reasonStyle),
                        ),
                      ),
                    if (_expanded &&
                        explanation != null &&
                        explanation.isNotEmpty)
                      IgnorePointer(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(explanation, style: reasonStyle),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SizedBox.square(
              dimension: _ShotGuidanceMessage._tapTarget,
              child: IconButton(
                tooltip: '关闭拍摄引导',
                onPressed: widget.onDismiss,
                icon: const Icon(Icons.close, size: 19, color: Colors.white),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
