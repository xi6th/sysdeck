import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Rebuilds whenever any of [blocs] emits a new state.
///
/// `BlocBuilder` watches one bloc. A page that shows state from several
/// (the monitor plus a feature cubit, say) uses this instead of nesting
/// builders. Pass the cubits themselves; the builder reads their getters.
class BlocsBuilder extends StatefulWidget {
  const BlocsBuilder({
    super.key,
    this.blocs = const [],
    this.listenables = const [],
    required this.builder,
  });

  final List<StateStreamable<Object?>> blocs;

  /// Plain notifiers (a text controller, a `ValueNotifier`) to rebuild on too.
  final List<Listenable> listenables;
  final WidgetBuilder builder;

  @override
  State<BlocsBuilder> createState() => _BlocsBuilderState();
}

class _BlocsBuilderState extends State<BlocsBuilder> {
  List<StreamSubscription<Object?>> _subs = const [];
  late Listenable _merged = Listenable.merge(widget.listenables);

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(BlocsBuilder old) {
    super.didUpdateWidget(old);
    final same =
        old.blocs.length == widget.blocs.length &&
        [
          for (var i = 0; i < old.blocs.length; i++)
            identical(old.blocs[i], widget.blocs[i]),
        ].every((b) => b);
    if (!same) {
      _cancel();
      _subscribe();
    }
    final sameListenables =
        old.listenables.length == widget.listenables.length &&
        [
          for (var i = 0; i < old.listenables.length; i++)
            identical(old.listenables[i], widget.listenables[i]),
        ].every((b) => b);
    if (!sameListenables) {
      _merged.removeListener(_onNotifier);
      _merged = Listenable.merge(widget.listenables)..addListener(_onNotifier);
    }
  }

  void _onNotifier() {
    if (mounted) setState(() {});
  }

  void _subscribe() {
    _merged.addListener(_onNotifier);
    _subs = [
      for (final b in widget.blocs)
        b.stream.listen((_) {
          if (mounted) setState(() {});
        }),
    ];
  }

  void _cancel() {
    _merged.removeListener(_onNotifier);
    for (final s in _subs) {
      s.cancel();
    }
    _subs = const [];
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
