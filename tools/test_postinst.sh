#!/bin/bash
# test_postinst.sh: the package's postinst (package/postinst), run from a copy with its paths
# in a directory of its own and stand-ins for systemctl and systemd-detect-virt. Original
# (stock) firmware is never marked, and a mark an earlier version left is taken away, with its
# restart note, unless the owner made it ("owner"); firmware of ours is marked, and a restart
# asked for unless the check-in messages are off; an image build marks nothing. Run on Linux
# with dpkg (a debian:trixie container will do), as any user:
#   bash tools/test_postinst.sh
# Prints one line per case; exits non-zero if any case fails.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${1:-$HERE/../package/postinst}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
FAILS=0

mkdir -p "$T/bin" "$T/lib"
printf '#!/bin/sh\necho "systemctl $*" >> "%s/calls"\n' "$T" > "$T/bin/systemctl"
printf '#!/bin/sh\n[ -e "%s/chroot" ]\n' "$T" > "$T/bin/systemd-detect-virt"
chmod +x "$T/bin/"*
printf 'xx BirdsLikeWires OpenFrame EFI 26.11.32 (OF1) xx' > "$T/lib/of1-blw.bin"
sed -e "s|/sys/class/dmi/id/|$T/dmi/|g" -e "s|/var/lib/openframe-firmware|$T/var|g" -e "s|/run/reboot-required|$T/run/reboot-required|g" \
    -e "s|/boot/settings/interface.txt|$T/interface.txt|g" -e "s|^LIB=.*|LIB=$T/lib|" "$SRC" > "$T/postinst"

# case <name> <product: empty for stock> <bios version> <mark before: none | empty | owner> <reboot pkgs before, comma-separated>
#      <interface.txt> <chroot: yes> <want mark: none | empty | owner> <want pkgs after> <want restart note: yes | no>
case_() {
	local name=$1 product=$2 bios=$3 mark=$4 pkgs=$5 settings=$6 chroot=$7 wantm=$8 wantp=$9 wantr=${10} gotm gotp gotr out
	rm -rf "$T/dmi" "$T/var" "$T/run" "$T/chroot" "$T/calls"; mkdir -p "$T/dmi" "$T/var" "$T/run"
	printf '%s\n' "$product" > "$T/dmi/product_name"; printf '%s\n' "$bios" > "$T/dmi/bios_version"
	[ "$mark" = empty ] && : > "$T/var/pending"; [ "$mark" = owner ] && echo owner > "$T/var/pending"
	if [ -n "$pkgs" ]; then tr ',' '\n' <<< "$pkgs" > "$T/run/reboot-required.pkgs"; touch "$T/run/reboot-required"; fi
	printf '%b' "$settings" > "$T/interface.txt"
	[ "$chroot" = yes ] && touch "$T/chroot"
	out=$(PATH="$T/bin:$PATH" sh "$T/postinst" configure 2>&1)
	if [ ! -e "$T/var/pending" ]; then gotm=none; elif [ "$(cat "$T/var/pending")" = owner ]; then gotm=owner; else gotm=empty; fi
	gotp=$(paste -sd, "$T/run/reboot-required.pkgs" 2>/dev/null)
	[ -e "$T/run/reboot-required" ] && gotr=yes || gotr=no
	if [ "$gotm" = "$wantm" ] && [ "$gotp" = "$wantp" ] && [ "$gotr" = "$wantr" ]; then
		echo "ok   $name"
	else
		echo "FAIL $name: mark $gotm, pkgs '$gotp', note $gotr (want $wantm, '$wantp', $wantr)"
		sed 's/^/       /' <<< "$out" | tail -8
		FAILS=$((FAILS + 1))
	fi
}

case_ "stock, no mark: none made"                   ""            ""        none  ""                                ""            ""  none  ""                               no
case_ "stock, an old mark: taken away, note too"   ""            ""        empty openframe-firmware              ""            ""  none  ""                               no
case_ "stock, an old mark: other restarts kept"    ""            ""        empty "linux-image-6.18,openframe-firmware" ""          ""  none  "linux-image-6.18"               yes
case_ "stock, the owner's mark: kept"              ""            ""        owner openframe-firmware              ""            ""  owner "openframe-firmware"             yes
case_ "ours, older: marked, restart asked"         "OpenFrame 1" 26.11.31  none  ""                                ""            ""  empty "openframe-firmware"             yes
case_ "ours, current: marked, no restart"          "OpenFrame 1" 26.11.32  none  ""                                ""            ""  empty ""                               no
case_ "ours, older, check-ins off: no restart"     "OpenFrame 1" 26.11.31  none  ""                                'ping = Off\r\n' "" empty ""                         no
case_ "an image build: nothing marked"             ""            ""        none  ""                                ""            yes none  ""                               no

echo
[ "$FAILS" -eq 0 ] && echo "All passed." || echo "$FAILS failed."
exit "$FAILS"
