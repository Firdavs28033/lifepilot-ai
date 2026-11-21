import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum DataErrorKind { loadFailed, saveFailed }

@immutable
class DataError {
  const DataError(this.kind, this.sequence);

  final DataErrorKind kind;

  /// Increments per report so repeated identical errors still notify listeners.
  final int sequence;
}

/// Reports local storage failures to the UI (the shell shows a snackbar).
///
/// Privacy: only the error *type* is logged, never messages or record contents.
class DataErrorController extends Notifier<DataError?> {
  var _sequence = 0;

  @override
  DataError? build() => null;

  void report(DataErrorKind kind, Object error) {
    debugPrint('LifePilot local data ${kind.name}: ${error.runtimeType}');
    state = DataError(kind, ++_sequence);
  }
}

final dataErrorProvider = NotifierProvider<DataErrorController, DataError?>(
  DataErrorController.new,
);
