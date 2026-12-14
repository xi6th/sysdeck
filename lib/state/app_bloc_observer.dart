import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Logs errors that escape a cubit, in debug builds. One place to hook up
/// crash reporting later.
class AppBlocObserver extends BlocObserver {
  const AppBlocObserver();

  @override
  void onError(BlocBase<dynamic> bloc, Object error, StackTrace stackTrace) {
    if (kDebugMode) {
      debugPrint('${bloc.runtimeType} error: $error\n$stackTrace');
    }
    super.onError(bloc, error, stackTrace);
  }
}
