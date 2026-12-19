#!/usr/bin/env bash
# Search an image with Google Lens in the default browser.
#   lens-search.sh <image> [status line shown while the page uploads]
# Exits 3 when the browser fails to open, 1 on other failures.
# Lens ties results to the client that uploaded, so the browser posts the image itself from a
# local page that holds it inline.
set -euo pipefail

img=${1:?usage: lens-search.sh <image> [status line]}
[[ -s $img ]] || { echo "lens-search: no image at $img" >&2; exit 1; }
status=${2:-Uploading to Google Lens…}
status=${status//&/'&amp;'}; status=${status//</'&lt;'}; status=${status//>/'&gt;'}
status=${status//\"/'&quot;'}; status=${status//\'/'&#39;'}

dir=${XDG_RUNTIME_DIR:+$XDG_RUNTIME_DIR/ii-lens}
dir=${dir:-/tmp/ii-lens-$UID}
mkdir -p -m 700 "$dir"
# Under /tmp another user could have made it first.
[[ -d $dir && ! -L $dir && -O $dir ]] || { echo "lens-search: $dir isn't a directory owned by this user" >&2; exit 1; }
chmod 700 "$dir"
find "$dir" -name 'lens-*.html' -mmin +5 -delete 2>/dev/null || true
page=$(mktemp "$dir/lens-XXXXXXXX.html")
trap 'rm -f "$page"' EXIT

{
    printf '%s' '<!doctype html>
<html><head><meta charset="utf-8"><title>Google Lens</title>
<meta name="color-scheme" content="dark light">
<style>
  html, body { height: 100%; margin: 0; }
  body { display: grid; place-items: center; font: 15px system-ui, sans-serif;
         background: #fff; color: #5f6368; }
  @media (prefers-color-scheme: dark) { body { background: #1f1f1f; color: #9aa0a6; } }
  form { display: none; }
</style></head>
<body>
<p dir="auto">'
    printf '%s' "$status"
    printf '%s' '</p>
<form id="f" method="POST" enctype="multipart/form-data"><input type="file" name="encoded_image" id="i"></form>
<script>
const b64 = "'
    base64 -w0 "$img"
    printf '%s' '";
const bin = atob(b64);
const bytes = new Uint8Array(bin.length);
for (let k = 0; k < bin.length; k++) bytes[k] = bin.charCodeAt(k);
const dt = new DataTransfer();
dt.items.add(new File([bytes], "image.png", { type: "image/png" }));
document.getElementById("i").files = dt.files;
const form = document.getElementById("f");
form.action = "https://lens.google.com/v3/upload?ep=ccm&s=&st=" + Date.now();
form.submit();
</script>
</body></html>
'
} > "$page"

# The page holds the screenshot: remove it once a slow-starting browser has had time to read it
# (the sweep above uses the same 5 minutes).
setsid -f sh -c 'sleep 300; rm -f "$1"' sh "$page" >/dev/null 2>&1
trap - EXIT
# A browser that wasn't running keeps xdg-open in the foreground until it closes, so only a
# quick failure counts as one.
setsid xdg-open "$page" >/dev/null 2>&1 &
opener=$!
for _ in {1..20}; do
    if ! kill -0 "$opener" 2>/dev/null; then
        wait "$opener" && exit 0
        rm -f "$page"
        exit 3
    fi
    sleep 0.1
done
