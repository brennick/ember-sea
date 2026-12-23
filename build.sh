#!/bin/zsh
# Needs only the Xcode Command Line Tools (xcode-select --install).
cd "$(dirname "$0")"
C=(clang++ -O3 -ffast-math -fno-finite-math-only -std=c++17 -fblocks)
pids=()
clang++ -O3 -ffast-math -o dunesim dunesim.cpp & pids+=$!
clang++ -O3 -ffast-math -std=c++17 -fblocks -framework Accelerate dunes.cpp -o dunes & pids+=$!
clang++ -O3 -ffast-math -std=c++17 -fblocks ripple.cpp -o ripple & pids+=$!
$C -framework Accelerate surface.cpp -o surface & pids+=$!
swiftc -O -swift-version 5 -suppress-warnings main.swift -o ember & pids+=$!
swiftc -O -swift-version 5 -suppress-warnings finish.swift -o finish & pids+=$!
for p in $pids; do wait $p || { echo "build failed"; exit 1; }; done
echo "built: dunesim dunes ripple surface ember finish"
