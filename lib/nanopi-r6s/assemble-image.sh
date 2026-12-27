#!/usr/bin/env bash
# Assemble in a new ordinary file; no loop devices, mounts or privileges.
set -euo pipefail
export LC_ALL=C
donor=$1 firmware=$2 system=$3 image=$4
fail() { printf 'R6S image: %s\n' "$*" >&2; exit 1; }
[[ -f $donor && -f $firmware && ! -e $image && ! -L $image ]] || fail 'expected two regular input images and a new output path'

# The donor is nixpkgs' two-partition, 512-byte-sector EFI layout. Retain
# both partition IDs, types and names, as well as the filesystems themselves.
part() { partx --raw --noheadings --nr "$2" --output "$3" "$1"; }
read -r esp_src esp_size esp_type esp_id esp_name < <(part "$donor" 1 START,SECTORS,TYPE,UUID,NAME)
read -r root_src root_size root_type root_id root_name < <(part "$donor" 2 START,SECTORS,TYPE,UUID,NAME)
[[ $esp_type == c12a7328-f81f-11d2-ba4b-00a0c93ec93b && $root_type == 0fc63daf-8483-4772-8e79-3d69d8477de4 ]] || fail 'unexpected donor partition types'

# v1.1 has Rockchip loader bytes at LBA 64, *before* its uboot partition.
# Keep its p1 (1..9 MiB), but neither its protective MBR nor its partial GPT.
esp_start=18432
root_start=$((esp_start + esp_size))
firmware_size=$(stat -c %s "$firmware")
(( firmware_size > 32768 && firmware_size <= esp_start * 512 )) || fail 'firmware overlaps GPT or ESP'
truncate -s "$(((root_start + root_size + 33) * 512))" "$image" # backup GPT occupies the last 33 sectors
sfdisk "$image" <<EOF
label: gpt
label-id: $(sfdisk --disk-id "$donor")
unit: sectors
first-lba: 34

start=2048, size=16384, type=linux, uuid=40b9d0e3-5de8-4313-9d2e-dcba1a7d435c, name=uboot
start=$esp_start, size=$esp_size, type=$esp_type, uuid=$esp_id, name=$esp_name
start=$root_start, size=$root_size, type=$root_type, uuid=$root_id, name=$root_name
EOF

# GNU dd's B suffix uses exact byte offsets/counts while retaining large I/O.
copy_partition() {
  dd if="$donor" of="$image" bs=4M skip="$((512 * $1))B" seek="$((512 * $2))B" \
    count="$((512 * $3))B" conv=notrunc,sparse status=none
}
copy_partition "$esp_src" "$esp_start" "$esp_size"
copy_partition "$root_src" "$root_start" "$root_size"
dd if="$firmware" of="$image" bs=1M skip=32768B seek=32768B conv=notrunc status=none

# Check the written disk, not just the inputs. sgdisk can recover a bad GPT
# header in memory and still exit successfully, so check its diagnostics too.
# Alignment is checked separately; p3 may end immediately before the backup GPT.
verify=$(sgdisk --set-alignment=1 --verify "$image" 2>&1)
printf '%s\n' "$verify"
[[ $verify == *'No problems found.'* && $verify != *'Warning'* && $verify != *'Caution'* ]] || fail 'invalid final GPT'
[[ $(part "$image" 1 START,END,NAME) == '2048 18431 uboot' ]] || fail 'unexpected uboot partition'
[[ $(part "$image" 2 START,SECTORS) == "$esp_start $esp_size" && $(part "$image" 3 START,SECTORS) == "$root_start $root_size" ]] || fail 'OS partition geometry changed'
cmp -n "$((firmware_size - 32768))" "$firmware" "$image" 32768 32768

esp_offset=$((esp_start * 512)) root_offset=$((root_start * 512))
fs_field() { blkid -p -O "$1" -o value -s "$2" "$image"; }
[[ $(fs_field "$esp_offset" LABEL) == ESP && $(fs_field "$esp_offset" TYPE) == vfat ]] || fail 'missing ESP filesystem'
[[ $(fs_field "$root_offset" LABEL) == R6S_ROOT && $(fs_field "$root_offset" TYPE) == ext4 ]] || fail 'missing root filesystem'

# Match the ESP's selected entry and payloads to the generation actually
# installed on ext4. Both filesystem readers support ordinary file offsets.
debugfs -R 'cat /nix/var/nix/profiles/system/boot.json' "$image?offset=$root_offset" | cmp - "$system/boot.json"
esp="$image@@$esp_offset"
mdir -i "$esp" ::/EFI/BOOT/BOOTAA64.EFI
entry=$(mtype -i "$esp" ::/loader/loader.conf | awk '$1 == "default" {print $2}')
[[ $entry == nixos-*.conf ]] || fail 'no default NixOS loader entry'
contents=$(mtype -i "$esp" "::/loader/entries/$entry")
options=$(awk '$1 == "options" {print $0}' <<< "$contents")
[[ " $options " == *" init=$system/init "* ]] || fail 'loader entry references the wrong generation'
for field in linux initrd; do
  path=$(awk -v key="$field" '$1 == key {print $2; exit}' <<< "$contents")
  [[ $path == /* ]] || fail "missing $field in $entry"
  file=$field
  [[ $field != linux ]] || file=kernel
  mtype -i "$esp" "::$path" | cmp - "$system/$file"
done
