#!/bin/bash
## Remap the published index (mdim VRT) to the mirror: the same index, with
## each source the mirror holds read from the mirror, and every other
## source (days newer than the mirror's last sync) read from its original
## server. catalog.sh runs this on every catalog refresh, so the index
## matches the catalog published with it: the catalog addresses a date by
## its label (time=YYYY-MM-DD), and a date the local index lacks cannot be
## read. Writes WORK/mdim-mirror-<SRC>.vrt in place: the sums record that
## path as their source, so a new path would recompute every date. The
## published index is not touched.
##   bash pawsey/remap_index.sh     (MIRROR_FROM, MIRROR_TO, MIRROR_REMOTE in config.sh)
set -eu
source "$(dirname "$0")/config.sh"
cd "$WORK"
[ -n "$MIRROR_TO" ] || { echo "MIRROR_TO not set (pawsey/config.sh)" >&2; exit 1; }
command -v rclone >/dev/null || module load rclone/1.68.1
curl -fsS -o mdim-published-$SRC.vrt.tmp "$INDEX_URL"
mv mdim-published-$SRC.vrt.tmp mdim-published-$SRC.vrt
## the files the mirror holds, listed once under the sources' common directory
prefix=$(grep -o "$MIRROR_FROM[^<\"]*" mdim-published-$SRC.vrt | sed "s#^$MIRROR_FROM##" | sort -u |
  awk 'NR == 1 {p = $0} {while (p != "" && index($0, p) != 1) sub(/[^\/]*\/?$/, "", p)} END {print p}')
[ -n "$prefix" ] || { echo "no sources under $MIRROR_FROM in $INDEX_URL" >&2; exit 1; }
rclone lsf -R --files-only "$MIRROR_REMOTE$prefix" | sed "s#^#$prefix#" > mirror-$SRC.txt
$RUN python3 - "$MIRROR_FROM" "$MIRROR_TO" mdim-published-$SRC.vrt mirror-$SRC.txt mdim-mirror-$SRC.vrt.tmp <<'PY'
import re, sys
frm, to, src, listing, out = sys.argv[1:]
have = set(l.strip() for l in open(listing) if l.strip())
mirror, source = set(), set()
def sub(m):
    p = m.group(1)
    (mirror if p in have else source).add(p)
    return (to if p in have else frm) + p
text = re.sub(re.escape(frm) + r'([^<"]*)', sub, open(src).read())
open(out, "w").write(text)
print(f"sources: {len(mirror)} from the mirror ({len(have)} files listed there), "
      f"{len(source)} from the original server")
if source:
    s = sorted(source, key=lambda p: p.rsplit("/", 1)[-1])
    print("  from the original server:", s[0].rsplit("/", 1)[-1], "..", s[-1].rsplit("/", 1)[-1])
PY
## the mirror's files are listed; check that a sample reads over HTTPS
miss=0
for f in $(grep -o "$MIRROR_TO[^<\"]*\.nc" mdim-mirror-$SRC.vrt.tmp | sort -u | shuf -n 20 --random-source=<(yes)); do
  url=${f#/vsicurl/}
  curl -fsSI -o /dev/null "$url" || { echo "MISSING on mirror: $url"; miss=$((miss + 1)); }
done
[ "$miss" -eq 0 ] || { echo "mirror files listed but not readable: index not replaced" >&2; rm -f mdim-mirror-$SRC.vrt.tmp; exit 1; }
mv mdim-mirror-$SRC.vrt.tmp mdim-mirror-$SRC.vrt
echo "wrote $WORK/mdim-mirror-$SRC.vrt"
