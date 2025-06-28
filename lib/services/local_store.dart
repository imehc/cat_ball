import 'package:shared_preferences/shared_preferences.dart';

class LocalStoreService {
  static SharedPreferences? _prefs;
  
  static Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
  }

  T? getItem<T>(String key) {
    if (_prefs == null) return null;
    
    if (T == String) {
      return _prefs!.getString(key) as T?;
    } else if (T == int) {
      return _prefs!.getInt(key) as T?;
    } else if (T == double) {
      return _prefs!.getDouble(key) as T?;
    } else if (T == bool) {
      return _prefs!.getBool(key) as T?;
    } else if (T == List<String>) {
      return _prefs!.getStringList(key) as T?;
    }
    return null;
  }

  Future<bool> setItem(String key, dynamic value) async {
    if (_prefs == null) return false;
    
    if (value == null) {
      return await _prefs!.remove(key);
    } else if (value is String) {
      return await _prefs!.setString(key, value);
    } else if (value is int) {
      return await _prefs!.setInt(key, value);
    } else if (value is double) {
      return await _prefs!.setDouble(key, value);
    } else if (value is bool) {
      return await _prefs!.setBool(key, value);
    } else if (value is List<String>) {
      return await _prefs!.setStringList(key, value);
    }
    return false;
  }

  Future<bool> removeItem(String key) async {
    if (_prefs == null) return false;
    return await _prefs!.remove(key);
  }

  Future<bool> clear() async {
    if (_prefs == null) return false;
    return await _prefs!.clear();
  }

  Set<String> getKeys() {
    if (_prefs == null) return {};
    return _prefs!.getKeys();
  }

  bool containsKey(String key) {
    if (_prefs == null) return false;
    return _prefs!.containsKey(key);
  }
}
