#!/bin/bash
set -eux

apt-get build-dep -y ardour
apt-get install -y libjpeg-dev

cp /build/Ardour-*.tar.bz2 /temp-build

cd /temp-build
tar xvf Ardour-*.tar.bz2
rm Ardour-*.tar.bz2
cd Ardour-*/

chown root:root -R .

CC="${CC:-gcc}" CXX="${CXX:-g++}" ./waf configure
./waf
./waf install
