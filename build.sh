#!/bin/bash
# Build script for DarkIdol Offline Chat

set -e

echo "=== DarkIdol Offline Chat Build Script ==="

# Check Flutter
echo "Checking Flutter..."
flutter --version

# Check if llama.cpp exists
LLAMA_CPP_DIR="android/app/src/main/cpp/llama.cpp"
if [ ! -d "$LLAMA_CPP_DIR" ]; then
    echo "llama.cpp not found. Cloning..."
    cd android/app/src/main/cpp
    git clone --depth 1 https://github.com/ggerganov/llama.cpp.git
    cd ../../../../..
fi

# Clean previous build
echo "Cleaning previous build..."
flutter clean

# Get dependencies
echo "Getting dependencies..."
flutter pub get

# Create assets directory if missing
mkdir -p assets

# Build APK
echo "Building release APK..."
flutter build apk --release --target-platform android-arm64

echo ""
echo "=== Build Complete ==="
echo "APK location: build/app/outputs/flutter-apk/app-release.apk"
echo ""
echo "To install: flutter install"
echo "Or: adb install build/app/outputs/flutter-apk/app-release.apk"
