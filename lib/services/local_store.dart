import 'package:localstorage/localstorage.dart';

class LocalStoreService {
  T? getItem<T>(String key) {
    return localStorage.getItem(key) as T?;
  }

  void setItem(String key, dynamic value) {
    localStorage.setItem(key, value);
  }
}
