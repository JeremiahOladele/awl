#!/bin/sh
# Builds the flare launcher next to this file.
set -e
cd "$(dirname "$0")"
/usr/lib/qt6/moc main.cpp -o main.moc
g++ -O2 -fPIC -std=c++17 main.cpp -o flare $(pkg-config --cflags --libs Qt6WebEngineQuick Qt6WebEngineCore Qt6Quick Qt6Network Qt6DBus libsecret-1) -lLayerShellQtInterface
rm -f main.moc
