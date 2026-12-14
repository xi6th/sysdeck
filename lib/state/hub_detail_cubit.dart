import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/docker_exception.dart';
import '../data/hub_api.dart';
import '../models/hub_detail.dart';
import '../models/resources.dart';
import 'state_util.dart';

class HubDetailState {
  const HubDetailState({
    this.detail,
    this.detailError,
    this.tags = const [],
    this.tagTotal = 0,
    this.tagPage = 1,
    this.tagsLoaded = false,
    this.tagsLoading = false,
    this.tagsError,
  });

  final HubRepoDetail? detail;
  final DockerException? detailError;
  final List<HubTag> tags;
  final int tagTotal;
  final int tagPage;
  final bool tagsLoaded;
  final bool tagsLoading;
  final DockerException? tagsError;

  HubDetailState copyWith({
    Object? detail = keep,
    Object? detailError = keep,
    List<HubTag>? tags,
    int? tagTotal,
    int? tagPage,
    bool? tagsLoaded,
    bool? tagsLoading,
    Object? tagsError = keep,
  }) => HubDetailState(
    detail: pick<HubRepoDetail>(detail, this.detail),
    detailError: pick<DockerException>(detailError, this.detailError),
    tags: tags ?? this.tags,
    tagTotal: tagTotal ?? this.tagTotal,
    tagPage: tagPage ?? this.tagPage,
    tagsLoaded: tagsLoaded ?? this.tagsLoaded,
    tagsLoading: tagsLoading ?? this.tagsLoading,
    tagsError: pick<DockerException>(tagsError, this.tagsError),
  );
}

/// Loads one Docker Hub repository's page: overview and tags.
class HubDetailCubit extends Cubit<HubDetailState> {
  HubDetailCubit(this.api, this.repo) : super(const HubDetailState()) {
    unawaited(load());
  }

  final HubApi api;

  /// What the list already knew; shown while the rest loads.
  final HubRepo repo;

  static const pageSize = 20;

  HubRepoDetail? get detail => state.detail;
  DockerException? get detailError => state.detailError;
  List<HubTag> get tags => state.tags;
  int get tagTotal => state.tagTotal;
  int get tagPage => state.tagPage;
  bool get tagsLoaded => state.tagsLoaded;
  bool get tagsLoading => state.tagsLoading;
  DockerException? get tagsError => state.tagsError;

  int get tagPages => tagTotal == 0 ? 1 : (tagTotal + pageSize - 1) ~/ pageSize;

  void _emit(HubDetailState s) {
    if (!isClosed) emit(s);
  }

  Future<void> load() async {
    _emit(state.copyWith(detailError: null));
    await Future.wait([_loadDetail(), loadTags(1)]);
  }

  Future<void> _loadDetail() async {
    try {
      final d = await api.detail(repo.namespace, repo.name);
      _emit(state.copyWith(detail: d));
    } on DockerException catch (e) {
      _emit(state.copyWith(detailError: e));
    }
  }

  Future<void> loadTags(int page) async {
    _emit(state.copyWith(tagsLoading: true, tagsError: null));
    try {
      final p = await api.tags(
        repo.namespace,
        repo.name,
        page: page,
        pageSize: pageSize,
      );
      _emit(state.copyWith(tags: p.tags, tagTotal: p.total, tagPage: page));
    } on DockerException catch (e) {
      _emit(state.copyWith(tagsError: e));
    } finally {
      _emit(state.copyWith(tagsLoaded: true, tagsLoading: false));
    }
  }
}
