#!/bin/bash
set -eux

cp /build/zyn-fusion-build.tar.bz2 /temp-build

cd /temp-build
tar xvf zyn-fusion-build.tar.bz2
cd zyn-fusion-build

chown root:root -R .

# Install dependencies
make -f Makefile.linux.mk install_deps

# Build
PARALLEL=1 make MODE=release -f Makefile.linux.mk all CC="${CC:-gcc}" CXX="${CXX:-g++}"

# Install
cd build/zyn-fusion-linux-64bit-3.0.7-release
sed -i '/^read$/d' install-linux.sh # Removes interactive confirmation
chmod +x install-linux.sh && ./install-linux.sh

chmod o+rx -R /opt/zyn-fusion
