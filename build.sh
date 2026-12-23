#!/bin/zsh
# Needs only the Xcode Command Line Tools (xcode-select --install).
cd "$(dirname "$0")"
pids=()
clang++ -O3 -ffast-math -o dunesim dunesim.cpp & pids+=$!
swiftc -O -swift-version 5 -suppress-warnings main.swift -o ember & pids+=$!
swiftc -O -suppress-warnings relayer.swift -o relayer & pids+=$!
for p in $pids; do wait $p || { echo "build failed"; exit 1; }; done
echo "built: dunesim ember relayer"
