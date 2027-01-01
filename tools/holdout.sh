#!/bin/zsh
# Measures the motion estimate on the fields the app has stored. Pass another layer's name to test that one.
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p build
clang++ -std=c++20 -O3 -ISources/SaltCore/include tools/holdout.cpp Sources/SaltCore/Motion.cpp Sources/SaltCore/Field.cpp Sources/SaltCore/Layers.cpp Sources/SaltCore/Pack.cpp -lz -o build/holdout
case ${1:-salt} in
    salt) variable=ssexttau folder=fields ;;
    dust) variable=duexttau folder=dust ;;
    vapor) variable=tqv folder=vapor ;;
    carbon) variable=ocexttau,bcexttau,brexttau folder=carbon ;;
    sulfate-nitrate) variable=suexttau,niexttau folder=sulfate-nitrate ;;
    all-aerosols) variable=totexttau folder=all-aerosols ;;
    rain) variable=prectot folder=rain ;;
    *) echo "Layers: salt, dust, vapor, carbon, sulfate-nitrate, all-aerosols, rain"; exit 1 ;;
esac
build/holdout $variable ~/Library/Application\ Support/SeaSaltBackground/$folder/*.(f16|f16z)
