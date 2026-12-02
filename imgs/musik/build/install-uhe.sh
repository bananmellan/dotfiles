#!/bin/bash
set -eux

cp -r /build/u-he /temp-build
chown $USER:$USER -R /temp-build
cd /temp-build/*/

for d in *; do
    pushd $d
    sudo -u $USER ./install.sh --quiet
    popd
done
