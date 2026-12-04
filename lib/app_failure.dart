class AppFailure implements Exception {
  AppFailure(this.message, {this.code = '', this.cause, this.stackTrace});
  final String message;
  final String code;
  final Object? cause;
  final StackTrace? stackTrace;
  @override
  String toString() => message;
}
