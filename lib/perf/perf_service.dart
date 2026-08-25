import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Performance statistics snapshot
class PerfStats {
  final double appRssMb;
  final double appPssMb;
  final double availMemMb;
  final double totalMemMb;
  final double cpuPercent;
  final String? thermalStatus;
  final DateTime timestamp;

  PerfStats({
    required this.appRssMb,
    required this.appPssMb,
    required this.availMemMb,
    required this.totalMemMb,
    required this.cpuPercent,
    this.thermalStatus,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();

  /// Memory usage percentage
  double get memoryUsagePercent => ((totalMemMb - availMemMb) / totalMemMb) * 100;

  /// App memory as percentage of total
  double get appMemoryPercent => (appPssMb / totalMemMb) * 100;

  /// Check if memory is critically low
  bool get isMemoryLow => availMemMb < 500; // Less than 500MB available

  /// Check if memory is warning level
  bool get isMemoryWarning => availMemMb < 1000; // Less than 1GB available

  factory PerfStats.fromMap(Map<dynamic, dynamic> map) {
    return PerfStats(
      appRssMb: (map['appRssMb'] as num?)?.toDouble() ?? 0,
      appPssMb: (map['appPssMb'] as num?)?.toDouble() ?? 0,
      availMemMb: (map['availMemMb'] as num?)?.toDouble() ?? 0,
      totalMemMb: (map['totalMemMb'] as num?)?.toDouble() ?? 0,
      cpuPercent: (map['cpuPercent'] as num?)?.toDouble() ?? 0,
      thermalStatus: map['thermalStatus'] as String?,
    );
  }

  @override
  String toString() {
    return 'PerfStats(rss: ${appRssMb.toStringAsFixed(1)}MB, pss: ${appPssMb.toStringAsFixed(1)}MB, '
        'avail: ${availMemMb.toStringAsFixed(0)}MB/${totalMemMb.toStringAsFixed(0)}MB, '
        'cpu: ${cpuPercent.toStringAsFixed(1)}%)';
  }
}

/// Performance monitoring service
class PerfService {
  static const _channel = MethodChannel('com.master.darkidol/perf');
  
  Timer? _updateTimer;
  final List<PerfStats> _history = [];
  static const int _maxHistorySize = 60; // Keep last 60 samples
  
  PerfStats? _lastStats;
  final _statsController = StreamController<PerfStats>.broadcast();

  /// Stream of performance stats updates
  Stream<PerfStats> get statsStream => _statsController.stream;

  /// Last captured stats
  PerfStats? get lastStats => _lastStats;

  /// History of stats samples
  List<PerfStats> get history => List.unmodifiable(_history);

  /// Get current performance stats
  Future<PerfStats?> getStats() async {
    try {
      final result = await _channel.invokeMethod<Map>('getPerformanceStats');
      if (result != null) {
        final stats = PerfStats.fromMap(result);
        _lastStats = stats;
        _addToHistory(stats);
        return stats;
      }
    } catch (e) {
      debugPrint('PerfService: Failed to get stats: $e');
    }
    return null;
  }

  void _addToHistory(PerfStats stats) {
    _history.add(stats);
    if (_history.length > _maxHistorySize) {
      _history.removeAt(0);
    }
  }

  /// Start periodic stats updates
  void startMonitoring({Duration interval = const Duration(seconds: 1)}) {
    stopMonitoring();
    _updateTimer = Timer.periodic(interval, (_) async {
      final stats = await getStats();
      if (stats != null) {
        _statsController.add(stats);
        
        // Log to console during generation
        debugPrint('PERF: $stats');
      }
    });
    debugPrint('PerfService: Monitoring started');
  }

  /// Stop periodic updates
  void stopMonitoring() {
    _updateTimer?.cancel();
    _updateTimer = null;
    debugPrint('PerfService: Monitoring stopped');
  }

  /// Clear history
  void clearHistory() {
    _history.clear();
  }

  /// Check if monitoring is active
  bool get isMonitoring => _updateTimer != null;

  /// Get memory warning message if applicable
  String? getMemoryWarning() {
    if (_lastStats == null) return null;
    
    if (_lastStats!.isMemoryLow) {
      return 'Critical: Low memory (${_lastStats!.availMemMb.toStringAsFixed(0)}MB free). '
          'Consider lowering context size or closing other apps.';
    }
    
    if (_lastStats!.isMemoryWarning) {
      return 'Warning: Memory getting low (${_lastStats!.availMemMb.toStringAsFixed(0)}MB free). '
          'Reduce context size if generation becomes slow.';
    }
    
    return null;
  }

  /// Get average CPU usage over history
  double? getAverageCpu() {
    if (_history.isEmpty) return null;
    final sum = _history.fold<double>(0, (sum, s) => sum + s.cpuPercent);
    return sum / _history.length;
  }

  /// Get peak memory usage
  double? getPeakMemory() {
    if (_history.isEmpty) return null;
    return _history.map((s) => s.appPssMb).reduce((a, b) => a > b ? a : b);
  }

  /// Dispose resources
  void dispose() {
    stopMonitoring();
    _statsController.close();
  }
}
