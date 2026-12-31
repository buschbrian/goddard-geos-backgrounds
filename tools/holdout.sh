#!/bin/zsh
# Measures the motion estimate on the fields the app has stored.
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p build
clang++ -std=c++20 -O3 -ISources/SaltCore/include tools/holdout.cpp Sources/SaltCore/Motion.cpp Sources/SaltCore/Field.cpp -o build/holdout
build/holdout ~/Library/Application\ Support/SeaSaltBackground/fields/*.f16
