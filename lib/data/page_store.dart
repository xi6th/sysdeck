import 'package:shared_preferences/shared_preferences.dart';

/// Remembers which page was open, so a restart returns to it.
class PageStore {
  static const _key = 'last_page';

  /// The saved page's name, or null.
  Future<String?> load() async {
    try {
      return (await SharedPreferences.getInstance()).getString(_key);
    } on Object {
      return null;
    }
  }

  static const _navKey = 'nav_open';

  /// Whether the sidebar was open; true when nothing was saved.
  Future<bool> loadNavOpen() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_navKey) ?? true;
    } on Object {
      return true;
    }
  }

  Future<void> saveNavOpen(bool open) async {
    try {
      await (await SharedPreferences.getInstance()).setBool(_navKey, open);
    } on Object {
      // Not being able to remember the sidebar is not worth an error.
    }
  }

  Future<void> save(String name) async {
    try {
      await (await SharedPreferences.getInstance()).setString(_key, name);
    } on Object {
      // Not being able to remember a page is not worth an error.
    }
  }
}
