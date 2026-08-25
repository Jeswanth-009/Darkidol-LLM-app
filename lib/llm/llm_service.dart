import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'prompt_formatter.dart';

/// Token stream event types
enum LlmEventType {
  token,
  firstToken,
  done,
  error,
}

/// Event emitted during LLM generation
class LlmEvent {
  final LlmEventType type;
  final String? delta;
  final int? ms;
  final int? tokens;
  final int? totalMs;
  final double? tps;
  final String? errorMessage;

  LlmEvent({
    required this.type,
    this.delta,
    this.ms,
    this.tokens,
    this.totalMs,
    this.tps,
    this.errorMessage,
  });

  factory LlmEvent.fromMap(Map<dynamic, dynamic> map) {
    final type = map['type'] as String;
    switch (type) {
      case 'token':
        return LlmEvent(
          type: LlmEventType.token,
          delta: map['delta'] as String?,
        );
      case 'first_token':
        return LlmEvent(
          type: LlmEventType.firstToken,
          ms: map['ms'] as int?,
        );
      case 'done':
        return LlmEvent(
          type: LlmEventType.done,
          tokens: map['tokens'] as int?,
          totalMs: map['totalMs'] as int?,
          tps: (map['tps'] as num?)?.toDouble(),
        );
      case 'error':
        return LlmEvent(
          type: LlmEventType.error,
          errorMessage: map['message'] as String?,
        );
      default:
        return LlmEvent(
          type: LlmEventType.error,
          errorMessage: 'Unknown event type: $type',
        );
    }
  }
}

/// Generation statistics
class GenerationStats {
  final int timeToFirstTokenMs;
  final int totalTimeMs;
  final int totalTokens;
  final double tokensPerSecond;

  GenerationStats({
    required this.timeToFirstTokenMs,
    required this.totalTimeMs,
    required this.totalTokens,
    required this.tokensPerSecond,
  });
}

/// LLM Service for managing llama.cpp inference via platform channels
class LlmService {
  static const _methodChannel = MethodChannel('com.master.darkidol/llm');
  static const _eventChannel = EventChannel('com.master.darkidol/llm_stream');

  bool _isModelLoaded = false;
  bool _isGenerating = false;
  StreamSubscription<dynamic>? _streamSubscription;

  bool get isModelLoaded => _isModelLoaded;
  bool get isGenerating => _isGenerating;

  /// Initialize the LLM model
  Future<bool> initModel({
    required String modelPath,
    required int contextSize,
    required int threads,
    int seed = -1,
    String? mmprojPath,
  }) async {
    try {
      debugPrint('LlmService: Initializing model at $modelPath');
      debugPrint('LlmService: ctx=$contextSize, threads=$threads, seed=$seed');
      
      final result = await _methodChannel.invokeMethod<bool>('init', {
        'modelPath': modelPath,
        'contextSize': contextSize,
        'threads': threads,
        'seed': seed,
        'mmprojPath': mmprojPath,
      });

      _isModelLoaded = result ?? false;
      debugPrint('LlmService: Model loaded: $_isModelLoaded');
      return _isModelLoaded;
    } catch (e) {
      debugPrint('LlmService: Failed to init model: $e');
      _isModelLoaded = false;
      return false;
    }
  }

  /// Start text generation with streaming
  Stream<LlmEvent> startTextGeneration({
    required String prompt,
    required double temperature,
    required double topP,
    required double repeatPenalty,
    required int maxTokens,
  }) {
    final controller = StreamController<LlmEvent>();

    _startGeneration(
      controller: controller,
      methodName: 'startText',
      params: {
        'prompt': prompt,
        'temperature': temperature,
        'topP': topP,
        'repeatPenalty': repeatPenalty,
        'maxTokens': maxTokens,
      },
    );

    return controller.stream;
  }

  /// Start vision generation with image
  Stream<LlmEvent> startVisionGeneration({
    required String prompt,
    required String imagePath,
    required double temperature,
    required double topP,
    required double repeatPenalty,
    required int maxTokens,
  }) {
    final controller = StreamController<LlmEvent>();

    _startGeneration(
      controller: controller,
      methodName: 'startVision',
      params: {
        'prompt': prompt,
        'imagePath': imagePath,
        'temperature': temperature,
        'topP': topP,
        'repeatPenalty': repeatPenalty,
        'maxTokens': maxTokens,
      },
    );

    return controller.stream;
  }

  Future<void> _startGeneration({
    required StreamController<LlmEvent> controller,
    required String methodName,
    required Map<String, dynamic> params,
  }) async {
    if (!_isModelLoaded) {
      controller.add(LlmEvent(
        type: LlmEventType.error,
        errorMessage: 'Model not loaded',
      ));
      controller.close();
      return;
    }

    if (_isGenerating) {
      controller.add(LlmEvent(
        type: LlmEventType.error,
        errorMessage: 'Generation already in progress',
      ));
      controller.close();
      return;
    }

    _isGenerating = true;

    try {
      // Start listening to the event channel
      _streamSubscription = _eventChannel.receiveBroadcastStream().listen(
        (event) {
          if (event is Map) {
            final llmEvent = LlmEvent.fromMap(event);
            controller.add(llmEvent);

            if (llmEvent.type == LlmEventType.done ||
                llmEvent.type == LlmEventType.error) {
              _isGenerating = false;
              _streamSubscription?.cancel();
              controller.close();
            }
          }
        },
        onError: (error) {
          controller.add(LlmEvent(
            type: LlmEventType.error,
            errorMessage: error.toString(),
          ));
          _isGenerating = false;
          controller.close();
        },
        onDone: () {
          _isGenerating = false;
          if (!controller.isClosed) {
            controller.close();
          }
        },
      );

      // Invoke the method to start generation
      await _methodChannel.invokeMethod(methodName, params);
    } catch (e) {
      controller.add(LlmEvent(
        type: LlmEventType.error,
        errorMessage: e.toString(),
      ));
      _isGenerating = false;
      controller.close();
    }
  }

  /// Stop ongoing generation
  Future<void> stopGeneration() async {
    if (!_isGenerating) return;

    try {
      await _methodChannel.invokeMethod('stop');
      _streamSubscription?.cancel();
      _isGenerating = false;
      debugPrint('LlmService: Generation stopped');
    } catch (e) {
      debugPrint('LlmService: Failed to stop generation: $e');
    }
  }

  /// Free model resources
  Future<void> freeModel() async {
    try {
      await stopGeneration();
      await _methodChannel.invokeMethod('free');
      _isModelLoaded = false;
      debugPrint('LlmService: Model freed');
    } catch (e) {
      debugPrint('LlmService: Failed to free model: $e');
    }
  }

  /// Pick a model file using native Android picker and copy to app storage
  /// Returns the path to the copied file, or null if cancelled/failed
  Future<String?> pickAndCopyModel() async {
    try {
      final destDir = await getModelsDirectory();
      final result = await _methodChannel.invokeMethod<String>('pickAndCopyModel', {
        'destDir': destDir,
      });
      return result;
    } catch (e) {
      debugPrint('LlmService: Failed to pick/copy model: $e');
      return null;
    }
  }

  /// Get the app's models directory path
  Future<String> getModelsDirectory() async {
    try {
      final result = await _methodChannel.invokeMethod<String>('getModelsDir');
      return result ?? '/data/data/com.master.darkidol/files/models';
    } catch (e) {
      debugPrint('LlmService: Failed to get models dir: $e');
      return '/data/data/com.master.darkidol/files/models';
    }
  }

  /// Check if a model file exists at the given path
  Future<bool> checkModelExists(String path) async {
    try {
      final result = await _methodChannel.invokeMethod<bool>('checkModelExists', {
        'path': path,
      });
      return result ?? false;
    } catch (e) {
      return false;
    }
  }

  /// Build a formatted prompt for generation
  String buildPrompt({
    required String systemPrompt,
    required List<ChatMessage> history,
    required String userMessage,
  }) {
    return PromptFormatter.formatPrompt(
      systemPrompt: systemPrompt,
      history: history,
      userMessage: userMessage,
    );
  }

  /// Clean response text
  String cleanResponse(String response) {
    return PromptFormatter.cleanResponse(response);
  }

  /// Dispose resources
  void dispose() {
    _streamSubscription?.cancel();
    freeModel();
  }
}
