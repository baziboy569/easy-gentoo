#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Simple Gentoo installer for 64-bit (amd64) PCs.
# Run it as root from the Gentoo live CD / live USB.
#
#   bash install.sh            start an install (ERASES the disk you choose)
#   bash install.sh --resume   carry on after a failure, without starting over
#
set -Eeuo pipefail

TARGET=/mnt/gentoo
MIRROR=${MIRROR:-https://distfiles.gentoo.org}
STEP2=/root/gentoo-install-step2.sh      # path inside the new system
LOG=/var/log/gentoo-install.log          # path inside the new system
CAN_RESUME=no
SELF=$(readlink -f "$0")

say()  { printf '\n\033[1;32m>>> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!! %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

on_error() {
    local code=$? line=$1
    [[ $BASHPID == "$$" ]] || exit "$code"      # only report once
    trap - ERR
    warn "Something failed (line $line, exit code $code)."
    if [[ $CAN_RESUME == yes ]]; then
        warn "Don't reboot. Fix the problem (often just the internet), then run:"
        warn "    bash $SELF --resume"
        warn "Full log: $TARGET$LOG"
    fi
    exit "$code"
}

# ---------------------------------------------------------------- questions --

# ask VARIABLE "Question" "default"
ask() {
    local reply
    read -r -p "$2 [$3]: " reply
    printf -v "$1" '%s' "${reply:-$3}"
}

# choose VARIABLE "Question" option1 option2 ...   (first one is the default)
choose() {
    local var=$1 question=$2 reply i
    shift 2
    local options=("$@")
    echo
    echo "$question"
    for i in "${!options[@]}"; do echo "  $((i + 1))) ${options[i]}"; done
    while true; do
        read -r -p "Number [1]: " reply
        reply=${reply:-1}
        if [[ $reply =~ ^[1-9]$ ]] && (( reply <= ${#options[@]} )); then
            printf -v "$var" '%s' "${options[reply - 1]}"
            return
        fi
        echo "Pick a number from 1 to ${#options[@]}."
    done
}

ask_password() {
    local first second
    while true; do
        read -r -s -p "$2: " first; echo
        read -r -s -p "Same again: " second; echo
        if [[ -z $first ]]; then echo "It can't be empty."
        elif [[ $first != "$second" ]]; then echo "They don't match, try again."
        else printf -v "$1" '%s' "$first"; return
        fi
    done
}

# sda -> sda1, nvme0n1 -> nvme0n1p1
part() { if [[ $1 =~ [0-9]$ ]]; then echo "${1}p$2"; else echo "$1$2"; fi; }

check_environment() {
    [[ $EUID -eq 0 ]] || die "Run this as root (try: sudo bash install.sh)."
    [[ $(uname -m) == x86_64 ]] || die "This only supports 64-bit x86 PCs."
    [[ -t 0 ]] || die "Download the script first, then run: bash install.sh"

    local tool missing=()
    for tool in sfdisk wipefs lsblk blkid udevadm mkfs.ext4 mkfs.vfat mkswap \
                wget gpg tar xz chroot mountpoint; do
        command -v "$tool" >/dev/null || missing+=("$tool")
    done
    (( ${#missing[@]} == 0 )) || die "Missing tools: ${missing[*]}. Use the official Gentoo live image."

    BOOT_MODE=bios
    if [[ -d /sys/firmware/efi ]]; then
        BOOT_MODE=uefi
        [[ $(cat /sys/firmware/efi/fw_platform_size 2>/dev/null || echo 64) == 64 ]] ||
            die "This PC has 32-bit UEFI, which this script doesn't support."
    fi

    say "Checking the internet connection"
    wget -q --timeout=20 --tries=3 -O /dev/null \
        "$MIRROR/releases/amd64/autobuilds/latest-stage3-amd64-openrc.txt" ||
        die "Can't reach $MIRROR. Connect first (for Wi-Fi try 'net-setup' or 'nmtui') and check 'date' is right."

    # A wrong clock breaks downloads and signature checks.
    if command -v chronyd >/dev/null; then
        chronyd -q -t 20 'pool pool.ntp.org iburst' >/dev/null 2>&1 || true
    fi
}

ask_questions() {
    local disks=() name size type ro model bytes check_tz=no

    while read -r name size type ro model; do
        [[ $type == disk && $ro == 0 ]] || continue
        [[ $name == /dev/zram* || $name == /dev/ram* || $name == /dev/fd* ]] && continue
        disks+=("$name  $size  $model")
    done < <(lsblk -dnpo NAME,SIZE,TYPE,RO,MODEL)
    (( ${#disks[@]} )) || die "No disks found."

    choose DISK "Which disk should Gentoo go on? EVERYTHING on it will be erased." "${disks[@]}"
    DISK=${DISK%% *}

    if lsblk -nro MOUNTPOINT "$DISK" | grep -Ev '^(\[SWAP\])?$' >/dev/null; then
        die "$DISK is in use right now. It may be your live USB. Unmount it or choose another disk."
    fi
    bytes=$(lsblk -bdno SIZE "$DISK")
    (( bytes >= 30 * 1000 ** 3 )) || die "$DISK is too small. You need at least 30 GB."

    if [[ $BOOT_MODE == uefi ]]; then
        choose BOOTLOADER "Which boot manager? (GRUB is the safe pick, systemd-boot is smaller and simpler)" \
            grub systemd-boot
    else
        BOOTLOADER=grub
        echo "Using GRUB, because systemd-boot needs UEFI and this PC started in BIOS mode."
    fi

    choose DESKTOP "Which desktop?" kde xfce gnome none
    if [[ $DESKTOP == gnome ]]; then
        INIT=systemd
        echo "Using systemd, because GNOME depends on it."
    else
        choose INIT "Which init system? (OpenRC is the Gentoo classic)" openrc systemd
    fi

    echo
    while true; do
        ask KEYMAP "Keyboard layout (us, uk, fr, de, es...)" us
        [[ $KEYMAP =~ ^[A-Za-z0-9_.-]+$ ]] || { echo "That isn't a layout name."; continue; }
        # Switch now, so the passwords below are typed with the final layout.
        [[ $(tty) =~ ^/dev/tty[0-9]+$ ]] || break
        loadkeys "$KEYMAP" 2>/dev/null && break
        echo "I don't know that layout, try again."
    done

    # The minimal CD ships an empty zoneinfo folder, so names can't be checked there.
    # install_stage3 checks again, using the new system's list.
    [[ ! -f /usr/share/zoneinfo/Europe/Paris ]] || check_tz=yes
    while true; do
        ask TIMEZONE "Timezone (like Europe/Paris)" UTC
        [[ $TIMEZONE =~ ^[A-Za-z0-9_+/-]+$ ]] || { echo "Not a timezone name."; continue; }
        [[ $check_tz == no || -f /usr/share/zoneinfo/$TIMEZONE ]] && break
        echo "I don't know that timezone, try again."
    done

    while true; do
        ask LOCALE "Language (like en_US.UTF-8 or fr_FR.UTF-8)" en_US.UTF-8
        [[ $LOCALE =~ ^[a-z]{2,3}_[A-Z]{2}\.UTF-8$ ]] && break
        echo "It has to look like en_US.UTF-8."
    done

    while true; do
        ask NEW_HOSTNAME "Name for this computer" gentoo
        [[ $NEW_HOSTNAME =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]] && break
        echo "Letters, numbers and dashes only."
    done

    while true; do
        ask NEW_USER "Your username (lowercase)" user
        [[ $NEW_USER =~ ^[a-z_][a-z0-9_-]{0,30}$ && $NEW_USER != root ]] && break
        echo "Lowercase letters and numbers only, and not 'root'."
    done
    ask_password USER_PASSWORD "Password for $NEW_USER"
    ask_password ROOT_PASSWORD "Password for root (the admin account)"
}

confirm() {
    local reply
    cat <<EOF

  Disk:      $DISK  (WILL BE ERASED)
  Boot mode: $BOOT_MODE
  Boot mgr:  $BOOTLOADER
  Desktop:   $DESKTOP
  Init:      $INIT
  Keyboard:  $KEYMAP
  Timezone:  $TIMEZONE
  Language:  $LOCALE
  Computer:  $NEW_HOSTNAME
  Username:  $NEW_USER

What is on $DISK now:
EOF
    lsblk -o NAME,SIZE,FSTYPE,LABEL "$DISK"
    echo
    echo "This permanently deletes everything on $DISK, including any other system on it."
    read -r -p "Type ERASE to continue, anything else to quit: " reply
    [[ $reply == ERASE ]] || { echo "Nothing was changed."; exit 0; }
}

# -------------------------------------------------------------------- disk --

prepare_disk() {
    local p ram_gb swap_gb first
    say "Partitioning $DISK"

    while read -r p; do
        swapoff "$p" 2>/dev/null || true
    done < <(lsblk -nrpo NAME "$DISK")

    ram_gb=$(( ($(awk '/^MemTotal/ {print $2}' /proc/meminfo) + 1048575) / 1048576 ))
    swap_gb=$(( ram_gb < 4 ? 4 : ram_gb > 8 ? 8 : ram_gb ))

    if [[ $BOOT_MODE == uefi ]]; then
        first="size=1GiB, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B"   # EFI system
    else
        first="size=2MiB, type=21686148-6449-6E6F-744E-656564454649"   # BIOS boot
    fi
    wipefs -a "$DISK" >/dev/null
    sfdisk --wipe always --wipe-partitions always "$DISK" <<EOF
label: gpt
$first
size=${swap_gb}GiB, type=0657FD6D-A4AB-43C4-84E5-0933C84B4F4F
type=0FC63DAF-8483-4772-8E79-3D69D8477DE4
EOF
    udevadm settle

    BOOT_PART=$(part "$DISK" 1)
    SWAP_PART=$(part "$DISK" 2)
    ROOT_PART=$(part "$DISK" 3)
    [[ -b $ROOT_PART ]] || die "$ROOT_PART didn't appear. Reboot the live CD and try again."

    say "Formatting"
    [[ $BOOT_MODE == bios ]] || mkfs.vfat -F 32 "$BOOT_PART"
    mkswap "$SWAP_PART"
    mkfs.ext4 -F -q "$ROOT_PART"

    mkdir -p "$TARGET"
    mount "$ROOT_PART" "$TARGET"
    swapon "$SWAP_PART"
    if [[ $BOOT_MODE == uefi ]]; then
        mkdir -p "$TARGET/efi"
        mount "$BOOT_PART" "$TARGET/efi"
    fi
}

# ------------------------------------------------------------- base system --

install_stage3() {
    local variant=$INIT base file tarball key=/usr/share/openpgp-keys/gentoo-release.asc
    [[ $DESKTOP == none ]] || variant=desktop-$INIT
    base=$MIRROR/releases/amd64/autobuilds

    say "Downloading the Gentoo base system ($variant)"
    GNUPGHOME=$(mktemp -d)
    export GNUPGHOME
    if [[ -f $key ]]; then
        gpg --quiet --import "$key"
    else
        gpg --auto-key-locate clear,nodefault,wkd --locate-key releng@gentoo.org >/dev/null ||
            die "Couldn't get Gentoo's signing key."
    fi

    cd "$TARGET"
    wget -q -O latest.txt "$base/latest-stage3-amd64-$variant.txt"
    # gpg writes the text even if the signature is bad, so its exit code matters.
    gpg --quiet --yes --output latest-checked.txt --decrypt latest.txt ||
        die "The signature on Gentoo's download list is bad, so I stopped."
    file=$(awk '$1 ~ /^[0-9TZ]+\/stage3-.*\.tar\.xz$/ {print $1; exit}' latest-checked.txt)
    [[ -n $file ]] || die "Couldn't read Gentoo's download list."

    tarball=${file##*/}
    wget --tries=5 -O "$tarball" "$base/$file"
    wget -q -O "$tarball.asc" "$base/$file.asc"
    say "Checking that the download is really from Gentoo"
    gpg --verify "$tarball.asc" "$tarball" ||
        die "BAD SIGNATURE. The download is damaged or fake, so I stopped."

    say "Unpacking (takes a few minutes)"
    tar xpf "$tarball" --xattrs-include='*.*' --numeric-owner -C "$TARGET"
    rm -f "$tarball" "$tarball.asc" latest.txt latest-checked.txt
    cd /
    gpgconf --kill all 2>/dev/null || true
    rm -rf "$GNUPGHOME"
    unset GNUPGHOME

    [[ -f $TARGET/usr/share/zoneinfo/$TIMEZONE ]] ||
        { warn "Unknown timezone $TIMEZONE, using UTC."; TIMEZONE=UTC; }
}

write_config() {
    local cores ram_gb jobs root_uuid
    say "Writing settings"

    cores=$(nproc)
    ram_gb=$(( $(awk '/^MemTotal/ {print $2}' /proc/meminfo) / 1000000 ))
    jobs=$(( ram_gb / 2 < cores ? ram_gb / 2 : cores ))     # about 2 GB per job
    (( jobs >= 1 )) || jobs=1

    sed -i 's/^COMMON_FLAGS=.*/COMMON_FLAGS="-march=native -O2 -pipe"/' "$TARGET/etc/portage/make.conf"
    cat >> "$TARGET/etc/portage/make.conf" <<EOF

# Added by the installer
MAKEOPTS="-j$jobs"
# Use Gentoo's signed ready-made packages when they match (much faster)
FEATURES="getbinpkg binpkg-request-signature"
ACCEPT_LICENSE="-* @FREE @BINARY-REDISTRIBUTABLE"
GRUB_PLATFORMS="efi-64 pc"
GENTOO_MIRRORS="$MIRROR"
EOF

    mkdir -p "$TARGET/etc/portage/package.use"
    if [[ $BOOTLOADER == grub ]]; then
        echo 'sys-kernel/installkernel dracut grub'
    else
        echo 'sys-kernel/installkernel dracut systemd systemd-boot'
        if [[ $INIT == systemd ]]; then
            echo 'sys-apps/systemd boot kernel-install'
        else
            echo 'sys-apps/systemd-utils boot kernel-install'
        fi
    fi > "$TARGET/etc/portage/package.use/installkernel"

    # Without these, Gentoo refuses to install a kernel from inside a chroot,
    # because it would copy the live CD's boot options.
    root_uuid=$(blkid -s UUID -o value "$ROOT_PART")
    [[ -n $root_uuid ]] || die "Couldn't read the ID of $ROOT_PART."
    mkdir -p "$TARGET/etc/dracut.conf.d" "$TARGET/etc/kernel"
    echo "kernel_cmdline=\"root=UUID=$root_uuid\"" > "$TARGET/etc/dracut.conf.d/00-easy-gentoo.conf"
    if [[ $BOOTLOADER == systemd-boot ]]; then
        echo "root=UUID=$root_uuid ro" > "$TARGET/etc/kernel/cmdline"
        echo gentoo > "$TARGET/etc/kernel/entry-token"
        if ! grep -qE '^[0-9a-f]{32}$' "$TARGET/etc/machine-id" 2>/dev/null; then
            tr -d - < /proc/sys/kernel/random/uuid > "$TARGET/etc/machine-id"
        fi
    fi
    [[ $DESKTOP == none ]] ||
        echo 'media-video/pipewire sound-server' > "$TARGET/etc/portage/package.use/pipewire"

    {
        echo "UUID=$root_uuid  /     ext4  defaults,noatime  0 1"
        echo "UUID=$(blkid -s UUID -o value "$SWAP_PART")  none  swap  sw                0 0"
        if [[ $BOOT_MODE == uefi ]]; then
            echo "UUID=$(blkid -s UUID -o value "$BOOT_PART")  /efi  vfat  umask=0077        0 2"
        fi
    } > "$TARGET/etc/fstab"

    echo "$NEW_HOSTNAME" > "$TARGET/etc/hostname"
    if [[ $INIT == openrc ]]; then
        echo "hostname=\"$NEW_HOSTNAME\"" > "$TARGET/etc/conf.d/hostname"
        sed -i "s/^keymap=.*/keymap=\"$KEYMAP\"/" "$TARGET/etc/conf.d/keymaps"
    else
        echo "KEYMAP=$KEYMAP" > "$TARGET/etc/vconsole.conf"
    fi

    if [[ $DESKTOP != none ]]; then
        local layout=${KEYMAP%%-*}
        [[ $layout != uk ]] || layout=gb
        mkdir -p "$TARGET/etc/X11/xorg.conf.d"
        cat > "$TARGET/etc/X11/xorg.conf.d/00-keyboard.conf" <<EOF
Section "InputClass"
    Identifier "keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "$layout"
EndSection
EOF
    fi

    printf '%s\n' 'en_US.UTF-8 UTF-8' "$LOCALE UTF-8" | sort -u > "$TARGET/etc/locale.gen"
    ln -sfn "../usr/share/zoneinfo/$TIMEZONE" "$TARGET/etc/localtime"
    cp --dereference --remove-destination /etc/resolv.conf "$TARGET/etc/resolv.conf"
}

mount_system_dirs() {
    mount --types proc /proc "$TARGET/proc"
    mount --rbind /sys "$TARGET/sys";  mount --make-rslave "$TARGET/sys"
    mount --rbind /dev "$TARGET/dev";  mount --make-rslave "$TARGET/dev"
    mount --bind  /run "$TARGET/run";  mount --make-slave  "$TARGET/run"
}

in_target() {
    chroot "$TARGET" /usr/bin/env -i HOME=/root TERM="${TERM:-linux}" \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin "$@"
}

set_password() {
    # The passwords go straight through a pipe and are never saved in a file.
    printf '%s:%s\n' "$1" "$2" | in_target chpasswd -c SHA512 && return
    warn "Couldn't set the password for $1 automatically. Please type it again:"
    until in_target passwd "$1"; do :; done
}

create_users() {
    say "Creating your account"
    local group
    in_target useradd -m -G wheel -s /bin/bash "$NEW_USER"
    for group in audio video usb; do
        if grep -q "^$group:" "$TARGET/etc/group"; then
            in_target usermod -aG "$group" "$NEW_USER"
        fi
    done
    set_password root "$ROOT_PASSWORD"
    set_password "$NEW_USER" "$USER_PASSWORD"
    unset ROOT_PASSWORD USER_PASSWORD
}

# ------------------------------------------ step 2: runs in the new system --
# Every action in here is safe to repeat, so --resume can simply run it again.

get() {
    # Let Portage switch on USE flags it needs, but never unstable packages.
    CONFIG_PROTECT_MASK=/etc/portage emerge --verbose --autounmask=y \
        --autounmask-continue=y --autounmask-keep-keywords=y \
        --autounmask-keep-masks=y --autounmask-license=n "$@"
}

enable_service() {
    if [[ $INIT == systemd ]]; then
        systemctl enable "$1"
    elif [[ ! -e /etc/runlevels/${2:-default}/$1 ]]; then
        rc-update add "$1" "${2:-default}"
    fi
}

install_bootloader() {
    if [[ $BOOTLOADER == systemd-boot ]]; then
        [[ -f /usr/lib/systemd/boot/efi/systemd-bootx64.efi ]] ||
            die "systemd-boot wasn't built, so it can't be installed."
        # This also installs the fallback copy that boots without a boot entry.
        # In a chroot the boot entry is skipped unless --variables=yes is given.
        if ! bootctl --esp-path=/efi --variables=yes install; then
            warn "Couldn't add a UEFI boot entry. The fallback one should still work."
            bootctl --esp-path=/efi --no-variables install
        fi
        echo 'timeout 5' > /efi/loader/loader.conf
        return
    fi

    get --noreplace sys-boot/grub
    if [[ $BOOT_MODE == uefi ]]; then
        # The --removable copy boots even if the PC forgets its boot entries.
        grub-install --target=x86_64-efi --efi-directory=/efi --removable
        grub-install --target=x86_64-efi --efi-directory=/efi --bootloader-id=Gentoo ||
            warn "Couldn't add a UEFI boot entry. The fallback one should still work."
    else
        grub-install --target=i386-pc "$DISK"
    fi
}

# Is there a boot menu entry with a kernel and a startup image (initramfs)?
kernel_is_bootable() {
    if [[ $BOOTLOADER == systemd-boot ]]; then
        grep -qs '^linux' /efi/loader/entries/*.conf && grep -qs '^initrd' /efi/loader/entries/*.conf
    else
        { compgen -G '/boot/initramfs*' || compgen -G '/boot/initrd*'; } >/dev/null &&
            grep -qs '^[[:space:]]*linux' /boot/grub/grub.cfg
    fi
}

step2() {
    local profile base wanted dm=''
    set +u; source /etc/profile || true; set -u

    say "Downloading the package list"
    emerge-webrsync
    getuto      # sets up the keys that verify ready-made packages

    if [[ $DESKTOP == kde || $DESKTOP == gnome ]]; then
        profile=$(readlink -f /etc/portage/make.profile)
        profile=${profile##*/profiles/}
        base=${profile%%/desktop*}
        wanted=$base/desktop/${DESKTOP/kde/plasma}
        [[ $INIT == openrc ]] || wanted+=/systemd
        eselect profile set "$wanted"
    fi

    say "Setting the language"
    locale-gen
    eselect locale set "${LOCALE/UTF-8/utf8}"
    env-update
    set +u; source /etc/profile || true; set -u

    say "Updating the base system (this can take a while)"
    get --update --deep --newuse @world

    say "Installing the bootloader and kernel"
    install_bootloader
    get --noreplace sys-kernel/linux-firmware
    if grep -q GenuineIntel /proc/cpuinfo; then
        get --noreplace sys-firmware/intel-microcode
    fi
    get --noreplace sys-kernel/installkernel sys-kernel/gentoo-kernel-bin
    [[ $BOOTLOADER != grub ]] || grub-mkconfig -o /boot/grub/grub.cfg
    if ! kernel_is_bootable; then
        # The kernel package can be installed while its boot files are not
        # (after an earlier failure), so ask it to set them up again.
        warn "The boot files are incomplete, setting them up again."
        emerge --config sys-kernel/gentoo-kernel-bin
        [[ $BOOTLOADER != grub ]] || grub-mkconfig -o /boot/grub/grub.cfg
        kernel_is_bootable || die "The kernel's boot files are missing, so the system wouldn't boot."
    fi

    say "Installing network and basic tools"
    get --noreplace net-misc/networkmanager app-admin/sudo app-editors/nano
    echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/wheel
    chmod 440 /etc/sudoers.d/wheel
    if [[ $INIT == openrc ]]; then
        get --noreplace app-admin/sysklogd net-misc/chrony
        enable_service sysklogd
        enable_service chronyd
    else
        systemd-machine-id-setup
        systemctl preset-all --preset-mode=enable-only
        # NetworkManager handles the network instead of these two.
        systemctl disable systemd-networkd.service systemd-networkd-wait-online.service || true
        enable_service systemd-timesyncd
    fi
    enable_service NetworkManager

    if [[ $DESKTOP != none ]]; then
        say "Installing the $DESKTOP desktop (the longest part, can take hours)"
        case $DESKTOP in
            kde)   dm=sddm
                   get --noreplace kde-plasma/plasma-meta kde-apps/konsole \
                       kde-apps/dolphin kde-apps/kate x11-misc/sddm ;;
            xfce)  dm=lightdm
                   get --noreplace xfce-base/xfce4-meta x11-terms/xfce4-terminal \
                       x11-misc/lightdm x11-misc/lightdm-gtk-greeter ;;
            gnome) dm=gdm
                   get --noreplace gnome-base/gnome-light gnome-base/gdm ;;
        esac
        get --noreplace media-video/pipewire media-video/wireplumber www-client/firefox-bin

        if [[ $INIT == openrc ]]; then
            get --noreplace gui-libs/display-manager-init
            sed -i "s/^DISPLAYMANAGER=.*/DISPLAYMANAGER=\"$dm\"/" /etc/conf.d/display-manager
            enable_service dbus
            enable_service elogind boot
            enable_service display-manager
        else
            enable_service "$dm"
            systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service
        fi
    fi
}

write_step2() {
    {
        echo '#!/bin/bash'
        echo 'set -Eeuo pipefail'
        declare -p DISK BOOT_MODE BOOTLOADER DESKTOP INIT LOCALE
        declare -f say warn die get enable_service install_bootloader kernel_is_bootable step2
        echo step2
    } > "$TARGET$STEP2"
}

run_step2() {
    CAN_RESUME=yes
    in_target /bin/bash "$STEP2" 2>&1 | tee -a "$TARGET$LOG"
}

finish() {
    CAN_RESUME=no
    rm -f "$TARGET$STEP2"
    sync
    cd /
    if umount -R "$TARGET" 2>/dev/null; then :; else umount -R -l "$TARGET" || true; fi
    say "Gentoo is installed!"
    echo "Type 'reboot' and take the live USB/CD out."
}

main() {
    trap 'on_error $LINENO' ERR
    case ${1:-} in
        --resume)
            [[ $EUID -eq 0 ]] || die "Run this as root."
            [[ -f $TARGET$STEP2 ]] ||
                die "There is nothing to resume. Run it without --resume to start an install."
            run_step2
            finish
            return ;;
        '') ;;
        *) echo "Usage: bash install.sh [--resume]"; exit 1 ;;
    esac

    check_environment
    if mountpoint -q "$TARGET"; then
        die "$TARGET is already in use. Use --resume to continue an install, or 'umount -R $TARGET' to start over."
    fi
    ask_questions
    confirm
    prepare_disk
    install_stage3
    write_config
    mount_system_dirs
    create_users
    write_step2
    run_step2
    finish
}

main "$@"
