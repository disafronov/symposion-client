#!/bin/sh
set -eu
cd "$1"
sed -i 's|src="/qrcode.js"|src="qrcode.js"|g; s|src="/symposion.js"|src="symposion.js"|g' index.html
hash=$(find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -d ' ' -f 1)
mkdir -p "assets/$hash"
find . -mindepth 1 -maxdepth 1 ! -name assets -exec mv -t "assets/$hash" -- {} +
cat > index.html <<EOF
<!doctype html>
<meta charset="utf-8">
<title>Symposion</title>
<script>
const target = new URL("/assets/$hash/index.html", location.origin);
target.search = location.search;
if (location.pathname !== "/" && location.pathname !== "/index.html") {
    target.searchParams.set("__symposion_route", location.pathname);
}
target.hash = location.hash;
location.replace(target.href);
</script>
EOF
