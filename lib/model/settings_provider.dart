import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Settings provider with persistence via MethodChannel to shared preferences
class SettingsProvider extends ChangeNotifier {
  static const _channel = MethodChannel('com.master.darkidol/settings');

  // LLM Parameters
  int _contextSize = 2048;  // Good balance of memory and capability
  int _threads = 6;  // Optimal for most ARM devices
  double _temperature = 0.7;
  double _topP = 0.9;
  double _repeatPenalty = 1.1;
  int _maxTokens = 1024;
  int _seed = -1; // -1 for random

  // System prompt
  String _systemPrompt = 
      'You are a helpful assistant. Be direct and practical. When you provide code, include filenames.';

  // UI Settings
  bool _visionEnabled = false;
  bool _perfOverlayEnabled = false;
  bool _showTokenMetrics = true;

  // Getters
  int get contextSize => _contextSize;
  int get threads => _threads;
  double get temperature => _temperature;
  double get topP => _topP;
  double get repeatPenalty => _repeatPenalty;
  int get maxTokens => _maxTokens;
  int get seed => _seed;
  String get systemPrompt => _systemPrompt;
  bool get visionEnabled => _visionEnabled;
  bool get perfOverlayEnabled => _perfOverlayEnabled;
  bool get showTokenMetrics => _showTokenMetrics;

  // Setters with persistence
  set contextSize(int value) {
    _contextSize = value;
    _save('contextSize', value);
    notifyListeners();
  }

  set threads(int value) {
    _threads = value;
    _save('threads', value);
    notifyListeners();
  }

  set temperature(double value) {
    _temperature = value;
    _save('temperature', value);
    notifyListeners();
  }

  set topP(double value) {
    _topP = value;
    _save('topP', value);
    notifyListeners();
  }

  set repeatPenalty(double value) {
    _repeatPenalty = value;
    _save('repeatPenalty', value);
    notifyListeners();
  }

  set maxTokens(int value) {
    _maxTokens = value;
    _save('maxTokens', value);
    notifyListeners();
  }

  set seed(int value) {
    _seed = value;
    _save('seed', value);
    notifyListeners();
  }

  set systemPrompt(String value) {
    _systemPrompt = value;
    _save('systemPrompt', value);
    notifyListeners();
  }

  set visionEnabled(bool value) {
    _visionEnabled = value;
    _save('visionEnabled', value);
    notifyListeners();
  }

  set perfOverlayEnabled(bool value) {
    _perfOverlayEnabled = value;
    _save('perfOverlayEnabled', value);
    notifyListeners();
  }

  set showTokenMetrics(bool value) {
    _showTokenMetrics = value;
    _save('showTokenMetrics', value);
    notifyListeners();
  }

  /// Load settings from shared preferences
  Future<void> load() async {
    try {
      final result = await _channel.invokeMethod<Map>('loadSettings');
      if (result != null) {
        _contextSize = result['contextSize'] as int? ?? _contextSize;
        _threads = result['threads'] as int? ?? _threads;
        _temperature = (result['temperature'] as num?)?.toDouble() ?? _temperature;
        _topP = (result['topP'] as num?)?.toDouble() ?? _topP;
        _repeatPenalty = (result['repeatPenalty'] as num?)?.toDouble() ?? _repeatPenalty;
        _maxTokens = result['maxTokens'] as int? ?? _maxTokens;
        _seed = result['seed'] as int? ?? _seed;
        _systemPrompt = result['systemPrompt'] as String? ?? _systemPrompt;
        _visionEnabled = result['visionEnabled'] as bool? ?? _visionEnabled;
        _perfOverlayEnabled = result['perfOverlayEnabled'] as bool? ?? _perfOverlayEnabled;
        _showTokenMetrics = result['showTokenMetrics'] as bool? ?? _showTokenMetrics;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Failed to load settings: $e');
    }
  }

  /// Save a setting to shared preferences
  Future<void> _save(String key, dynamic value) async {
    try {
      await _channel.invokeMethod('saveSetting', {'key': key, 'value': value});
    } catch (e) {
      debugPrint('Failed to save setting $key: $e');
    }
  }

  /// Reset all settings to defaults
  void resetToDefaults() {
    _contextSize = 4096;
    _threads = 4;
    _temperature = 0.7;
    _topP = 0.9;
    _repeatPenalty = 1.1;
    _maxTokens = 1024;
    _seed = -1;
    _systemPrompt = 
        'You are a helpful assistant. Be direct and practical. When you provide code, include filenames.';
    _visionEnabled = false;
    _perfOverlayEnabled = false;
    _showTokenMetrics = true;
    
    _saveAll();
    notifyListeners();
  }

  Future<void> _saveAll() async {
    try {
      await _channel.invokeMethod('saveAllSettings', {
        'contextSize': _contextSize,
        'threads': _threads,
        'temperature': _temperature,
        'topP': _topP,
        'repeatPenalty': _repeatPenalty,
        'maxTokens': _maxTokens,
        'seed': _seed,
        'systemPrompt': _systemPrompt,
        'visionEnabled': _visionEnabled,
        'perfOverlayEnabled': _perfOverlayEnabled,
        'showTokenMetrics': _showTokenMetrics,
      });
    } catch (e) {
      debugPrint('Failed to save all settings: $e');
    }
  }

  /// Get a hash of the current system prompt for database storage
  int get systemPromptHash => _systemPrompt.hashCode;
}
