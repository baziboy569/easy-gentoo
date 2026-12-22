#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Puts easy-gentoo on the official Gentoo minimal CD, so it starts by itself.
#
#   sudo bash iso/build-iso.sh                 download the newest minimal ISO and use it
#   sudo bash iso/build-iso.sh my-gentoo.iso   use an ISO you already have
#
# On Debian/Ubuntu/WSL, first:
#   sudo apt install xorriso squashfs-tools mtools grub-pc-bin grub-efi-amd64-bin grub-common gnupg wget
#
set -Eeuo pipefail

MIRROR=${MIRROR:-https://distfiles.gentoo.org}
OUT=${OUT:-$PWD/easy-gentoo.iso}
REPO=$(cd "$(dirname "$0")/.." && pwd)

say() { printf '\n>>> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Run this with sudo (it has to keep the CD's file owners right)."
for tool in xorriso unsquashfs mksquashfs grub-mkrescue mformat wget gpg; do
    command -v "$tool" >/dev/null || die "Missing tool: $tool (see the top of this script)."
done
for dir in i386-pc x86_64-efi; do
    [[ -d /usr/lib/grub/$dir ]] || die "GRUB's $dir files are missing (see the top of this script)."
done

INPUT=
if [[ -n ${1:-} ]]; then
    INPUT=$(readlink -e "$1") || die "Can't find $1."
    [[ $INPUT != "$(readlink -m "$OUT")" ]] || die "The input and output can't be the same file."
fi

WORK=$(mktemp -d "${WORKDIR:-/var/tmp}/easy-gentoo.XXXXXX")
trap 'rm -rf "${WORK:?}"' EXIT

if [[ -z $INPUT ]]; then
    base=$MIRROR/releases/amd64/autobuilds
    export GNUPGHOME=$WORK/gnupg
    mkdir -m 700 "$GNUPGHOME"
    say "Downloading the newest Gentoo minimal ISO"
    gpg --quiet --auto-key-locate clear,nodefault,wkd --locate-keys releng@gentoo.org >/dev/null ||
        die "Couldn't get Gentoo's signing key."
    wget -q -O "$WORK/latest.txt" "$base/latest-install-amd64-minimal.txt"
    gpg --quiet --output "$WORK/latest-checked.txt" --decrypt "$WORK/latest.txt" ||
        die "The signature on Gentoo's download list is bad."
    file=$(awk '$1 ~ /^[0-9TZ]+\/install-amd64-minimal-.*\.iso$/ {print $1; exit}' "$WORK/latest-checked.txt")
    [[ -n $file ]] || die "Couldn't read Gentoo's download list."
    INPUT=$WORK/official.iso
    wget -nv --tries=5 -O "$INPUT" "$base/$file"
    wget -q -O "$INPUT.asc" "$base/$file.asc"
    gpg --verify "$INPUT.asc" "$INPUT" || die "BAD SIGNATURE on the ISO, so I stopped."
    gpgconf --kill all 2>/dev/null || true
fi

say "Unpacking the ISO"
CD=$WORK/cd
ROOT=$WORK/root
xorriso -osirrox on -indev "$INPUT" -extract / "$CD"
chmod -R u+w "$CD"
[[ -f $CD/image.squashfs && -f $CD/boot/grub/grub.cfg ]] ||
    die "This doesn't look like a Gentoo minimal ISO."

# The CD finds itself by its label, so the new ISO needs the same one.
LABEL=$(grep -oE 'CDLABEL=[^[:space:]]+' "$CD/boot/grub/grub.cfg" | head -n 1 || true)
LABEL=${LABEL#CDLABEL=}
[[ -n $LABEL ]] || die "Can't find the CD label in its boot menu. Is this ISO too old?"

compression=$(unsquashfs -s "$CD/image.squashfs" | awk '/^Compression/ {c = $2} END {print c}')
unsquashfs -no-progress -d "$ROOT" "$CD/image.squashfs"

say "Adding easy-gentoo"
[[ -f $ROOT/root/.bash_profile ]] || die "This CD doesn't log in the way I expect."
install -Dm755 "$REPO/install.sh" "$ROOT/opt/easy-gentoo/install.sh"
install -Dm755 "$REPO/iso/launcher.sh" "$ROOT/opt/easy-gentoo/launcher.sh"
cat >> "$ROOT/root/.bash_profile" <<'PROFILE'

# Open the easy-gentoo menu once, on the first screen only.
alias easy-gentoo=/opt/easy-gentoo/launcher.sh
if [[ $(tty) == /dev/tty1 && ! -e /run/easy-gentoo-started ]]; then
    touch /run/easy-gentoo-started
    /opt/easy-gentoo/launcher.sh
fi
PROFILE

say "Packing it again (takes a few minutes)"
rm "$CD/image.squashfs"
mksquashfs "$ROOT" "$CD/image.squashfs" -noappend -no-progress -comp "${compression:-xz}"
rm -rf "${ROOT:?}"

# grub-mkrescue adds its own boot files. Remove the old ones so versions don't mix.
for old in boot/grub/i386-pc boot/grub/i386-efi boot/grub/x86_64-efi boot/grub/roms \
           efi EFI System mach_kernel efi.img boot.catalog .disk; do
    rm -rf "${CD:?}/${old:?}"
done

# Same command Gentoo's own release tool (catalyst) uses.
grub-mkrescue --mbr-force-bootable -volid "$LABEL" -joliet -iso-level 3 -o "$OUT" "$CD"

say "Checking the result"
report=$(xorriso -indev "$OUT" -report_el_torito plain -find / -maxdepth 1 2>&1)
for want in "'$LABEL'" BIOS UEFI /image.squashfs; do
    grep -qF -- "$want" <<<"$report" || die "The new ISO is missing: $want"
done
if [[ -n ${SUDO_UID:-} ]]; then chown "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$OUT"; fi
say "Done: $OUT ($(du -h "$OUT" | cut -f1))"
