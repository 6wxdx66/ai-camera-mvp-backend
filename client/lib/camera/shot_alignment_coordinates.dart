import 'dart:ui';

enum ShotAlignmentState { hidden, aligning, aligned }

/// Both points use the same upright, display-mirrored preview space.
bool isAlignmentPoint(Offset point) =>
    point.isFinite &&
    point.dx >= 0 &&
    point.dx <= 1 &&
    point.dy >= 0 &&
    point.dy <= 1;

bool isAlignmentPreview(Rect preview) =>
    preview.isFinite &&
    preview.width.isFinite &&
    preview.height.isFinite &&
    !preview.isEmpty;

/// Scale a normalized point or vector without applying the preview origin.
Offset scaleAlignmentVector(Offset vector, Rect preview) =>
    Offset(vector.dx * preview.width, vector.dy * preview.height);
