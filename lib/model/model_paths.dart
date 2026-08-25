import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';

/// Model paths for the DarkIdol app.
/// Supports both default location and user-selected paths.
class ModelPaths {
  ModelPaths._();

  /// Default model filename
  static const String defaultModelName = 'DarkIdol-Q4_K_M.gguf';

  /// Get the app's private models directory
  static Future<String> get _modelsDir async {
    final dir = await getApplicationDocumentsDirectory();
    return '${dir.path}/models';
  }

  /// Get path to model in app's private directory
  static Future<String> get _privateModelPath async {
    return '${await _modelsDir}/$defaultModelName';
  }

  /// Common locations to search for the model (legacy, for display only)
  static List<String> get searchPaths => [
    '/storage/emulated/0/Download/$defaultModelName',
    '/storage/emulated/0/Download/darkidol/$defaultModelName',
    '/storage/emulated/0/Documents/$defaultModelName',
  ];

  /// User-selected model path (stored in settings)
  static String? _customModelPath;
  static String? _customMmprojPath;

  /// Set custom model path (from file picker)
  static void setCustomModelPath(String path) {
    _customModelPath = path;
  }

  /// Set custom mmproj path
  static void setCustomMmprojPath(String path) {
    _customMmprojPath = path;
  }

  /// Get the active model path
  static String get modelPath => _customModelPath ?? searchPaths[0];

  /// Get the active mmproj path
  static String get mmprojPath => _customMmprojPath ?? '/storage/emulated/0/Download/mmproj.gguf';

  /// Get app's internal files directory for images
  static Future<String> get _appFilesDir async {
    final dir = await getApplicationDocumentsDirectory();
    return dir.path;
  }

  /// Directory for storing imported images
  static Future<String> get imagesDir async {
    final base = await _appFilesDir;
    return '$base/images';
  }

  /// Find model - first check private dir, then custom path
  static Future<String?> findModel() async {
    // Check app's private models directory first
    final privateModel = await _privateModelPath;
    final privateFile = File(privateModel);
    if (await privateFile.exists()) {
      _customModelPath = privateModel;
      return privateModel;
    }
    
    // Check custom path
    if (_customModelPath != null) {
      final file = File(_customModelPath!);
      if (await file.exists()) return _customModelPath;
    }
    
    return null;
  }

  /// Copy a model file from source (e.g., picked via SAF) to app's private directory
  /// Uses XFile streaming to handle large files without loading into memory
  /// Returns the destination path, or null on failure
  static Future<String?> copyModelToPrivateDir(String sourcePath, {void Function(double)? onProgress}) async {
    try {
      final destDir = Directory(await _modelsDir);
      if (!await destDir.exists()) {
        await destDir.create(recursive: true);
      }
      
      final fileName = sourcePath.split('/').last;
      // Sanitize filename
      final sanitizedName = fileName.isNotEmpty ? fileName : 'model.gguf';
      final destPath = '${destDir.path}/$sanitizedName';
      
      // Use XFile for SAF-compatible streaming read
      final xfile = XFile(sourcePath);
      final length = await xfile.length();
      
      if (length == 0) {
        return null;
      }
      
      // Open streams
      final input = xfile.openRead();
      final output = File(destPath).openWrite();
      
      int copied = 0;
      await for (final chunk in input) {
        output.add(chunk);
        copied += chunk.length;
        if (length > 0) {
          onProgress?.call(copied / length);
        }
      }
      
      await output.flush();
      await output.close();
      
      // Update custom path to point to copied file
      _customModelPath = destPath;
      return destPath;
    } catch (e) {
      return null;
    }
  }

  /// Check if model exists in private directory
  static Future<bool> hasPrivateModel() async {
    final path = await _privateModelPath;
    return File(path).exists();
  }

  /// Delete model from private directory
  static Future<void> deletePrivateModel() async {
    final path = await _privateModelPath;
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
    _customModelPath = null;
  }

  /// Get the models directory path (public method for external use)
  static Future<String> getModelsDirectory() async {
    final dir = await _modelsDir;
    final modelsDir = Directory(dir);
    if (!await modelsDir.exists()) {
      await modelsDir.create(recursive: true);
    }
    return dir;
  }

  /// Check if the main model file exists
  static Future<bool> modelExists() async {
    return await findModel() != null;
  }

  /// Check if the mmproj file exists (for vision mode)
  static Future<bool> mmprojExists() async {
    if (_customMmprojPath != null) {
      final file = File(_customMmprojPath!);
      return file.exists();
    }
    final file = File(mmprojPath);
    return file.exists();
  }

  /// Ensure the images directory exists
  static Future<void> ensureImagesDirExists() async {
    final dir = Directory(await imagesDir);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
  }

  /// Get model file size in MB
  static Future<double> getModelSizeMB() async {
    final path = await findModel();
    if (path != null) {
      final file = File(path);
      if (await file.exists()) {
        final bytes = await file.length();
        return bytes / (1024 * 1024);
      }
    }
    return 0;
  }

  /// Generate a unique image path for saving imported images
  static Future<String> generateImagePath(String extension) async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    return '${await imagesDir}/img_$timestamp.$extension';
  }

  /// Instructions for users when model is missing
  static String get missingModelInstructions => '''
Model file not found!

Easiest option - place the model in Downloads:
  /storage/emulated/0/Download/$defaultModelName

Or tap "Select Model" to pick it from any location.

The app will search these locations:
${searchPaths.map((p) => '• $p').join('\n')}
''';

  /// Instructions for vision mode setup
  static String get visionSetupInstructions => '''
Vision Mode Setup:

Place the multimodal projector at:
/storage/emulated/0/Download/mmproj.gguf

Or use Settings to select a custom location.
''';
}
