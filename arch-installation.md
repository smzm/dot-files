# Arch installation

## 0. Before you start

- First, download the Arch Linux installation ISO from the [Arch Linux website](https://www.archlinux.org/download/).
- Among the variety of files, choose the ISO `archlinux-xxxx.xx.xx-x86_64.iso` and signature `archlinux-xxxx.xx.xx-x86_64.iso.sig` files
- When the ISO is downloaded, you need to check its signature to make sure it has not been compromised;
  `gpg --keyserver-options auto-key-retrieve --verify /path/to/archlinux.iso.sig` <br>
  If you see `“Good signature from …“`, this means everything is alright.
- Next, you need to write it to your USB flash drive. First identify the USB device: <br>
  `lsblk -o NAME,PATH,SIZE,MODEL,TRAN,MOUNTPOINTS` <br>
  Unmount its mounted partitions, then open the Linux terminal and use the following command: <br>
  `dd bs=4M if=path/to/archlinux-version-x86_64.iso of=/dev/sdx conv=fsync oflag=direct status=progress` - **_Restore the USB drive :_** After you have used the bootable USB flash drive, you need to restore it back to its normal not-bootable state
  `sudo wipefs --all /dev/sdX` 
  After that create a new partition on it: <br>
  `fdisk /dev/sdX`
- #### Firmware / BIOS settings
- Before installing, set your firmware to `Boot mode: UEFI`, `Partition style: GPT`, disable `CSM/Legacy`, and disable `Secure Boot` for the initial installation.
- If your machine has both Intel and NVIDIA GPUs (hybrid graphics) and you want both visible, enable the integrated GPU or an equivalent `iGPU Multi-Monitor` firmware option.
- If the Arch ISO cannot see an NVMe disk, check the Intel VMD/RST/RAID settings in your firmware. Don't change the storage-controller mode blindly on a machine that already boots another OS.
- #### Dual boot `Windows` + `Arch`
- If you want to install Windows11 and Arch in dual boot, first install windows.
- **After installing windows you need to go to the boot setup in your system and disable `secure boot` and `RAID` in nvme configuration part and then run arch installer**

## 1. Network Connectivity

Before anything else, verify you're actually in UEFI mode:

```bash
test -d /sys/firmware/efi/efivars \
  && echo "UEFI mode detected" \
  || echo "ERROR: reboot the ISO in UEFI mode"
```

Do not continue with the installation if UEFI mode was not detected.

Set the console keyboard layout (if you need something other than US):

```bash
localectl list-keymaps
loadkeys us
```

```bash
ping google.com
```

If you get the error with the message of "Temporary failure in name resolution" just run

```bash
dhcpcd
```

Some helpful command in network testing :

```bash
ifconfig
wifi-menu -o wlp9s0
```

> **Note:** `wifi-menu` is no longer shipped on current Arch ISOs. If it's unavailable, use `iwctl` instead:

```bash
iwctl
```

Inside `iwctl`:

```text
device list
station wlan0 scan
station wlan0 get-networks
station wlan0 connect YOUR_SSID
exit
```

Replace `wlan0` and `YOUR_SSID` with your actual device and network name.

<br>
<br>

## 2. Set `timedatectl`

[more information](https://www.tecmint.com/set-time-timezone-and-synchronize-time-using-timedatectl-command/)

```bash
timedatectl set-ntp true
```

```bash
timedatectl set-timezone Asia/Tehran
```

Verify it took effect:

```bash
timedatectl status
```

<br>
<br>

## 3. Partition Hard drive

List the available partitions and disks: :

```bash
lsblk
```

To check the partition table, run:

```bash
fdisk -l
```

To partition disk:

```bash
cfdisk /dev/nvme0n[x]
```

To standard installation you need 4 partition :

- `boot` => `Size: [2G]` ==> `Type: [EFI SYSTEM]`
- `Root` => `Size: [100G]` ==> `Type: [linux file system]`
- `home` => `Size: [...]` ==> `Type: [linux file system]`
- `swap` => `Size: [more than half of ram size]` ==> `Type: [swap]`
  > **You can skip creating swap partition and create swap file later**

<br>
<br>

## 4. Make file system

- In dual boot _windows_ and _arch_ mode, windows create 4 partition. The first partition which is EFI SYSTEM is important in installing arch linux and don't format or change it at all.

```bash
mkfs.fat -F32 /dev/nvme0n1p[boot]
mkfs.ext4 /dev/nvme0n1p[root]
# mkfs.ext4 /dev/nvme0n1p[home]
```

```bash
# If there is a swap partition
mkswap /dev/nvme0n1p[swap]
swapon /dev/nvme0n1p[swap]
```

<br>
<br>

## 5. Mounting

We have created necessary partitions and formatted them. Now, we need to mount them in order to install Arch Linux base system.

```bash
# ROOT
mount /dev/nvme0n1p[root] /mnt

# HOME (if exist)
mkdir /mnt/home
mount /dev/nvme0n1p[home] /mnt/home

# BOOT
mount --mkdir /dev/nvme0n1p[boot] /mnt/boot/efi
```

**_For Dual windows+arch mode :_**

```bash
mount /dev/nvme0n1p[root] /mnt

mkdir -p /mnt/boot
mount /dev/nvme0n1p[arch dedicated EFI Boot] /mnt/boot
```

- temporarily mount Windows EFI :
```bash
mkdir -p /mnt/windows-efi
mount /dev/nvme0n1p1 /mnt/windows-efi
```

- Your resulting layout: 
```
/mnt
├── boot
│   └── (Arch EFI)
│
└── windows-efi
    └── (Windows EFI)
```
 

Check mounting points whether they were created successfully:

```bash
lsblk
```

### Set the fastest mirror list available for you :

```bash
sudo pacman -S reflector
```

```bash
# Make Backup of mirrorlist
cp /etc/pacman.d/mirrorlist /etc/pacman.d/mirrorlist.old
```

```bash
reflector -c 'United States, France' -a 12 -f 5 --protocol https --sort rate --save etc/pacman.d/mirrorlist
```

- The `-c` stands for country. If your country has a two word name, you have to put them through single quotes, as the United States is in our example above.
- The `-a` stands for the age of the servers. In our example, 12 denotes servers that have been updated in the last 12 hours.
- `--protocol https` retrieve https enabled mirrors
- The `--sort` portion is to sort the servers by speed.
- The `--save` will let you save this information under etc/pacman.d/mirrorlist.
- `-f` pick n fastest mirrors

<br>
<br>

## 6. Install Arch

```bash
pacstrap -K /mnt \
            base base-devel \
            linux linux-headers linux-firmware intel-ucode \
            networkmanager sudo git vim pciutils
```

- For an AMD CPU, replace `intel-ucode` with `amd-ucode`.
- `linux-headers` is not required by the normal kernel itself, but keeping the matching headers installed is useful when DKMS modules are added.

<br>
<br>

## 7. Generating fstab file

```bash
genfstab -U /mnt >> /mnt/etc/fstab
```

<br>
<br>

## 8. Arch Linux basic Configuration

- ### chroot (change root) to your system that is mounted to `/mnt`:

```bash
arch-chroot /mnt
```

All commands in the next sections run as `root` inside the chroot.

- ### Configure the system language:

Uncomment `en_US.UTF-8 UTF-8`, as well as other needed localisations.

```bash
 vim /etc/locale.gen
```

Then, generate the new locales :

```bash
locale-gen
```

Create `/etc/locale.conf` file:

```bash
vim /etc/locale.conf
```

And put this line inside it:

```bash
LANG=en_US.UTF-8
```

Save and close the file.

Also set Console keyboard with :

```bash
printf 'KEYMAP=us\n' > /etc/vconsole.conf
```

- ### System timezone

  List out the available timezones using command:

```bash
ln -sf /usr/share/zoneinfo/Asia/Tehran /etc/localtime
```

Set local time :

```bash
hwclock --systohc --utc
```

Enable network time synchronization for the installed system:

```bash
systemctl enable systemd-timesyncd.service
```

And check the time:

```bash
date
```

If the time is incorrect, go back and make sure you have set the timezone correctly.

- ### Set Password
  Set `root` user password with command:

```bash
passwd
```

- ### Network configuration
  A **hostname** is the computer's name. for example `archPC`
  Edit `/etc/hostname` file and add `archPC` to :

```bash
vim /etc/hostname # Enter a name like archPC
```

Save and close the file.

Then, edit `/etc/hosts` file and set the hostname as well.Be mindful that you need to set the same hostname in the both files.

```
127.0.0.1  localhost
::1        localhost
127.0.1.1  archPC.localdomain localhost # archpc :--> hostname
```

Then make Network connections persistent using commands:

```bash
sudo pacman -S networkmanager network-manager-applet networkmanager-openvpn strongswan networkmanager-strongswan

systemctl enable NetworkManager.service
systemctl enable systemd-resolved.service
```

Do not also enable `dhcpcd`, `netctl`, or `systemd-networkd` as competing managers.

- **DNS management** :

You can set dns management with **systemd-resolved** in **NetworkManager** :

```
NetworkManager → systemd-resolved → /etc/resolv.conf
```

Configure NetworkManager

```bash
mkdir -p /etc/NetworkManager/conf.d

cat > /etc/NetworkManager/conf.d/20-dns.conf <<'EOF'
[main]
dns=systemd-resolved
EOF
```

Then configure the resolver symlink :

```bash
ln -sfn ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
```

<br>
<br>

## 9. Grub installation

```
/dev/nvme0n1p[boot] --> mount to /boot
/dev/nvme0n1p1 (EFI-First Partition created by windows) --> mount to /boot/efi
```

Check if everything is mounted correctly : `lsblk`

### Install grub

To install the boot loader, run command below :

```bash
pacman -S grub efibootmgr dosfstools mtools intel-ucode
```

if you don't want to add other os to the grub, just mount boot partition and install grub as shown below (without installing nad enable `os-prober`).

### For Adding Other OS to the grub automatically (better):

- #### Add automatically with `os-prober` :
  `pacman -S os-prober` is utility if you have more than one OS on your machine. It will **automate** the process of adding other operating systems to grub menu for easy dual booting.
  **If your purpose is dual boot with `os-prober` , go to the `/etc/default/grub` and at the last line uncomment the :**
  `GRUB_DISABLE_OS_PROBER="false"` and mount boot partition to efi directory :
- First run :

```
grub-install --target=x86_64-efi --bootloader-id=GRUB --efi-directory=/boot/efi --recheck --removable
```
- In dual boot (windows+arch) installation procedure don't forget about enabling `os-probe` and use `--efi-directory=/boot` in above command.

- Then run command below to install grub.

```
grub-mkconfig -o /boot/grub/grub.cfg
```

You need change grub priority in BIOS setup to make it work properly.

- #### Add manually with customizing `/etc/grub.d/40_custom`:
  For adding windows [**_manually_**](https://wiki.archlinux.org/title/GRUB#Windows_installed_in_UEFI/GPT_mode) to the grub, go to the `/etc/grub.d/40_custom` and add this codes to the end of the file. at the end your file is like this:

```
#!/bin/sh
exec tail -n +3 $0
# This file provides an easy way to add custom menu entries. Simply type the
# menu entries you want to add after this comment. Be careful not to change
# the 'exec tail' line above.
if [ "${grub_platform}" == "efi" ]; then
  menuentry "Windows 11" {
    insmod part_gpt
    insmod fat
    insmod search_fs_uuid
    insmod chain
    # use:
    # after --set=root, add the EFI partition's UUID
    # this can be found with either:
    #
    # a. blkid
    # - or -
    # b. grub-probe --target=fs_uuid /boot/efi/EFI/VeraCrypt/DcsBoot.efi
    #
    search --fs-uuid --set=root $FS_UUID
    chainloader /EFI/Microsoft/Boot/bootmgfw.efi
  }
fi
```

- Important Change in file `40_custom`:
  you need to change `$FS_UUID` to the UUID of the the first partition created by windows which is EFI and has 100 Mb storage.
  for finding UUID, use :

```
blkid
```

and then find `UUID` of `/dev/nvme0n1p1` and replace with `$FS_UUID` in file `40_custom`.
the line will change to something like this :

```
search --fs-uuid --set=root 5EBD-11D6
```

After Changing file, you need to run :
`grub-install` and then `grub -o /boot/grub/grub.cfg` to install grub.
Now, For checking process you should see `windows 11` menuentry in `/boot/grub/grub.cfg` file.

##### To check what OS grub detected :

```bash
ls /boot/efi/EFI/
```

- _after installing arch linux completely you can use GUI app for customizing grub menu with `sudo pacman -S grub-customizer`_
- Install `ntfs-3g` for recognize NTFS partitions:

```bash
sudo pacman -S ntfs-3g
```

<br>
<br>

### 10. exit

```bash
exit
umount -R /mnt
reboot
```

<br>
<br>

## 11. Post installation

### Update your system

```bash
sudo pacman -Syu
```

### Enable NTP service to adjust time automatically

```bash
sudo pacman -Syu ntp
```

```bash
sudo systemctl enable ntpd.service
sudo systemctl start ntpd.service
```

```bash
timedatectl set-ntp true
```

- ##### Change time format to RTC (for dual boot users with windows) :

```bash
timedatectl set-local-rtc 1 --adjust-system-clock
```

### Creating Swap File instead of Swap partition

**_Note : hibernation work better with Swap partition_**
Alternatively, you can create a Linux Swap File after the installation. The modern Linux Kernel allows Swapping to a swap file instead of a swap partition. A swap file has an advantage over a swap partition that you can change the size of your swap any time easily by changing a swap file size.
Create a Swap file of 8 Gigabyte or whatever your RAM size is:

```bash
fallocate -l 8G /swapfile
```

Change its access rules, format and enable it:

```bash
chmod 600 /swapfile
mkswap /swapfile # format the file to swap.
swapon /swapfile # enable the swap
```

Also, add this Swap file to the `/etc/fstab`:

```bash
/swapfile none swap sw 0 0
```

And check if the Swap file is working:

```bash
free -m
```

#### Remove a Linux Swap File

In case you need to remove a Linux swap file for any reason, you need to follow these steps.
First, deactivate the swap.

```bash
sudo swapoff -v /swapfile
```

If you created the entry in the `/etc/fstab` file, remove it. To remind you, it is the line: `/swapfile swap swap defaults 0 0` entry.
Finally, delete the actual Linux Swap File.
`sudo rm /swapfile`

#### Adjust the Swappiness value

Swappiness is a property of the Linux Kernel to define how often the swap space will be used.
Normally, the default swappiness value is `60`. The smaller this value, the more of your RAM will be used.
To verify the swappiness value, run this command:

```bash
cat /proc/sys/vm/swappiness
```

If you want to modify the default value, you need to edit the file `/etc/sysctl.conf` .

```bash
sudo vim /etc/sysctl.conf
```

And add the following (10 is the most commonly recommended value):

```bash
vm.swappiness=10
```

<br>

### zram

zram, is a Linux kernel module for creating a compressed block device in RAM. The block device created with zram can then be used for swap or as a general-purpose RAM disk.
The two most common uses for zram are for the storage of temporary files (/tmp) and as a swap device.

To install:

```bash
sudo pacman -S zram-generator
```

To use zram, create `/etc/systemd/zram-generator.conf`:

```ini
[zram0]
zram-size = min(ram / 2, 8192)
compression-algorithm = zstd
swap-priority = 100
fs-type = swap
```
It will start automatically on every boot.
```bash 
sudo systemctl daemon-reload
sudo systemctl start systemd-zram-setup@zram0.service
```
Verify it with :

```bash
zramctl
swapon --show
```
Tune the kernel for zram (Recommended) : 

Create `/etc/sysctl.d/99-vm-zram-parameters.conf` :

```ini 
vm.swappiness = 180
vm.watermark_boost_factor = 0
vm.watermark_scale_factor = 125
vm.page-cluster = 0
```
Apply it with:

```bash 
sudo sysctl --system
```

The configured size is virtual compressed-swap capacity, not preallocated physical RAM.

<br>

### Configure Package manager

It is always a good idea to keep an updated mirrorlist.To do so ,go to Pacman Mirrorlist Generator page and select your nearest mirror:
https://www.archlinux.org/mirrorlist/
Then, copy the mirrorlist location and Paste the lines at the top of **`/etc/pacman.d/mirrorlist`** file.
Then, update the update the package repositories list with command:

```bash
pacman -Syy
```

- #### Add some color to the package manager:
  Uncomment `color` in `etc/pacman.conf` :

```bash
...
Color
...
```

### Create a normal user account

It is pretty bad idea to use the root user for normal computing tasks. So, let create a normal user

```bash
useradd -m -G wheel -s /bin/bash [username]
passwd [username]
```

First set EDITOR to your favorite

```bash
echo export EDITOR=vim >> ~/.bashrc
```

```bash
source ~/.bashrc
```

Next, add the new user '<username>' to the sudoers group to perform administrative tasks.
To do so, run:

```bash
visudo
```

Find and uncomment the following line:

```bash
%wheel ALL=(ALL:ALL) ALL
```

This means the new users that are belongs to Wheel group can perform administrative tasks using sudo command. Remember we have added the new user '<username>' to the Wheel group while we create him.

<br>
<br>

## 12. Install Wayland compositor and Hyprland

### Install Wayland and Hyprland

```bash
sudo pacman -S \
  hyprland \
  xorg-xwayland \
  qt5-wayland qt6-wayland \
  polkit hyprpolkitagent \
  gnome-keyring libsecret
```

> **Note:** `xorg-xwayland` provides compatibility for X11 applications under Wayland.

Also install the XDG Desktop Portal and Qt Wayland support for proper desktop integration:

```bash
sudo pacman -S xdg-desktop-portal xdg-desktop-portal-hyprland xdg-desktop-portal-gtk
```

Wayland compositors require a seat manager to start. If you do not install, Hyprland will fail to start :

```bash
sudo pacman -S polkit hyprpolkitagent
```

There are tools needed after reboot in hyprland :

```bash
sudo pacman -S hyprland kitty firefox rofi waybar wl-clipboard
```

Install the Hyprland ecosystem tools (optional but recommended):

```bash
pacman -S hyprpaper hypridle hyprlock hyprpicker hyprsunset
```

<br>
<br>

### Install A Display Manager

There are different display managers you can find them in arch document about [display manager](https://wiki.archlinux.org/title/Display_manager)

- #### gdm

It's the GNOME Display Manager, can be installed with :

```bash
sudo pacman -S gdm
```

To start and enable gdm :

```bash
systemctl enable gdm
```

To enable automatic login with GDM, add the following to `/etc/gdm/custom.conf` (replace username with your own):

```
[daemon]
AutomaticLogin=username
AutomaticLoginEnable=True
```

- #### ly
  ly is a minimal display manager that works well with Wayland and Hyprland.

```bash
pacman -S ly
```

To Start and Enable ly :

```bash
systemctl enable ly@tty2.service
```

To enable autologin, edit the autologin file in :

```bash
vim /etc/ly/config.ini
```

Add the following:

```conf
auto_login_session = Hyprland	// With capital H
auto_login_user = <username>
```

> Replace `username` with your actual username.

<br>

## Insall Hardwares

Uncomment `[multilib]` and its Include line in `/etc/pacman.conf`, then run `sudo pacman -Syu`. This is needed for Steam, Wine and other 32-bit software.

### Firmware and microcode

- `intel-ucode` : CPU microcode updates, loaded at early boot. Fixes CPU bugs and stability issues.
- `linux-firmware` : Firmware blobs for GPUs, Wi-Fi, Bluetooth and more. Includes the NVIDIA firmware split package.
- `sof-firmware` : Sound Open Firmware for the Intel audio DSP.

```bash
sudo pacman -S --needed intel-ucode linux-firmware sof-firmware
```

### Install audio drivers

PipeWire is the modern audio server standard for Wayland. It replaces PulseAudio and provides better Bluetooth and screen-sharing support.

```bash
sudo pacman -S --needed pipewire pipewire-alsa pipewire-pulse pipewire-jack pipewire-audio \
  wireplumber gst-plugin-pipewire libpulse alsa-utils alsa-ucm-conf sof-firmware \
  pavucontrol helvum \
```

Enable and start the PipeWire and wireplumber services:

```bash
systemctl --user enable --now pipewire.socket
systemctl --user enable --now pipewire-pulse.socket
systemctl --user enable --now wireplumber.service
```

> **Note:** `pavucontrol` works with PipeWire via the PulseAudio compatibility layer. `helvum` is a native PipeWire patchbay GUI.

<br>

### Install graphics card

First identify the hardware:

```bash
lspci -nnk | grep -A4 -E 'VGA compatible controller|3D controller|Display controller'
```

**if you don't have dedicated graphics card** : On Wayland, `mesa` provides everything needed out of the box. No additional X11 video driver is required.

- **AMD graphics :**

For AMD instead of Intel:

```bash
pacman -S mesa vulkan-radeon libva-mesa-driver libva-utils vulkan-tools mesa-utils
```

- **Intel graphics :**

For a modern Intel GPU:

```bash
pacman -S mesa vulkan-intel intel-media-driver libva-utils vulkan-tools mesa-utils
```

The normal kernel driver may be `i915` or, on supported newer hardware, `xe`. Do not force one without a hardware-specific reason.

- **NVIDIA graphics :**

```bash
pacman -S \
  nvidia-open nvidia-utils nvidia-settings egl-wayland \
  mesa-utils vulkan-tools libva-utils libva-nvidia-driver
```

```bash
pacman -S cuda cudnn
```

If using a custom kernel or several kernels, use DKMS instead:

```bash
pacman -S \
  nvidia-open-dkms nvidia-utils egl-wayland \
  mesa-utils vulkan-tools libva-utils libva-nvidia-driver
```

For Steam, Wine, and other 32-bit applications, enable `[multilib]` in `/etc/pacman.conf`, run `pacman -Syu`, and install the matching 32-bit userspace packages:

```bash
pacman -S lib32-mesa lib32-vulkan-intel lib32-nvidia-utils
```

Adjust that list to the GPUs actually installed.

- **Hybrid Intel + NVIDIA :**

On a hybrid machine, both GPUs stay available and the compositor renders on one of them.

First uncomment 32 bit packages in `/etc/pacman.conf` :

Install both drivers :

```bash
sudo pacman -S --needed \
  nvidia-open-dkms nvidia-utils  \
  linux-firmware-nvidia egl-gbm egl-wayland egl-wayland2 egl-x11 \
  mesa libdrm \
  vulkan-icd-loader vulkan-intel vulkan-mesa-implicit-layers \
  vulkan-tools intel-media-driver libva libva-nvidia-driver \
  lib32-nvidia-utils lib32-mesa lib32-libdrm
```

Create two small files.

- `/etc/modprobe.d/nvidia.conf` :

```
options nvidia_drm modeset=1
```

- `/etc/mkinitcpio.conf.d/nvidia.conf` :

```
MODULES+=(nvidia nvidia_modeset nvidia_uvm nvidia_drm)
```

Then rebuild the initramfs:
`sudo mkinitcpio -P`

Why:

- `modeset=1` turns on kernel mode setting for NVIDIA. Wayland compositors require it. Recent drivers may already default to it, but Omarchy sets it explicitly, which is harmless.
- Loading the four modules in the initramfs brings the display up early, which avoids flicker and missing-display problems at boot. Removes it only on NVIDIA only machines, and keeps it on machines with an Intel iGPU.

also make sure sets this env variables :

| Variable                               | What it does                                                                                                                    |
| -------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------- |
| `LIBVA_DRIVER_NAME=nvidia`             | Makes video decode use the NVIDIA GPU.                                                                                          |
| `__GLX_VENDOR_LIBRARY_NAME=nvidia`     | X11/GLX apps in Xwayland use NVIDIA's GLX.                                                                                      |
| `ELECTRON_OZONE_PLATFORM_HINT=wayland` | Electron apps (Obsidian, Telegram and others) run natively on Wayland, so text is sharp and scaled correctly instead of blurry. |
| `OZONE_PLATFORM=wayland`               | Same for Chromium-based browsers.                                                                                               |
| `MOZ_ENABLE_WAYLAND=1`                 | Firefox-based browsers run natively on Wayland.                                                                                 |
| `QT_QPA_PLATFORM=wayland;xcb`          | Qt apps prefer Wayland and fall back to X11.                                                                                    |
| `QT_QPA_PLATFORMTHEME=gtk3`            | Qt apps follow your GTK theme and fonts.                                                                                        |
| `GDK_BACKEND=wayland,x11,*`            | GTK apps prefer Wayland, then X11.                                                                                              |
| `XCURSOR_SIZE, HYPRCURSOR_SIZE`        | Consistent cursor size (24).                                                                                                    |

- Enable the NVIDIA suspend/resume services with :

`sudo systemctl enable nvidia-suspend.service nvidia-resume.service nvidia-hibernate.service`

### Customize Hyprland

Hyprland uses a Lua-based configuration since v0.55. The config file is located at `~/.config/hypr/hyprland.lua`. If no config exists, Hyprland auto-generates one on first launch.

A minimal starter `~/.config/hypr/hyprland.lua` looks like this:

```lua
-- Monitor configuration
hl.monitor({ output = "eDP-1", mode = "preferred", position = "0x0", scale = "1" })

-- Input settings
hl.input({
	kb_layout = "us",
	touchpad = { natural_scroll = true },
})

-- General appearance
hl.config({
	general = {
		gaps_in = 5,
		gaps_out = 20,
		border_size = 2,
	},
	decoration = {
		rounding = 10,
	},
})

-- Autostart applications
hl.on("hyprland.start", function()
	hl.exec_cmd("waybar")
	hl.exec_cmd("hyprpaper")
	hl.exec_cmd("/usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1")
end)

-- Keybindings
hl.bind("SUPER + RETURN", hl.dsp.exec_cmd("kitty"))
hl.bind("SUPER + Q", hl.dsp.window.close())
hl.bind("SUPER + M", hl.dsp.exit())
hl.bind("SUPER + R", hl.dsp.exec_cmd("wofi --show drun"))
hl.bind("SUPER + L", hl.dsp.exec_cmd("hyprlock"))

-- Mouse bindings
hl.bind("SUPER + mouse:272", hl.dsp.window.drag())
hl.bind("SUPER + mouse:273", hl.dsp.window.resize())
```

> **Note:** The old `hyprland.conf` format still works for backward compatibility, but new features are Lua-only and `.conf` support will be removed in a future release.

#### Enable Dark theme for GTK

```bash
gsettings set org.gnome.desktop.interface color-scheme prefer-dark
```

<br>

### Enable weekly SSD TRIM

An SSD can’t overwrite data in place. It has to erase a whole block before writing to it again. When you delete a file, your filesystem (ext4) just marks that space as free, and the SSD never finds out. It still thinks those blocks hold valid data.
TRIM is a message from the OS to the drive saying “these blocks are no longer in use.” The drive can then erase them in the background, ahead of time, instead of in the middle of a write.

```bash
sudo pacman -S nvme-cli
sudo nvme smart-log /dev/nvme0
```

🔧 Enable it and test it

```bash
lsblk --discard                      # non-zero DISC-GRAN/DISC-MAX = TRIM supported
sudo systemctl enable --now fstrim.timer
sudo fstrim -av                      # optional: run one pass now
systemctl list-timers fstrim.timer   # confirm the weekly schedule
```

<br>

### Install Bluetooth

```bash
sudo pacman -S bluez bluez-utils blueman
sudo systemctl start bluetooth.service
sudo systemctl enable bluetooth.service
```

Install `blueman` only if you want its GUI.

- **Setting up auto connection :**
  With PipeWire/WirePlumber, Bluetooth audio devices are usually handled automatically. Make sure that your bluetooth audio device is trusted, otherwise repeated pairing will fail.

<br>

### Install printer(for brother mfc-7360)

```bash
sudo pacman -S cups
sudo systemctl enable cups.service
sudo systemctl start cups.service
sudo pacman -S system-config-printer
yay -S brother-mfc7360n
yay -S brscan4
```

<br>

### Firewall

For a workstation firewall:

```bash
sudo pacman -S ufw
sudo ufw default deny incoming
sudo ufw default allow outgoing
```

Do not run `ufw enable` from the chroot: it shares the live ISO's network namespace and could interrupt a remote installation. Activate it after a successful local boot.

<br>

### Install codec and plugins :

```bash
sudo pacman -S wavpack libdv libmad gst-libav libdvdnav fuse-exfat libvorbis faac libdvdcss lame libmpeg2 libtheora libxv libdvdread exfat-utils a52dec faad2 flac jasper gstreamer x264 x265
```

<br>

### Enable Hibernate

- Edit `/etc/default/grub` and add `resume` as well as `resume_offset`<--(for swap file) kernel parameters :

```bash
sudo blkid # copy UUID of swap partition. or if your swap file located on root use UUID of root partition
```

```
GRUB_CMDLINE_LINUX_DEFAULT="
...
resume=UUID=75972c96-f909-4419-aba4-80c1b74bd605
resume_offset=1492992 # Just for swap file
...
"
```

> `resume_offset` is the offset of the swapfile from the partition start. The offset is the first entry in the `physical_offset` column of the output of `filefrag -v /swapfile`

- Update grub: `grub-mkconfig -o /boot/grub/grub.cfg`
- Add the `resume` module hook to `/etc/mkinitcpio.conf`:

```
HOOKS="base udev resume autodetect ...
```

- Rebuild the initramfs `mkinitcpio -p linux`
- Check everything works: `systemctl hibernate`

<br>

### Install Touchpad drivers

On Wayland, compositors use `libinput` directly. X11 input drivers are not needed.

```bash
sudo pacman -S libinput
```

<br>

### Install Usefull packages

```bash
sudo pacman -S openssh unrar unzip tar xarchiver htop git wget
systemctl enable sshd.service
```

<br>

### Connecting Android phone

```bash
sudo pacman -S mtpfs gvfs-mtp gvfs-gphoto2
yay -S jmtpfs
```

<br>

### Appearance packages

```bash
sudo pacman -S --needed gnome-themes-extra
```

```bash
yay -S yaru-icon-theme yaru-gtk-theme
```

And sets these gsettings values :

```bash
# UI and monospace fonts for GTK apps.
gsettings set org.gnome.desktop.interface font-name 'Adwaita Sans 11'
gsettings set org.gnome.desktop.interface document-font-name 'Adwaita Sans 12'
gsettings set org.gnome.desktop.interface monospace-font-name 'Adwaita Mono 11'

# Clean text without color fringes, ideal on high-DPI panels.
gsettings set org.gnome.desktop.interface font-antialiasing 'grayscale'

# Keeps glyph shapes natural.
gsettings set org.gnome.desktop.interface font-hinting 'slight'

# Make UI text larger or smaller. This is a personal choice tuned for your monitor, so start at 1.0 and adjust.
gsettings set org.gnome.desktop.interface text-scaling-factor 1

# Dark mode for GTK 3 and GTK 4 apps.
gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'

# Set Theme, Icon and Cursor size
gsettings set org.gnome.desktop.interface gtk-theme 'Adwaita-dark'
gsettings set org.gnome.desktop.interface icon-theme 'Yaru-purple'
gsettings set org.gnome.desktop.interface cursor-size 24
```

<br>
<br>

## 13. Usable snippets

### Bunch of useful utilities:

```bash
sudo pacman -S dbus # Message bus used by many applications
sudo pacman -S intel-ucode # Microcode update files for Intel CPUs
sudo pacman -S fuse2 # Interface for programs to export a filesystem to the Linux kernel
sudo pacman -S lshw # Provides detailed information on the hardware of the machine
sudo pacman -S powertop # A tool to diagnose issues with power consumption and power management
sudo pacman -S inxi # Full featured CLI system information tool
sudo pacman -S acpi # Client for battery, power, and thermal readings
sudo pacman -S base-devel # Basic tools to build Arch Linux packages
sudo pacman -S git # Distributed version control system
sudo pacman -S zip # Compressor/archiver for creating and modifying zipfiles
sudo pacman -S unzip # For extracting and viewing files in .zip archives
sudo pacman -S htop # Interactive CLI process viewer
sudo pacman -S tree # A directory listing program
sudo pacman -S dialog # A tool to display dialog boxes from shell scripts
sudo pacman -S reflector # Script to retrieve and filter the latest Pacman mirror list
sudo pacman -S bash-completion # Programmable completion for the bash shell
sudo pacman -S iw # CLI configuration utility for wireless devices
sudo pacman -S wpa_supplicant # A utility providing key negotiation for WPA wireless networks
sudo pacman -S tcpdump # Powerful command-line packet analyzer
sudo pacman -S mtr # Combines the functionality of traceroute and ping into one tool
sudo pacman -S net-tools # Configuration tools for Linux networking
sudo pacman -S conntrack-tools # Userspace tools to interact with the Netfilter tracking system
sudo pacman -S ethtool # Utility for controlling network drivers and hardware
sudo pacman -S wget # Network utility to retrieve files from the Web
sudo pacman -S rsync # File copying tool for remote and local files
sudo pacman -S socat # Multipurpose socket relay
sudo pacman -S openbsd-netcat # Netcat program. OpenBSD variant.
sudo pacman -S axel # Light command line download accelerator
sudo pacman -S bind # DNS server, but I install it because of dig utility
```

<br>

### Mount NTFS partition

- Use `lsblk -f` to find UUID of your partition .
- Then in `/etc/fstab` add :

```
UUID=YOUR-UUID /mnt/[name] ntfs3 uid=1000,gid=1000,force 0 0
```

<br>

### Install fonts

```bash
sudo pacman -S --needed ttf-liberation noto-fonts noto-fonts-cjk noto-fonts-emoji \
  ttf-jetbrains-mono-nerd adwaita-fonts woff2-font-awesome
```

#### Add the fontconfig rules

Create `~/.config/fontconfig/conf.d/50-font.conf` :

```
<?xml version='1.0'?>
<!DOCTYPE fontconfig SYSTEM 'fonts.dtd'>
<fontconfig>
  <match target='pattern'>
    <test name='family' qual='any'><string>sans-serif</string></test>
    <edit name='family' mode='assign' binding='strong'><string>Liberation Sans</string></edit>
  </match>
  <match target='pattern'>
    <test name='family' qual='any'><string>serif</string></test>
    <edit name='family' mode='assign' binding='strong'><string>Liberation Serif</string></edit>
  </match>
  <match target='pattern'>
    <test name='family' qual='any'><string>monospace</string></test>
    <edit name='family' mode='assign' binding='strong'><string>JetBrainsMono Nerd Font</string></edit>
  </match>

  <match target='pattern'>
    <test name='lang' compare='contains'><string>ar</string></test>
    <edit name='family' mode='prepend' binding='strong'><string>Noto Naskh Arabic</string></edit>
  </match>
  <match target='pattern'>
    <test name='lang' compare='contains'><string>ur</string></test>
    <edit name='family' mode='append' binding='strong'><string>Noto Nastaliq Urdu</string></edit>
  </match>
  <match target='pattern'>
    <edit name='family' mode='append' binding='strong'><string>Noto Naskh Arabic</string></edit>
  </match>

  <alias><family>system-ui</family><prefer><family>Liberation Sans</family></prefer></alias>
  <alias><family>ui-monospace</family><default><family>monospace</family></default></alias>
  <alias><family>-apple-system</family><prefer><family>Liberation Sans</family></prefer></alias>
  <alias><family>BlinkMacSystemFont</family><prefer><family>Liberation Sans</family></prefer></alias>
  <alias><family>Liberation Sans</family><accept><family>JetBrainsMono Nerd Font</family><family>Noto Color Emoji</family></accept></alias>
  <alias><family>sans-serif</family><accept><family>JetBrainsMono Nerd Font</family><family>Noto Color Emoji</family></accept></alias>
  <alias><family>serif</family><accept><family>Noto Color Emoji</family></accept></alias>
  <alias><family>monospace</family><accept><family>Noto Color Emoji</family></accept></alias>
</fontconfig>
```

Refresh and verify :

```
fc-cache -f
fc-match sans-serif; fc-match serif; fc-match monospace; fc-match emoji
```

#### Custom fonts

- Copy your fonts directories in `/usr/share/fonts`.
- Copy fonts in `~/.fonts` directory and then run:

```bash
fc-cache -fv
```

- List all fonts installed :

```bash
fc-list
```

<br>

### Handle passwords using `pass`

- Install packages :

```bash
sudo pacman -S pass pass-otp zbar
```

#### For initializing keys and pass (first time)

```bash
gpg --full-gen-key
# 1) RSA
# 2) 4096 bits
# 3) 0 -> to not expire
```

- Verify your setup with check that GPG lists :

```bash
gpg --list-keys
```

- Initialize pass

```bash
pass init <YOURKEYID:is_usually_the_last_8–16_chars_of_your_GPG_key>
# pass has built-in git support. Initialize:
# pass git init
# Then you can version and sync passwords:
# pass git add -A
# pass git commit -m "Added Gmail"
# pass git push
```

#### Usage

- Pass stores entries in `~/.password-store/`
- They are GPG-encrypted .gpg files, structured like directories.
- Insert a new password :

```bash
pass insert email/gmail
```

- View passwords :

```bash
pass email/gmail
# Copy password to clipboard for 45s:
pass -c email/gmail
```

- Edit & remove :

```bash
pass edit email/gmail
pass rm email/gmail
```

- Generate passwords :

```bash
# Generate password with 16 char length with symbols:
pass generate amazon 16 -s
```

- Search entries:

```bash
pass find gmail
```

- Show pass tree :

```bash
pass
```

- A menu for quickly get pass :

```bash
passmenu
```

- **pass otp :**
  - To add an otp, first you need URI. you can get it from QR-Code :

  ```bash
  zbarimg -q qrcode.png
  ```

  - Then you can add it to pass otp :

  ```bash
  pass otp add myGmailOtp
  ```

  - To see and check the otp URI :

  ```bash
  pass myGmailOtp
  ```

  - To get otp code :

  ```bash
  pass otp myGmailOtp
  ```

#### To export keys and pass :

- 1. Password store directory :

```bash
~/.password-store/
# Copy your password store
# tar czf pass-backup.tar.gz ~/.password-store
```

- 2. Export your GPG keys :

```bash
gpg --output public.gpg --armor --export <gpg_key_email_address_or_id>
gpg --output private.gpg --armor --export-secret-key <gpg_key_email_address_or_id>
```

#### To import keys and pass :

- Import your GPG keys:

```bash
gpg --import my-public.key
gpg --import my-private.key
```

- Then set trust:

```bash
# gpg --list-keys
gpg --edit-key YOURKEYID
trust
# 5 = ultimate trust (safe if it's your own key).
# 4 = full trust.
save
```

- Restore your password store:

```bash
tar xzf pass-backup.tar.gz -C ~
```

- Initialize pass with your key:

```bash
pass init YOURKEYID
```

<br>

### Create a clean GPT partition

- First, identify your USB device:

```bash
lsblk
```

- Remove all partition tables and signatures :

```bash
sudo wipefs -a /dev/sdb
sudo sgdisk --zap-all /dev/sdb
sudo dd if=/dev/zero of=/dev/sdb bs=1M count=100 status=progress
```

- If `sgdisk` is not installed:

```bash
sudo pacman -S gptfdisk
```

- Create a new GPT partition table :

```bash
sudo parted /dev/sdb -- mklabel gpt
```

- Create one partition occupying the whole drive :

```bash
sudo parted -a optimal /dev/sdb -- mkpart primary 0% 100%
```

- For **NTFS** partition :

  ```bash
  sudo pacman -S ntfsprogs
  ```

  - Format the partition :

  ```bash
  mkfs.ntfs -f /dev/sdb1
  ```

- For **exFAT** partition :

  ```bash
  sudo pacman -S exfatprogs
  ```

  - Format the partition :

  ```bash
  sudo mkfs.exfat -n USB /dev/sdb1
  ```

---

## Arch Linux in WSL

### 1. Install Arch Linux

First, update WSL from Windows:

```powershell
wsl.exe --update
```

Then install Arch Linux:

```powershell
wsl --install archlinux
```

Start Arch Linux:

```powershell
wsl -d archlinux
```

---

### 2. Set Arch Linux as the Default WSL Distribution

From a Windows shell:

```powershell
wsl --set-default Arch
```

You can verify the installed distributions with:

```powershell
wsl --list --verbose
```

---

### 3. Initialize Pacman

Inside Arch Linux, initialize and populate the Pacman keyring:

```bash
sudo pacman-key --init
sudo pacman-key --populate
```

Update the Arch Linux keyring:

```bash
sudo pacman -Sy archlinux-keyring
```

Then update the system:

```bash
sudo pacman -Syyu --noconfirm
```

---

### 4. Create a User

Install `sudo`:

```bash
pacman -S sudo
```

Create the `sudo` group:

```bash
groupadd sudo
```

Enable sudo access for the `wheel` group:

```bash
sed -i '/^#.*%wheel ALL=(ALL:ALL) ALL/s/^#//' /etc/sudoers
```

Create your user:

```bash
useradd -m -G wheel,sudo -s /bin/bash <username>
passwd <username>
```

Switch to the new user:

```bash
su - <username>
```

> Replace `<username>` with the username you want to use.

---

### 5. Set the Default WSL User

From a Windows shell, set your newly created user as the default WSL user:

```powershell
wsl --manage archlinux --set-default-user <username>
```

---

### 6. Install the Dotfiles

Install the required base packages:

```bash
sudo pacman -S git --noconfirm --needed
```

Clone the repository:

```bash
git clone https://github.com/smzm/dot-files.git
cd dot-files
```

Run the installer:

```bash
./install.sh
```

The installer will let you select the sections and packages you want to install. (6, 7, 8)

---

### Windows Terminal

If you are using windows terminal, you can optionally configure it to match the setup.

```json
"schemes": [
		{
			"name": "xcad",
			"background": "#070707",
			"black": "#121212",
			"blue": "#2B4FFF",
			"brightBlack": "#666666",
			"brightBlue": "#5C78FF",
			"brightCyan": "#5AC8FF",
			"brightGreen": "#905AFF",
			"brightPurple": "#5EA2FF",
			"brightRed": "#BA5AFF",
			"brightWhite": "#FFFFFF",
			"brightYellow": "#685AFF",
			"cursorColor": "#FFFFFF",
			"cyan": "#28B9FF",
			"foreground": "#F1F1F1",
			"green": "#D335FF",
			"purple": "#2883FF",
			"red": "#A52AFF",
			"selectionBackground": "#FFFFFF",
			"white": "#F1F1F1",
			"yellow": "#3D2AFF"
		}

	],
```

```json
"profiles": {
	// ...
    	"defaults": {
			"colorScheme": "xcad",
			"bellStyle": "none",
			"font": {
				"cellHeight": "2",
				"face": "CaskaydiaCove Nerd Font",
				"size": 12,
				"weight": "light",
				"features": {
					"calt": 1,
					"liga": 1,
					"zero": 1,
					"ss03": 1,
					"ss04": 1,
					"ss05": 1,
					"ss19": 1,
					"ss20": 1,
					"kern": 1,
					"dlig": 1,
					"tnum": 1,
					"pnum": 1,
					"case": 1,
					"salt": 1
				}
			},
			"historySize": 12000,
			"intenseTextStyle": "all",
			"opacity": 100,
			"padding": "10",
			"scrollbarState": "hidden",
			"useAcrylic": true
		},
	// ...
}
```
