@echo off
REM Build script for DarkIdol Offline Chat (Windows)

echo === DarkIdol Offline Chat Build Script ===

REM Check Flutter
echo Checking Flutter...
call flutter --version
if errorlevel 1 (
    echo Flutter not found in PATH
    exit /b 1
)

REM Check if llama.cpp exists
set LLAMA_CPP_DIR=android\app\src\main\cpp\llama.cpp
if not exist "%LLAMA_CPP_DIR%" (
    echo llama.cpp not found. Cloning...
    cd android\app\src\main\cpp
    git clone --depth 1 https://github.com/ggerganov/llama.cpp.git
    cd ..\..\..\..\..
)

REM Clean previous build
echo Cleaning previous build...
call flutter clean

REM Get dependencies
echo Getting dependencies...
call flutter pub get

REM Create assets directory if missing
if not exist "assets" mkdir assets

REM Build APK
echo Building release APK...
call flutter build apk --release --target-platform android-arm64

echo.
echo === Build Complete ===
echo APK location: build\app\outputs\flutter-apk\app-release.apk
echo.
echo To install: flutter install
echo Or: adb install build\app\outputs\flutter-apk\app-release.apk
