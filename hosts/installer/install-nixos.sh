set -euo pipefail

config=/etc/nyx-config
temporary_config=
auto_mounted_usb=

cleanup() {
  if [[ -n "${auto_mounted_usb:-}" ]] && mountpoint -q /mnt/usb; then
    umount /mnt/usb 2>/dev/null || true
  fi
  if [[ "$temporary_config" == /run/nyx-config.* && -d "$temporary_config" ]]; then
    rm -rf -- "$temporary_config"
  fi
}
trap cleanup EXIT INT TERM

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

if [[ "$(id -u)" -ne 0 ]]; then
  die "run this command as root: sudo install-nixos"
fi

if [[ ! -d /sys/firmware/efi ]]; then
  die "the installer was not booted in UEFI mode"
fi

if [[ ! -f "$config/flake.nix" ]]; then
  die "the embedded configuration is missing at $config"
fi

printf 'Available disks:\n\n'
lsblk -d -o NAME,SIZE,MODEL,SERIAL,TRAN,TYPE
printf '\n'

default_disk_id=
mapfile -t nvme_disk_ids < <(
  for candidate in /dev/disk/by-id/nvme-*; do
    [[ -e "$candidate" ]] || continue
    [[ "$candidate" != *-part* && "$candidate" != */nvme-eui.* && "$candidate" != *_1 ]] || continue
    [[ "$(lsblk -dn -o TYPE -- "$candidate")" == disk ]] || continue
    printf '%s\n' "${candidate##*/}"
  done
)

if [[ "${#nvme_disk_ids[@]}" -eq 1 ]]; then
  default_disk_id="${nvme_disk_ids[0]}"
  printf 'Default target: %s\n\n' "$default_disk_id"
fi

read -r -p 'Target disk ID (press Enter for the default): ' disk_id
disk_id="${disk_id:-$default_disk_id}"
disk_id="${disk_id#/dev/disk/by-id/}"
[[ -n "$disk_id" && "$disk_id" != */* ]] || die "enter only one ID from /dev/disk/by-id"
[[ "$disk_id" != *-part* ]] || die "select the whole disk, not a partition"
target_disk="/dev/disk/by-id/$disk_id"
[[ -b "$target_disk" ]] || die "$target_disk is not a block device"

disk_type="$(lsblk -dn -o TYPE -- "$target_disk")"
[[ "$disk_type" == disk ]] || die "$target_disk is not a whole disk"

target_size="$(lsblk -bdn -o SIZE -- "$target_disk")"
minimum_size=490000000000
if (( target_size < minimum_size )); then
  die "$target_disk is too small for the configured 451 GiB Disko/LVM layout (at least 490 GB required)"
fi

boot_source="$(findmnt -n -o SOURCE /iso 2>/dev/null || true)"
if [[ -n "$boot_source" ]]; then
  boot_disk="$(lsblk -ndo PKNAME "$boot_source" 2>/dev/null || true)"
  target_name="$(lsblk -ndo NAME "$target_disk")"
  if [[ -n "$boot_disk" && "$target_name" == "$boot_disk" ]]; then
    die "refusing to erase the USB that booted this installer"
  fi
fi

default_keys_dir=/mnt/usb/keys
auto_mounted_usb=
if [[ ! -d "$default_keys_dir" && -b /dev/disk/by-label/NYXKEYS ]]; then
  mkdir -p /mnt/usb
  if ! mountpoint -q /mnt/usb && mount -o ro /dev/disk/by-label/NYXKEYS /mnt/usb; then
    auto_mounted_usb=1
    printf 'Auto-mounted NYXKEYS USB partition at /mnt/usb.\n\n'
  fi
fi

read -r -p "Backup keys directory path (press Enter for $default_keys_dir): " keys_dir
keys_dir="${keys_dir:-$default_keys_dir}"
keys_dir="${keys_dir%/}"
[[ -d "$keys_dir" ]] || die "keys directory not found: $keys_dir (mount your backup USB first, e.g. mount /dev/sda1 /mnt/usb)"

keys_mount_source="$(findmnt -n -T "$keys_dir" -o SOURCE 2>/dev/null || true)"
if [[ -n "$keys_mount_source" && "$keys_mount_source" == /dev/* ]]; then
  keys_disk="$(lsblk -ndo PKNAME "$keys_mount_source" 2>/dev/null || true)"
  target_name="$(lsblk -ndo NAME "$target_disk")"
  if [[ -n "$keys_disk" && "$target_name" == "$keys_disk" ]]; then
    die "keys directory is located on the target disk ($target_disk); copy it to an external USB first"
  fi
fi

age_key="$keys_dir/sops-nix/key.txt"
host_ed25519_key="$keys_dir/nixos-host/ssh_host_ed25519_key"
host_ed25519_pub="$keys_dir/nixos-host/ssh_host_ed25519_key.pub"

[[ -f "$age_key" ]] || die "missing SOPS age key: $age_key"
[[ -f "$host_ed25519_key" ]] || die "missing host SSH key: $host_ed25519_key"
[[ -f "$host_ed25519_pub" ]] || die "missing host SSH public key: $host_ed25519_pub"

ssh-keygen -y -f "$host_ed25519_key" >/dev/null 2>&1 || die "$host_ed25519_key is not a valid SSH private key"

for secret_rel in secrets/nixos.yaml secrets/hotspot.yaml secrets/attic.yaml; do
  secret_file="$config/$secret_rel"
  [[ -f "$secret_file" ]] || die "missing embedded SOPS file: $secret_file"
  printf 'Checking SOPS access to %s...\n' "$secret_rel"
  SOPS_AGE_KEY_FILE="$age_key" sops --decrypt "$secret_file" >/dev/null || die "$age_key cannot decrypt $secret_file"
done

if ! getent hosts cache.nixos.org >/dev/null 2>&1; then
  die "network cannot resolve cache.nixos.org; connect to Wi-Fi/Ethernet first (e.g. run 'nmtui')"
fi

temporary_config="$(mktemp -d /run/nyx-config.XXXXXX)"
cp -a -- "$config"/. "$temporary_config"/
sed -i "s|/dev/disk/by-id/nvme-[^\"]*|$target_disk|" "$temporary_config/hosts/nixos/disko.nix"

printf '\nWARNING: this will ERASE ALL DATA (including Windows) on %s.\n' "$target_disk"
printf 'Layout: 1G /boot (ESP) + LVM VG "nixos" (20G /, 170G /nix, 240G /home, 20G swap, ~25.9G free VG reserve).\n'
read -r -p 'Continue? [y/N] ' confirmation
[[ "$confirmation" == y || "$confirmation" == Y ]] || die "cancelled; nothing was changed"

disko \
  --mode destroy,format,mount \
  --yes-wipe-all-disks \
  --flake "path:$temporary_config#nixos"

install -dm755 -o 0 -g 0 /mnt/var/lib/sops-nix
install -m400 -o 0 -g 0 "$age_key" /mnt/var/lib/sops-nix/key.txt

install -dm755 -o 0 -g 0 /mnt/etc/ssh
install -m600 -o 0 -g 0 "$host_ed25519_key" /mnt/etc/ssh/ssh_host_ed25519_key
install -m644 -o 0 -g 0 "$host_ed25519_pub" /mnt/etc/ssh/ssh_host_ed25519_key.pub

if [[ -f "$keys_dir/nixos-host/ssh_host_rsa_key" && -f "$keys_dir/nixos-host/ssh_host_rsa_key.pub" ]]; then
  install -m600 -o 0 -g 0 "$keys_dir/nixos-host/ssh_host_rsa_key" /mnt/etc/ssh/ssh_host_rsa_key
  install -m644 -o 0 -g 0 "$keys_dir/nixos-host/ssh_host_rsa_key.pub" /mnt/etc/ssh/ssh_host_rsa_key.pub
fi

install -dm755 -o 1000 -g 100 /mnt/etc/nixos
cp -a -- "$temporary_config"/. /mnt/etc/nixos/
chown -R 1000:100 /mnt/etc/nixos
chmod -R u+rwX,go+rX /mnt/etc/nixos

# Restore ~/Documents/keys and non-SOPS convenience keys to /home/nyxar
install -dm700 -o 1000 -g 100 /mnt/home/nyxar
install -dm755 -o 1000 -g 100 /mnt/home/nyxar/Documents
install -dm700 -o 1000 -g 100 /mnt/home/nyxar/Documents/keys
cp -a -- "$keys_dir"/. /mnt/home/nyxar/Documents/keys/
chown -R 1000:100 /mnt/home/nyxar/Documents/keys
chmod -R go-rwx /mnt/home/nyxar/Documents/keys

if [[ -f "$keys_dir/user-ssh/eden_mirror_to_org" ]]; then
  install -dm700 -o 1000 -g 100 /mnt/home/nyxar/.ssh
  install -m600 -o 1000 -g 100 "$keys_dir/user-ssh/eden_mirror_to_org" /mnt/home/nyxar/.ssh/eden_mirror_to_org
  if [[ -f "$keys_dir/user-ssh/eden_mirror_to_org.pub" ]]; then
    install -m644 -o 1000 -g 100 "$keys_dir/user-ssh/eden_mirror_to_org.pub" /mnt/home/nyxar/.ssh/eden_mirror_to_org.pub
  fi
fi

if [[ -f "$keys_dir/wireguard/private" ]]; then
  install -dm700 -o 1000 -g 100 /mnt/home/nyxar/wireguard-keys
  install -m600 -o 1000 -g 100 "$keys_dir/wireguard/private" /mnt/home/nyxar/wireguard-keys/private
  if [[ -f "$keys_dir/wireguard/public" ]]; then
    install -m600 -o 1000 -g 100 "$keys_dir/wireguard/public" /mnt/home/nyxar/wireguard-keys/public
  fi
fi

nixos-install \
  --root /mnt \
  --flake "path:/mnt/etc/nixos#nixos" \
  --no-root-passwd

printf '\nSet login password for user nyxar:\n'
until nixos-enter --root /mnt -c 'passwd nyxar'; do
  printf 'Password update failed, please try again.\n'
done

printf '\nInstallation completed! Unplug the installer USB and reboot.\n'
printf 'After logging in as nyxar, bootstrap Home Manager with:\n'
printf '  git clone git@github.com:nyxar77/homeconfig.git ~/.config/home-manager\n'
printf '  nix run home-manager/release-26.05 -- switch --flake ~/.config/home-manager#nyxar\n'
