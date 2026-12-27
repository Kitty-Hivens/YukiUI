#!/usr/bin/env bash
# Looks a picture up with Google Lens, in the default browser.
#
#     lens-search.sh PICTURE [CAPTION]
#
# The browser sends the picture itself. Lens shows its results only to the
# client that sent it, so one sent from here with curl opened a page without
# it, and a host to put it on for Lens to fetch is a third party that sees the
# picture and can go away, as the one used before did.
#
# So this writes a page holding the picture, which posts it to Lens once the
# browser opens it. CAPTION is what the page says meanwhile.

set -euo pipefail

picture=$1
caption=${2:-Uploading to Google Lens...}

[[ -s "$picture" ]] || { echo "lens-search: no picture at $picture" >&2; exit 1; }

caption=${caption//&/"&amp;"}
caption=${caption//</"&lt;"}

folder="${YUKI_RUNTIME_DIR:-${XDG_RUNTIME_DIR:-/tmp}/quickshell}/media/lens"
mkdir -p -m 700 -- "$folder"
page=$(mktemp "$folder/XXXXXXXX.html")

{
    cat <<HTML
<!doctype html>
<meta charset="utf-8">
<meta name="color-scheme" content="light dark">
<title>Google Lens</title>
<style>
    body { display: grid; place-items: center; height: 100vh; margin: 0; font: 15px system-ui, sans-serif; }
</style>
<p>$caption</p>
<form method="post" enctype="multipart/form-data" hidden><input type="file" name="encoded_image"></form>
<script>
    const picture = "$(base64 -w 0 -- "$picture")";
HTML
    cat <<'HTML'
    const bytes = Uint8Array.from(atob(picture), c => c.charCodeAt(0));
    const files = new DataTransfer();
    files.items.add(new File([bytes], "picture.png", { type: "image/png" }));
    const form = document.querySelector("form");
    form.elements.encoded_image.files = files.files;
    form.action = "https://lens.google.com/v3/upload?ep=ccm&s=&st=" + Date.now();
    form.submit();
</script>
HTML
} > "$page"

# The page holds the picture, so it goes once the browser has had time to read it.
setsid -f sh -c 'sleep 60; rm -f -- "$1"' lens-cleanup "$page" > /dev/null 2>&1

gio open -- "$page"
