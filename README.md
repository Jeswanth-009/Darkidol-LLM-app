# DarkIdol Offline Chat

A complete Flutter Android app for on-device GGUF Llama model inference using llama.cpp with real-time token streaming.

## Features

- **Offline-only inference** - No network required, runs entirely on-device
- **Real-time token streaming** - See responses as they're generated
- **Multiple conversations** - Save, rename, pin, and manage chat histories
- **Markdown rendering** - Code blocks with syntax highlighting, lists, headers
- **Performance monitoring** - Live RAM/CPU usage overlay
- **Token metrics** - Time to first token, tokens per second, total generation time
- **Image support** - Import and view images in chat (with optional vision mode)
- **Search** - Find messages across conversations
- **Export** - Save conversations as JSON or plain text

## Prerequisites

### Development Environment

1. **Flutter SDK** (stable channel, 3.16.0+)
   ```bash
   flutter --version
   flutter channel stable
   flutter upgrade
   ```

2. **Android Studio** with:
   - Android SDK 34
   - NDK 26.1.10909125
   - CMake 3.22.1+
   - Kotlin plugin

3. **Android device** (arm64-v8a) with:
   - Android 8.0+ (API 26+)
   - 8GB+ RAM recommended
   - USB debugging enabled

## Project Setup

### 1. Clone/Download llama.cpp

The native library requires llama.cpp source code:

```bash
cd android/app/src/main/cpp
git clone https://github.com/ggerganov/llama.cpp.git
```

Or download and extract from: https://github.com/ggerganov/llama.cpp/releases

### 2. Install Flutter Dependencies

```bash
cd darkidol_chat
flutter pub get
```

### 3. Create Assets Directory

```bash
mkdir -p assets
```

### 4. Build the App

```bash
# Debug build (faster, larger size)
flutter build apk --debug

# Release build (optimized)
flutter build apk --release

# Install on device
flutter install
```

## Model Setup

The model file must be placed manually on the device:

### Required Path
```
/storage/emulated/0/Android/data/com.master.darkidol/files/models/DarkIdol-Q4_K_M.gguf
```

### Steps

1. Download the model: **DarkIdol-Llama-3.1-8B-Instruct-1.2-Uncensored** (Q4_K_M quantization)
   - HuggingFace: Search for DarkIdol-Llama-3.1 GGUF

2. Install the app first (this creates the data directory)

3. Using a file manager (e.g., Solid Explorer, Total Commander):
   - Navigate to: `Internal Storage/Android/data/com.master.darkidol/files/`
   - Create folder: `models`
   - Copy the .gguf file into `models/`
   - Rename to: `DarkIdol-Q4_K_M.gguf`

4. Restart the app

### Optional: Vision Mode

To enable vision capabilities, add the multimodal projector:

```
/storage/emulated/0/Android/data/com.master.darkidol/files/models/mmproj/mmproj.gguf
```

Then enable "Vision Mode" in app Settings.

## Usage

### Creating Chats
- Tap the **+** floating button to start a new conversation
- Type your message and tap send
- Watch the response stream in real-time

### Managing Chats
- **Swipe left** to delete a chat
- **Long press** or tap the **⋮** menu for options:
  - Pin/Unpin
  - Rename
  - Export
  - Delete

### Settings
Access via the gear icon to adjust:
- Context size (tokens)
- Thread count
- Temperature
- Top P
- Repeat penalty
- Max tokens
- System prompt
- Performance overlay toggle
- Vision mode toggle

### Performance Overlay
When enabled in Settings, shows:
- App memory usage (MB)
- Device RAM usage
- CPU percentage
- Thermal status (if available)

## Default Parameters

| Parameter | Value |
|-----------|-------|
| Context Size | 4096 |
| Threads | 4 |
| Temperature | 0.7 |
| Top P | 0.9 |
| Repeat Penalty | 1.1 |
| Max Tokens | 1024 |

## Prompt Format (Llama 3.1 Instruct)

The app uses the correct Llama 3.1 Instruct format:

```
<|begin_of_text|><|start_header_id|>system<|end_header_id|>

{system_prompt}<|eot_id|><|start_header_id|>user<|end_header_id|>

{user_message}<|eot_id|><|start_header_id|>assistant<|end_header_id|>
```

Stop tokens:
- `<|eot_id|>`
- `<|end_of_text|>`
- `<|start_header_id|>`

## Testing Checklist

- [ ] Model auto-loads on startup when file exists
- [ ] Error screen shown when model file missing
- [ ] New chat creation works
- [ ] Messages persist after app restart
- [ ] Old chats remain saved when opening different chats
- [ ] Markdown code blocks render correctly with highlighting
- [ ] Token metrics display correctly (TTFT, TPS, total tokens)
- [ ] Performance overlay updates ~1s during generation
- [ ] Stop button interrupts generation cleanly
- [ ] Stopped responses saved to DB without corruption
- [ ] Image import via file picker works
- [ ] Image viewer opens on tap
- [ ] Search finds messages correctly
- [ ] Export to JSON/TXT works
- [ ] Pin/unpin/rename/delete work
- [ ] Settings persist after restart
- [ ] Model reloads with new settings

## Troubleshooting

### OOM (Out of Memory) Crashes

**Symptoms:** App crashes during model loading or generation

**Solutions:**
1. Lower context size to 2048 or 1024
2. Reduce thread count to 2
3. Close other apps to free RAM
4. Ensure using Q4_K_M quant (not larger)
5. Enable "largeHeap" (already set in manifest)

### Model Not Loading

**Symptoms:** Error screen shows even with model present

**Check:**
1. Exact filename: `DarkIdol-Q4_K_M.gguf`
2. Correct path: `/storage/emulated/0/Android/data/com.master.darkidol/files/models/`
3. File not corrupted (check MD5/SHA256)
4. Sufficient storage space
5. App has storage permissions

### Wrong Prompt Format Symptoms

**Symptoms:** 
- Model outputs strange tokens
- Conversations don't flow naturally
- System prompt ignored

**Check:**
- The app uses Llama 3.1 format automatically
- Custom system prompts should be plain text (no special tokens)

### JNI/Native Crashes

**Symptoms:** App crashes with native stack trace

**Debug:**
1. Check logcat for crash details:
   ```bash
   adb logcat | grep -E "(LlamaJNI|llama|FATAL)"
   ```

2. Ensure NDK version matches (26.1.10909125)

3. Rebuild native code:
   ```bash
   cd android
   ./gradlew clean
   cd ..
   flutter clean
   flutter build apk
   ```

### Slow File I/O

**Symptoms:** Model takes very long to load

**Solutions:**
1. Use internal storage if possible
2. Avoid loading from SD card
3. Check if storage is near full

### Scoped Storage Issues

**Symptoms:** Can't access model file on Android 11+

**Solutions:**
1. The app uses the app-specific external directory which doesn't require special permissions
2. Ensure file manager can access `/Android/data/` folders
3. Some file managers require "Show hidden files" or special access

### Build Errors

**CMake errors:**
- Ensure llama.cpp is cloned to `android/app/src/main/cpp/llama.cpp`
- Check NDK and CMake are installed via SDK Manager

**Kotlin errors:**
- Sync Gradle files
- Invalidate caches and restart Android Studio

## Architecture

```
Flutter (Dart)
    │
    ├── MethodChannel ──► Kotlin (LlamaBridge.kt)
    │   - init, startText, startVision, stop, free
    │   - getPerformanceStats, settings
    │
    ├── EventChannel ◄── Kotlin
    │   - token, first_token, done, error events
    │
    └── Database (Drift/SQLite)
        - Conversations table
        - Messages table

Kotlin (LlamaBridge.kt)
    │
    └── JNI ──► C++ (llama_jni.cpp)
                │
                └── llama.cpp library
```

## File Structure

```
darkidol_chat/
├── lib/
│   ├── main.dart                 # App entry, routes, providers
│   ├── data/
│   │   ├── app_db.dart          # Drift database schema
│   │   ├── app_db.g.dart        # Generated code
│   │   └── chat_repository.dart # Data operations
│   ├── llm/
│   │   ├── llm_service.dart     # Platform channel interface
│   │   └── prompt_formatter.dart # Llama 3.1 format
│   ├── model/
│   │   ├── model_paths.dart     # Fixed paths, helpers
│   │   └── settings_provider.dart # App settings
│   ├── perf/
│   │   └── perf_service.dart    # Performance monitoring
│   ├── screens/
│   │   ├── chat_list.dart       # Conversation list
│   │   ├── chat_screen.dart     # Chat UI
│   │   ├── settings_screen.dart # Settings UI
│   │   └── image_viewer.dart    # Full-screen image
│   └── widgets/
│       └── markdown_bubble.dart # Markdown rendering
├── android/
│   └── app/
│       ├── build.gradle         # Android config, NDK, CMake
│       └── src/main/
│           ├── kotlin/.../
│           │   ├── MainActivity.kt
│           │   └── LlamaBridge.kt   # Platform channels
│           └── cpp/
│               ├── CMakeLists.txt   # Native build config
│               ├── llama_jni.cpp    # JNI bridge
│               └── llama.cpp/       # ← Clone here
└── pubspec.yaml
```

## License

For personal sideload use only. 

Model: Check DarkIdol-Llama license terms.
llama.cpp: MIT License

## Credits

- [llama.cpp](https://github.com/ggerganov/llama.cpp) by Georgi Gerganov
- DarkIdol-Llama model by respective creators
