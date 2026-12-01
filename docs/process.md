# Making a firmware release

The cycle every release since 26.11.17 has been through. Each step catches something the others
can't, so none of them is optional. Hardware steps assume the OpenFrame 1 test unit booted from an
openframe-linux stick, reachable over SSH (`tools/of.sh`), with a smart plug for power.

## The rules

- **If a change might stop a unit booting, say so before it is written to any chip, and wait for
  the owner's OK.** That goes for a test unit as much as a user's, for a test write or a
  hand-written block as much as a release, and for any chip state whose boot is in doubt: a
  firmware change, a part-written state, or the OS losing something the firmware gave it (direct
  boot from the internal memory needs our MMC fix, so stock-like firmware hangs there). Answer
  questions about what the firmware does with the emulator first (step 3: its own code, run under
  Unicorn); hardware confirms an answer, last, with the rescue (a spare chip, someone free to swap
  it) agreed beforehand. On 2026-11-16 two test units needed their chips swapped because this
  wasn't done: one put on stock-like firmware with a direct MMC boot, one given a part-written FFS
  header to see whether the firmware would cope. It didn't: **a part-written FFS header stops the
  firmware booting**, so writing a header last is not enough by itself.
- **Never write NVRAM (block 0) or the boot block (blocks 14-15) with a flash.** Releases change
  blocks 9-11 only (signposts in 9 and 10, our files in 11), and only
  in an order where a power cut at any point leaves a chip that boots: from 26.11.31 the
  block-11 layout and `tools/fwplan.py`'s plans ([flash-order.md](flash-order.md), checked with
  `tools/emu_fvwalk.py`). The old layout's order (26.11.29/30's flash scripts) does not meet it:
  its erase and its marker header can each be cut into a chip that won't start. `tools/repair-block0.sh` exists for one emergency and needs a known-good image.
- **Never create an NVRAM variable under a vendor GUID the store doesn't already have.** AMI's
  NVRAM code half-writes the store when it adds a GUID (see [nvram.md](nvram.md)). Our variables
  use AMI's own `EC87D643-…` GUID.
- **One change per release**, and one release per flash, unless each change has first been tested
  on its own as a development build (26.11.27's five USB fixes, 26.11.28's two MMC changes).
  26.11.1 changed three things at once, didn't boot, and took a chip swap ([chip-swap.md](chip-swap.md)) to find which
  ([history.md](history.md)).
- **After any boot in which our apps wrote NVRAM, reboot before flashing.** `BlwMac.efi` locks
  flash blocks 1-15 down before it writes, and lock-down only clears at reset; a flash then fails
  with `fwhub_unlock error … lock=0x03` (harmlessly: nothing is written). Since 2026-11-13
  `BlwMac.efi` resets the unit itself straight after a verified store, so this only arises with a
  test app (BlwLanMacDel.efi) or an older BlwMac.efi.
- **Shut down cleanly before cutting power** (ext4 root, FAT `/boot`): `sync`, `systemctl
  poweroff`, wait until the unit stops answering ping and then ten seconds more, then switch off.

## 1. Set up

```
python3 -m venv venv && venv/bin/pip install -r tools/requirements.txt
```
Plus `nasm`. Run tools as `venv/bin/python -I tools/<tool>.py`.

## 2. Make the change

- Firmware behaviour: `driver/ucode_late.asm` (BlwPlatformDxe) and its includes.
- SMBIOS tables: `smbios_blobs()` in `tools/build_ucode_driver.py`. Anything per-unit is a
  fixed-size placeholder there that the driver fills in at boot, so the table length never changes.
- The NVRAM app: `driver/blwmac.asm` (BlwMac.efi, shipped by openframe-linux).

Use only documented hardware interfaces, and say in a comment where each one is documented.

## 3. Emulate, then try to break it

```
venv/bin/python -I tools/build_ucode_driver.py <base> /tmp/t.bin --microcode third_party/intel-ucode/06-1c-02 \
    --bios-version X --bios-date MM/DD/YYYY --pe /tmp/dxe.efi --app /tmp/app.efi
venv/bin/python -I tools/emu_platform.py /tmp/dxe.efi /tmp/app.efi       # BlwPlatformDxe
venv/bin/python -I tools/build_blwmac_app.py /tmp/BlwMac.efi
venv/bin/python -I tools/emu_blwmac.py /tmp/BlwMac.efi                   # BlwMac.efi
venv/bin/python -I tools/emu_mmcinit.py releases/of1-blw-<prev>.bin driver/mmcinit_sig.inc  # SdHost's wait
venv/bin/python -I tools/emu_mmcfix.py <firmware.bin> <BlwMmcFix.efi> <MmcTest.efi>     # BlwMmcFix.efi (and on every release's wrappers)
venv/bin/python -I tools/emu_mmcfix.py --mutate tools/mutations/mmcfix.py <firmware.bin> <MmcTest.efi>
venv/bin/python -I tools/emu_splash.py of1_efi_o2.img of2_efi_cisco.img of2_openpeak.img \
    of1_efi_openpeak_verizon.img of1_efi_telstra.img [more images]   # the splash, on real display drivers of every build
venv/bin/python -I tools/emu_countdown.py of1_efi_o2.img of2_efi_cisco.img [more images] # the countdown, on real shells
venv/bin/python -I tools/emu_usbfirst.py --of2-shell of2_efi_cisco.img                   # USB-first, on both shell builds
venv/bin/python -I tools/emu_fvwalk.py of1_efi_o2.img of2_efi_cisco.img [more OF2 images]   # write orders vs the firmware's own file walkers
```

`emu_splash.py`, `emu_countdown.py`, `emu_usbfirst.py --of2-shell`, `tools/splash_sig.py` and
`tools/shell_sig.py` (which make `driver/splash_sig.inc` and `driver/shell_sig.inc`) need the stock
`of1_efi_o2.img` and `of2_efi_cisco.img` from https://archive.org/details/openframe-efi-firmware (md5
`eeb32d85…` and `07a8fb52…`): the OF1's and the OF2's builds of the shell, and the Sharp and the
Samsung panel's display drivers. From 26.11.32 `splash_sig.py` and `emu_splash.py` also take the
older display-driver builds, `--more of2_openpeak.img of1_efi_openpeak_verizon.img
of1_efi_telstra.img` (md5 `c35f7e01…`, `dbfeeb9e…`, `8903c18f…`), whose units keep their own
display driver through an update and get the bird in memory too.

The emulators run the real code under Unicorn against a fake firmware and fail on anything the
code mustn't do (any SetVariable from the driver, port I/O before PCI is up, unrestored registers,
leaked pool, an MSR read on the wrong CPU, writes to the flash...). Add a scenario for every new
behaviour and every way its input can be odd.

Then **mutation-test**: break each new check on purpose (flip a comparison, drop a call), rebuild,
and confirm some scenario fails. A check no scenario notices isn't tested. Keep the mutations as a
file in `tools/mutations/` and run them with `tools/mutate.py` (each in its own copy of the tree, so
the source is never touched), so they can be run again after later changes.

## 4. Check the SMBIOS table with the real dmidecode

```
venv/bin/python -I tools/build_ucode_driver.py ... --smbios-out /tmp/smbios.bin
venv/bin/python -I tools/smbios_dump.py /tmp/smbios.bin /tmp/dump.bin --mac 00:0e:8e:12:34:56 --mem 512,533
dmidecode --from-dump /tmp/dump.bin        # on the unit, or any Linux box
```
Check both the filled and the unfilled (unknown) forms. For an unchanged table, the filled dump
matches `dmidecode --dump-bin` from a unit running the release byte for byte.

## 5. Build the release

From 26.11.31 a release is built from the stock O2 image, with no earlier release needed (the
chain of releases must never depend on a binary only we hold): `tools/build_patched.py --block11`
then `tools/build_ucode_driver.py`, as in the README. Blocks 1-9 and 12-15 come out as 26.11.30's
(block 9 but for its signpost: compare with `tools/fwplan.py canon`); block 10 is one spacer
header reaching block 11; block 11 is the version marker and BlwPlatformDxe. Check that, and that
`tools/fwplan.py show` on the image lists the files in block 11. Run `tools/emu_platform.py` on the
driver (`--pe`, `--app`). Build it twice and check the two are byte for byte the same. Record the md5
of the image and of block 11, and add the image to `releases/MD5SUMS`.

From 26.11.32 the same release is built for the OpenFrame 2 too, from the stock Telio image
(`--no-shell`, no `--logo`, marker `(OF2)`: the README has the commands). Its blocks 1-9 and 12-15
are Telio's untouched; block 11 differs from the OpenFrame 1's only by the marker (BlwPlatformDxe is
the same file, and finds the model in the boot block). Telio, because its Sharp display driver
drives both panels cleanly (the Da Vinci runs it on a Samsung panel; the Samsung driver on a Sharp
panel leaves it white) and an image's own blocks 1-9 only matter to a whole-chip write.

(26.11.29 and 26.11.30, the old layout, had our files in block 10, with no signposts; up to
26.11.28 they were in block 9. Those were built from the release before with `tools/mkbase.py`.)

## 6. Update the manifest and test the updater

Releases reach units through `tools/of-firmware-update`, which writes only blocks 9-11 by the plan
`tools/fwplan.py` makes and proves for that chip ([flash-order.md](flash-order.md)). Regenerate its
manifest with `tools/mkmanifest.py` (every release from 26.11.29 on, plus the stock images: it
lists their blocks with our signposts blanked). OpenFrame 2 images are labelled `of2-`:

```
python3 -I tools/mkmanifest.py tools/firmware-manifest.txt <new>=of1-blw-<new>.bin 26.11.31=… 26.11.30=… 26.11.29=… \
    o2-stock=of1_efi_o2.img verizon=of1_efi_openpeak_verizon.img telstra=of1_efi_telstra.img \
    of2-<new>=of2-blw-<new>.bin of2-cisco=of2_efi_cisco.img of2-telio=of2_efi_telio.img \
    of2-avaya=of2_efi_avaya.img of2-openpeak=of2_openpeak.img
```
A unit on a development build is left alone unless the manifest lists that build too (its block 11
matches no release). Then, as root on Linux, with the release as
`release.bin` (and the OpenFrame 2's as `of2-release.bin`) beside the updater, `fwplan.py`,
`mkmanifest.py` and the stock images (see its top):

```
sudo bash tools/test_of_firmware_update.sh D        # all passed
venv/bin/python -I tools/test_fwplan.py of1_efi_o2.img of2_efi_cisco.img   # all pass (~10 min)
venv/bin/python -I tools/emu_fvwalk.py of1_efi_o2.img of2_efi_cisco.img [more OF2 images]
```
The package workflow refuses to publish unless the latest release is of the block-11 layout and
the manifest lists its blocks as its own (for the OpenFrame 2's image, as `of2-<new>`). It packages
the OpenFrame 2's image too when the release has one, after the same tests from every stock
OpenFrame 2 image, and the updater picks the image for the chip's model.

## 7. Flash (only with the owner's OK)

The unit needs the `fh` module with `/dev/fhp` (openframe-kernel's `fh/`, kernels built after
2026-11-13); `FH_KO=` points the updater at a built copy if the installed one has none. `fh` only
reads unless it's loaded with `writable=1` (the updater does that), and even then refuses to change
NVRAM or the boot block without `unprotect=1`.

```
scp releases/of1-blw-<new>.bin tools/of-firmware-update tools/fwplan.py tools/firmware-manifest.txt of@unit:/tmp/
sudo OF_FW_IMAGE=/tmp/of1-blw-<new>.bin OF_FW_MANIFEST=/tmp/firmware-manifest.txt OF_FW_PLAN=/tmp/fwplan.py \
    bash /tmp/of-firmware-update --check     # what it would write, and how many states it proved
sudo OF_FW_IMAGE=... OF_FW_MANIFEST=... OF_FW_PLAN=... bash /tmp/of-firmware-update   # "UPDATED", exit 0
```
On a unit that boots from its internal memory the updater holds `boot.nsh` to its fallback
(BlwMmcFix.efi, else GRUB) from before its first write until the chip is verified: between closing
one signpost and opening the next, the chip starts like stock firmware, which can't boot the
internal memory directly. That needs openframe-scripts with `of-bootnsh` v26.11.15 or later. Keep the post-update dump
(`post1.bin` in the directory it names) and a copy of its block 0 for the NVRAM diff after the boot.

## 8. Cold boot

Clean shutdown, power off, ten seconds, power on (`tools/timeboot.sh` does this and times it).
The unit should answer ping about 25 s after power-on (more with a USB drive that has to spin up).

## 9. Check

- `dmesg`: `efi: EFI v2.0 by BirdsLikeWires`, `DMI: OpenPeak OpenFrame 1 (or 2), BIOS <new> <date>`,
  `DMI: Memory slots populated: 1/1`, `microcode: Current revision: 0x00000217` (both threads).
- `sudo dmidecode`: the types the release changed, plus Type 1 serial/UUID and Type 11 BootCount.
- `tools/blwmac-check.sh`: eth0's MAC at probe, `BlwMacStatus` (no write: flag 0x10 set), lock
  registers 01, and block 0 read twice. Diff it against the pre-boot copy: only the
  `MonotonicCounter` record (14 bytes) may change, unless the boot stored a new MAC.
- The boot log has no fsck or dirty-bit messages.

## 10. Record and publish

Add the release to [releases.md](releases.md) (what changed, how it was tested, the hashes, the
hardware results) and its md5 to `releases/MD5SUMS`, and commit. Then publish the image as a
GitHub Release, tagged with the version (the images are kept out of git so that the source and its
history don't share their fate):

```
gh release create <new> releases/of1-blw-<new>.bin releases/of2-blw-<new>.bin --title "<new>" --notes "<the releases.md entry>"
```
Only then tell anyone it exists.

The release starts the package workflow, which publishes the new `openframe-firmware` to
firmware.openbeak.net's **testing** suite and opens (or updates) the *Waiting in testing* issue,
assigned to you, with each package's `News:` notes since the released version (none are published
for `openframe-firmware` yet). Test units (`OF-BOOT/settings/test.txt` says `testing=yes`) install it overnight
and flash it at their 4am restart. Check one, then reply **ok** to the issue (just the word) to release it
to every OpenFrame, which do the same the next night. **no** keeps it back. A push to the
updater (`tools/of-firmware-update`, `package/`) goes through testing the same way.

## Development builds: boot timing

`--define TIMING` builds BlwPlatformDxe with `driver/timing.inc`: it records (with the CPU's
timestamp counter) its own entry, the images already loaded by then (in order), each driver
loaded after it, protocols appearing (graphics, BlockIo, file systems, USB, console, PCI), the
boot manager's stage signals and ReadyToBoot, and leaves them in the volatile variable
`BlwBootTimes` (BS+RT, no NV bit: nothing reaches the flash). Give a development build the version
of the release it is working towards plus `-devN`, counting up: after 26.11.28 is released, the
builds towards the next one are `26.11.29-dev1`, `-dev2`, ... Pass that full version to both
`mkbase.py` (it goes into the version marker) and `--bios-version`. A `-devN` is never mistaken for a
release; never publish one. If the work ends up released under a different number, say so in
releases.md.

Until 2026-11-13 a development build carried the version of the release it was built ON instead
(26.11.27-dev1 to -dev6 were the builds that became 26.11.28; the table below keeps those names),
and until 2026-11-12 development builds were numbered 26.11.90-99 and then counted down from .89;
some pushed commits, test-unit dumps and scripts carry those numbers. They are, in order:

| then | now | what |
|---|---|---|
| 26.11.90 | 26.11.24-dev1 | boot timing (`TIMING`): found the MMC's CE-ATA probe (26.11.25) |
| 26.11.93 | 26.11.25-dev1 | + `PROFILE` |
| 26.11.94 | 26.11.25-dev2 | + `USBTRACE` |
| 26.11.95 | 26.11.25-dev3 | USBRT's waits changed in memory (became 26.11.26) |
| 26.11.97 | 26.11.26-dev1 | + `SCREEN` (accepted a framebuffer base of 0: drew into low memory; don't boot it) |
| 26.11.98 | 26.11.26-dev2 | screen trace, framebuffer re-read before every draw |
| 26.11.99 | 26.11.26-dev3 | + the last 16 SCSI opcodes, USBRT's sense codes |
| 26.11.91 | 26.11.26-dev4 | START UNIT experiment (disproved; removed) |
| 26.11.92 | 26.11.26-dev5 | `usbrt.inc` D (a real Bulk-Only reset), E (20 s transfers) |
| 26.11.96 | 26.11.26-dev6 | + control transfers, USBRT's error log on the screen |
| 26.11.89 | 26.11.26-dev7 | every transfer drawn as it starts, with its port |
| 26.11.88 | 26.11.26-dev8 | `usbrt.inc` F (READ CAPACITY(16)), G (CErr = 3) |
| 26.11.87 | 26.11.26-dev9 | F's count on the screen: F fired, but its command lost its opcode |
| - | 26.11.26-dev10 | `usbrt.inc` H (the command-block builder's clear) |
| - | 26.11.27-dev1 | `mmcinit.inc`: SdHost's command wait polls every 4 us; MmcMediaDevice waits 1 ms, not 50, after CMD0 (its GRUB fallbacks were of-bootnsh's, fixed in openframe-linux of-bootnsh v26.11.8) |
| - | 26.11.27-dev2 | `-DMMI_CMD0_ONLY`: just the CMD0 waits (no measurable gain on its one direct boot) |
| - | 26.11.27-dev3 | `-DMMI_INPLACE`, 64 us polls (built, not flashed) |
| - | 26.11.27-dev4 | the CMD0 waits left alone: SendCommand's wait replaced by the driver's `sdh_wait` (10 us polls, then waits for Command Inhibit (CMD/DAT) to clear, capped): kernel start 5.24 s vs 5.35 s |
| - | 26.11.27-dev5 | dev4 + the CMD0 waits (`-DMMI_CMD0` since): 5.24 s, no gain, so not in releases |
| - | 26.11.27-dev6 | dev4 + `mmc_pin.inc` (MMC connected at the first BDS stage: always fs0); a TIMING build showed the MMC's file system at 2.34 s, the stick's at 4.08 s; kernel start 5.24-5.25 s |
| - | 26.11.30-dev1 | `usb_first.inc`, first try: the internal memory's partitions disconnected and connected again after a USB drive with `startup.nsh` (no change on hardware) |
| - | 26.11.30-dev2 | dev1, TIMING with `usb_first`'s records (unreadable: this kernel has no efivarfs) |
| - | 26.11.30-dev3 | dev2 + its summary over the SMBIOS boot count: everything ran and returned success, nothing changed (DisconnectController leaves the partitions) |
| - | 26.11.30-dev4 | the drive moved in the core's handle list (read back first; the shell's numbering unchanged) |
| - | 26.11.30-dev5 | the drive moved in SimpleFileSystem's list of instances (read back first; unchanged: the shell sorts its mapping) |
| - | 26.11.30-dev6 | the shell's mapping sort turned round in memory: the stick is fs0 (became 26.11.30) |
| - | 26.11.31-dev1-dev3 | the unified driver on stock O2 blocks (OF2-style build on an OF1): splash, countdown, USB-first, model in memory |
| - | 26.11.31-dev4 | the block-11 layout from stock O2, no bird (built, not flashed) |
| - | 26.11.31-dev5 | the block-11 layout as a release builds it (stock O2 + bird + `--block11`, md5 `a6c7a156...`): the first run of of-firmware-update v26.11.6 on hardware, the unknown Joggler from 26.11.30 (plan 9 10 11 9, all verified, boot.nsh held to its fallback meanwhile; the chip then matched the emulated end state byte for byte). Power-cycled by hand: the bird, kernel straight from the internal memory, DMI 26.11.31-dev5, microcode 0x217, panel at 60 Hz, up in about 32 s |
| - | 26.11.31-dev6 | `-DKBDTIME` (kbdtime.inc): keyboard timing in a second SMBIOS string; the first block-10 step (10 11 10). With a USB keyboard (a 2.4 GHz receiver): readable 3.43 s after a warm reset (3.69 s cold), 0.24 s before the shell's one look for Esc; nothing pressed or held before that look reached it |
| - | 26.11.31-dev7 | dev6 waiting 2 s at that look: mashed Esc came through at once (one waiting at the look, then 14 in the window); Esc held from the start never did (a key already down when the firmware starts reading the keyboard is never reported) |
| - | 26.11.31-dev8 | `escwin.inc`: a 1 s window from the keyboard's arrival (no keyboard, no wait): Esc stopped at the shell every time, but its text never showed (the shell took typing blind). `ConDiag.efi` found why: the display driver's Blt draws nothing on the panel during its splash |
| - | 26.11.31-dev9 | dev8 + on Esc, our own Blt straight into the framebuffer and the cursor at the top left: the shell's prompt shows over the bird (the console's 80x25 text centred, 80 pixels in), `map` fills the screen and scrolls the bird up; a normal boot shows only the bird |
| - | 26.11.31-dev10 | dev9 + `textmode.inc`: the text console 100 columns (the DXE core's first text mode, 80 before), so the prompt after Esc starts at the left edge and lines run the panel's full width; a normal boot unchanged (24 s to ping) |

```
venv/bin/python -I tools/build_ucode_driver.py /tmp/base.bin /tmp/of1-blw-26.11.26-dev1-timing.bin \
    --microcode third_party/intel-ucode/06-1c-02 --bios-version 26.11.26-dev1 --bios-date MM/DD/YYYY \
    --check-with-core /tmp/core.pe --define TIMING --pe /tmp/tdxe.efi --app /tmp/tapp.efi
venv/bin/python -I tools/emu_platform.py /tmp/tdxe.efi /tmp/tapp.efi --timing
# on the unit, after a cold boot (efivarfs mounted):
#   cp /sys/firmware/efi/efivars/BlwBootTimes-ec87d643-eba4-4bb5-a1e5-3f3e36b20da9 /tmp/bt
venv/bin/python -I tools/boot_times.py /tmp/bt /tmp/of1-blw-26.11.26-dev1-timing.bin
```
A release build without `--define` is unchanged by any of this (byte for byte). OpenFrame kernels are
built without efivarfs, so BlwBootTimes can't be read on them; the TIMING build also writes a 10-character
summary of `usb_first.inc` over the SMBIOS Type 11 boot count, which can (`sudo cat
/sys/firmware/dmi/tables/DMI | tr -c '[:print:]' '\n' | grep BootCount`; usb_first.inc says what each
character means).
