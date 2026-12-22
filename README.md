# easy-gentoo
easy gentoo is a gentoo install script that makes your life much more easy when installing gentoo

A script that installs Gentoo from the live CD. It asks a few questions at the start, then does the rest by itself.

> **Warning:** it erases the **whole disk** you choose, including Windows or anything else on it. There is no dual boot. Back up first, and try it in a virtual machine before using a real PC.

## You need

- A 64-bit Intel or AMD PC (UEFI or old BIOS)
- A disk of at least 30 GB (60 GB or more is better with a desktop)
- 4 GB of RAM or more
- Internet
- **Secure Boot turned off** in the BIOS/UEFI settings

## Easiest way: the ready-made ISO

The easy-gentoo ISO is the official Gentoo minimal CD with this installer added. The installer menu opens by itself when it starts.

1. Get `easy-gentoo.iso` from this repo's **Releases** page.
2. Put it on a USB stick (with [Rufus](https://rufus.ie), pick **DD mode**), or attach it to a virtual machine.
3. Start the PC from it, pick `1`, and answer the questions. For Wi-Fi, pick `2` first.

**VirtualBox:** 64-bit Gentoo, 4 GB RAM or more, 60 GB disk. To get the boot manager question, turn on *Enable EFI* in System settings.

**Build the ISO yourself:** on GitHub, open **Actions > Build ISO > Run workflow**. On Linux or WSL, see the top of [`iso/build-iso.sh`](iso/build-iso.sh). You can also give it an ISO you already downloaded.

## Or run the script on the normal Gentoo CD


1. Boot the [Gentoo live image](https://www.gentoo.org/downloads/).
2. Connect to the internet. A cable normally just works. For Wi-Fi, run `net-setup` (minimal CD) or use the network icon (LiveGUI).
3. Open a terminal and run this:

   ```sh
   wget https://raw.githubusercontent.com/baziboy569/easy-gentoo/main/install.sh
   sudo bash install.sh
   ```

   If you are already root, leave out `sudo`.
4. Answer the questions, check the summary, and type `ERASE` to start.
5. When it finishes, type `reboot` and take out the USB/CD.

## What you can choose

- **Boot manager:** GRUB or systemd-boot (old BIOS PCs always use GRUB)
- **Desktop:** KDE Plasma, Xfce, GNOME, or none
- **Init system:** OpenRC or systemd (GNOME always uses systemd)
- Keyboard, timezone, language, computer name, username and passwords

It also sets up the kernel, NetworkManager, sudo, swap, and sound and Firefox if you pick a desktop.

## How long it takes

It uses Gentoo's ready-made packages when it can, but some things may still be compiled. It can take from under an hour to many hours, depending on the PC.

## If it stops with an error

Don't reboot. Fix the problem (often the internet dropped), then run:

```sh
sudo bash install.sh --resume
```

On the easy-gentoo ISO, pick `3` in the menu instead.

It carries on without erasing anything again. The log is at `/mnt/gentoo/var/log/gentoo-install.log`.

## Good to know

- The base system's signature is checked before it is unpacked.
- NVIDIA cards use the open `nouveau` driver. You can install `x11-drivers/nvidia-drivers` afterwards.
- The disk is not encrypted.

## License

Open source under the [MIT License](LICENSE). You can use, change and share it, but it comes with no warranty. Bug reports and pull requests are welcome.

This is an unofficial project, not made or endorsed by the Gentoo Foundation.
