#!/bin/sh
# Puts the licenses of Meant and of the libraries inside it into the app.
set -eu
DST="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Resources/Licenses"
rm -rf "$DST"
mkdir -p "$DST"
cp "${PROJECT_DIR}/LICENSE" "$DST/Meant-LICENSE.txt"
for file in "${PROJECT_DIR}"/Vendor/licenses/*; do cp "$file" "$DST/$(basename "$file").txt"; done
