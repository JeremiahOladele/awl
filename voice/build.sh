#!/bin/sh
# Builds the filter that takes your echo out of calls (call-echo.cpp) next to this file.
set -e
cd "$(dirname "$0")"
g++ -O2 -Wall -ffast-math -fno-finite-math-only -std=c++17 -shared -fPIC -fvisibility=hidden call-echo.cpp -o call-echo.so.new
mv call-echo.so.new call-echo.so
