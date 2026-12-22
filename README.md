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

## How to use it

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

- **Desktop:** KDE Plasma, Xfce, GNOME, or none
- **Init system:** OpenRC or systemd (GNOME always uses systemd)
- Keyboard, timezone, language, computer name, username and passwords

It also sets up the kernel, GRUB, NetworkManager, sudo, swap, and sound and Firefox if you pick a desktop.

## How long it takes

It uses Gentoo's ready-made packages when it can, but some things may still be compiled. It can take from under an hour to many hours, depending on the PC.

## If it stops with an error

Don't reboot. Fix the problem (often the internet dropped), then run:

```sh
sudo bash install.sh --resume
```

It carries on without erasing anything again. The log is at `/mnt/gentoo/var/log/gentoo-install.log`.

## Good to know

- The base system's signature is checked before it is unpacked.
- NVIDIA cards use the open `nouveau` driver. You can install `x11-drivers/nvidia-drivers` afterwards.
- The disk is not encrypted.

## License

Open source under the [MIT License](LICENSE). You can use, change and share it, but it comes with no warranty. Bug reports and pull requests are welcome.

This is an unofficial project, not made or endorsed by the Gentoo Foundation.
