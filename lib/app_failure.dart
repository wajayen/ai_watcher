class AppFailure implements Exception {
  AppFailure(
    this.message, {
    this.code = '',
    this.source,
    this.operation,
    this.playbackStage,
    this.cause,
    this.stackTrace,
  });
  final String message;
  final String code;
  final String? source;
  final String? operation;
  final String? playbackStage;
  final Object? cause;
  final StackTrace? stackTrace;
  @override
  String toString() => message;
}
