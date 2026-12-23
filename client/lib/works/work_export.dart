enum WorkExportChoice { original, rendered, both }

enum WorkExportKind {
  original('原片'),
  rendered('成片');

  const WorkExportKind(this.label);
  final String label;
}

class WorkExportResult {
  const WorkExportResult(this.kind,
      {this.uri, this.reused = false, this.error});
  final WorkExportKind kind;
  final String? uri;
  final bool reused;
  final Object? error;
}

class WorkExportBatch {
  const WorkExportBatch(this.results, {this.sameFile = false});
  final List<WorkExportResult> results;
  final bool sameFile;
}
