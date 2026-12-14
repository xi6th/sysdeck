import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'app.dart';
import 'data/endpoint_store.dart';
import 'data/registry_login_source.dart';
import 'data/web_login.dart';
import 'state/app_bloc_observer.dart';

void main() {
  Bloc.observer = const AppBlocObserver();
  runApp(
    SysdeckApp(
      store: EndpointStore(),
      loginSource: createRegistryLoginSource(),
      webLogin: createWebLogin(),
    ),
  );
}
