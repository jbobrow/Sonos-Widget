#!/bin/sh
# Rebuilds docs/vendor/libs.js: the parts of three.js and cannon-es the website's 3D stage
# uses, bundled into one file so the site needs no build step of its own and loads nothing
# from another server. Run it after changing Tools/site-libs/entry.js or the versions in
# Tools/site-libs/package.json. Needs Node.
set -e
cd "$(dirname "$0")/site-libs"
npm install --no-audit --no-fund
version() { node -p "JSON.parse(require('fs').readFileSync('node_modules/$1/package.json', 'utf8')).version"; }
npx esbuild entry.js --bundle --format=esm --minify --target=es2020 \
  --legal-comments=none \
  --banner:js="/* three.js $(version three) and cannon-es $(version cannon-es), both MIT licensed. See vendor/LICENSES.txt. Built by Tools/build_site_libs.sh. */" \
  --outfile=../../docs/vendor/libs.js
ls -l ../../docs/vendor/libs.js
