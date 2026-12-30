#!/usr/bin/env bash
# Best-effort version of a reference database, for software_versions.yml and run_info.
#
# Two runs that used different database releases give different taxonomy, different resistance genes and
# different MAG quality calls, with nothing in the output to say so. Databases rarely carry a version in a
# fixed place, so this looks in the usual ones and, failing that, falls back to the folder's own name.
#
#   db_version.sh <folder or file>   ->  one line, never empty, never fails
set -uo pipefail

p="${1:-}"
[ -z "$p" ] && { echo "not given"; exit 0; }
[ -e "$p" ] || { echo "missing: $p"; exit 0; }

real=$(readlink -f "$p" 2>/dev/null || echo "$p")
dir=$real
[ -f "$real" ] && dir=$(dirname "$real")

first_line() { head -1 "$1" 2>/dev/null | tr -d '\r' | cut -c1-120; }

# 1. a file that holds the version
for f in VERSION version.txt VERSION.txt eggnog.db.version db_version.txt RELEASE release.txt; do
    [ -s "$dir/$f" ] && { first_line "$dir/$f"; exit 0; }
done

# 2. CARD ships its version inside card.json
if [ -s "$dir/card.json" ]; then
    v=$(grep -o '"model_type_description"' "$dir/card.json" >/dev/null 2>&1 && \
        python3 -c "import json,sys;d=json.load(open('$dir/card.json'));print(d.get('_version','') or d.get('_timestamp',''))" 2>/dev/null)
    [ -n "${v:-}" ] && { echo "CARD $v"; exit 0; }
fi

# 3. AMRFinderPlus writes its database version next to the data
[ -s "$dir/version.txt" ] && { first_line "$dir/version.txt"; exit 0; }

# 4. GTDB-Tk: the release is in the folder name of the data path (release220, r226, ...)
case "$real" in
    *[Rr]elease*|*/r[0-9][0-9][0-9]*) echo "$(basename "$real")"; exit 0 ;;
esac

# 5. nothing better: the folder's own name, which is usually how people record the release
echo "$(basename "$real") (no version file; name of the folder)"
