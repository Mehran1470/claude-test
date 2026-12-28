#!/usr/bin/env bash
set -euo pipefail
ROOT=$PWD; mkdir -p out
exec > >(tee "$ROOT/out/build.log") 2>&1
# Publish the error lines as an annotation so they can be read without logging in.
report() { c=$?; [ $c -eq 0 ] && return; sleep 2; m=$( (grep -iE 'error|wrong|failed' "$ROOT/out/build.log" | head -15; tail -12 "$ROOT/out/build.log") | head -c 3500 | sed 's/%/%25/g' | awk '{printf "%s%%0A", $0}'); echo "::error::$m"; }
trap report EXIT
NDK=${ANDROID_NDK_LATEST_HOME:-$ANDROID_NDK_HOME}
git clone --depth 1 https://github.com/ggml-org/llama.cpp /tmp/llama
cmake -S /tmp/llama -B /tmp/llama/build -DCMAKE_TOOLCHAIN_FILE=$NDK/build/cmake/android.toolchain.cmake -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-29 -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DGGML_OPENMP=OFF -DGGML_NATIVE=OFF -DLLAMA_CURL=OFF -DLLAMA_OPENSSL=OFF -DLLAMA_BUILD_UI=OFF -DLLAMA_BUILD_WEBUI=OFF -DLLAMA_BUILD_TESTS=OFF
cmake --build /tmp/llama/build --target llama-server -j"$(nproc)"
mkdir -p android/src/main/jniLibs/arm64-v8a
cp /tmp/llama/build/bin/llama-server android/src/main/jniLibs/arm64-v8a/libllamaserver.so
wget -q https://services.gradle.org/distributions/gradle-8.11.1-bin.zip -O /tmp/g.zip && unzip -q /tmp/g.zip -d /tmp
cd android && /tmp/gradle-8.11.1/bin/gradle assembleDebug --no-daemon
cp build/outputs/apk/debug/*.apk "$ROOT/out/KalaStudio.apk"
