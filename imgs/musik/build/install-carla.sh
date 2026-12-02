#!/bin/bash
set -eux

cp /build/Carla-*.tar.gz /temp-build

cd /temp-build
tar xvf *
cd */

sudo apt install
apt-get install -y \
        python3-pyqt5.qtsvg \
        python3-rdflib \
        pyqt5-dev-tools \
        libmagic-dev \
        liblo-dev \
        libasound2-dev \
        libpulse-dev \
        libx11-dev \
        libxcursor-dev \
        libxext-dev \
        libgtk2.0-dev \
        libgtk-3-dev \
        qtbase5-dev \
        libfluidsynth-dev

make features
make -j"$(nproc)" CC="${CC:-gcc}" CXX="${CXX:-g++}"
make install PREFIX=/usr LIBDIR=/usr/lib SKIP_STRIPPING=true NOOPT=true
