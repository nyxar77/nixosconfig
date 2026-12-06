{ lib, ... }:
{
  disko.devices = {
    disk.main = {
      type = "disk";
      device = lib.mkDefault "/dev/disk/by-id/nvme-SAMSUNG_MZVLQ512HBLU-00BH1_S671NJ1RC04911";
      content = {
        type = "gpt";
        partitions = {
          ESP = {
            type = "EF00";
            size = "1G";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = [ "umask=0077" ];
            };
          };

          lvm = {
            size = "100%";
            content = {
              type = "lvm_pv";
              vg = "nixos";
            };
          };
        };
      };
    };

    lvm_vg.nixos = {
      type = "lvm_vg";
      lvs = {
        root = {
          size = "20G";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
            extraArgs = [
              "-m"
              "1"
            ];
          };
        };

        nix = {
          size = "170G";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/nix";
            mountOptions = [ "noatime" ];
            extraArgs = [
              "-m"
              "0"
            ];
          };
        };

        home = {
          size = "240G";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/home";
            extraArgs = [
              "-m"
              "0"
            ];
          };
        };

        swap = {
          size = "20G";
          content = {
            type = "swap";
            priority = 10;
            resumeDevice = true;
          };
        };
      };
    };
  };
}
