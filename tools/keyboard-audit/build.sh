#!/bin/zsh
# build.sh : compiles the Swift tools into bin/ (git-ignored) for the .sh scripts
cd ${0:h}; mkdir -p bin
for f in *.swift; do swiftc -O $f -o bin/${f:r} || exit 1; done
echo "built: $(ls bin | tr '\n' ' ')"
