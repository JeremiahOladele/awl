# Try awl in a virtual machine (on Windows)

A virtual machine is a pretend computer in a window. awl runs inside it, and **nothing on your Windows system changes**. These steps use VirtualBox, which is free.

You need about 35 GB of free space and 8 GB of RAM or more.

**1. Get the two downloads**

- VirtualBox: open [virtualbox.org/wiki/Downloads](https://www.virtualbox.org/wiki/Downloads), click **Windows hosts**, and install it with the usual choices.
- awl: download `awl-2027.01.01-x86_64.iso` from [the release page](https://github.com/JeremiahOladele/awl/releases/tag/v0.1.0-beta.3) (2 GB, under **Assets**). Don't open or unzip it.

**2. Make the virtual machine**

In VirtualBox, click **New** and fill in:

| Setting | Choose |
| --- | --- |
| Name | awl |
| ISO Image | the awl file you downloaded |
| OS, distribution and version | **Linux**, Arch Linux, Arch Linux (64-bit) |
| Unattended installation | off (untick it if it's ticked) |
| Base Memory | 4096 MB |
| Processors | 2, or 4 if your PC has 8 or more |
| Use EFI | off |
| Disk Size | 30 GB |

It asks what goes *inside* the virtual machine, so it's Linux even though your PC runs Windows. Then click **Finish**.

**3. Change the graphics (don't skip this)**

VirtualBox picks different graphics by itself, and awl's desktop may not start with them.

With the virtual machine shut down, click it, then **Settings › Display**:

- Graphics Controller: **VBoxVGA**
- Video Memory: 128 MB
- Enable 3D Acceleration: **off**

If you can't see one of these, click **Expert** at the top of the settings window. VirtualBox may warn that VBoxVGA isn't the recommended choice; that's fine. Click **OK**, then open the settings again to check that VBoxVGA is still chosen.

**4. Start it**

1. Click **Start**. In the menu that appears, press Enter on the first choice, **awl live and install**.
2. **Wait up to 5 minutes.** You'll see text, then a black screen or a plain wallpaper. That's normal. It's ready when awl's welcome tour appears.
3. You can now try awl. Nothing you do is kept until you install it.

**5. Install it, to keep it**

1. Open the start menu and choose **Install awl**. Follow the steps.
2. At the disk step, **Erase disk** is safe here: it only erases the virtual machine's own 30 GB, not your Windows drive.
3. When it's done, shut the virtual machine down.
4. In VirtualBox, open **Settings › Storage**, click the awl disc, and use the small disc icon on the right to choose **Remove Disk from Virtual Drive**. Otherwise the installer starts again.
5. Click **Start**, and sign in with the name and password you made.

**If something's wrong**

- **It says "awl login:" and wants a password.** There isn't one, so don't try to guess it. awl signs in by itself; this text means its desktop couldn't start, most likely because of the graphics setting. Close the window, choose **Power off the machine**, do step 3 again, then click **Start**.
- **It's slow.** Expected: a virtual machine draws everything without your graphics card. Games and heavy effects won't show what awl is like on a real PC.
- **The window is small.** Press the right Ctrl key and C together (Scaled Mode), then make the window bigger. The same keys turn it off.
- **"VT-x is not available" or "AMD-V is disabled".** Virtualization is switched off on your PC. Microsoft shows [how to turn it on](https://support.microsoft.com/en-gb/windows/enable-virtualization-on-windows-c5578302-6e43-4b4b-a449-8ced115f58e1).
- **VirtualBox asks for Microsoft Visual C++.** Install the X64 one from [Microsoft's page](https://learn.microsoft.com/cpp/windows/latest-supported-vc-redist), then run VirtualBox's installer again.
- **Still black, or still "awl login:", with VBoxVGA.** Power it off, set the Graphics Controller to **VMSVGA** with 3D Acceleration **on**, and try again. If that fails too, please report it.
- **Using VMware?** Hyprland, which awl is built on, has a known problem there that can leave the screen black. Use VirtualBox.

awl was tested in a virtual machine with this kind of graphics, but not in VirtualBox on Windows yet, so please say how it goes.

## On Linux

QEMU works well, with your graphics card. With `qemu-desktop` and `edk2-ovmf` installed, put the awl image in
`distro/out` of a copy of this repository and run `distro/try.sh`.
