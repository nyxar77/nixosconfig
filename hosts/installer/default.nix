{
  inputs,
  modulesPath,
  pkgs,
  ...
}:

let
  installServerless = pkgs.writeShellApplication {
    name = "install-serverless";
    runtimeInputs = [
      pkgs.age
      inputs.disko.packages.${pkgs.stdenv.hostPlatform.system}.disko
      pkgs.coreutils
      pkgs.gawk
      pkgs.openssh
      pkgs.ssh-to-age
      pkgs.sops
      pkgs.util-linux
    ];
    text = builtins.readFile ./install-serverless.sh;
  };

  installNixos = pkgs.writeShellApplication {
    name = "install-nixos";
    runtimeInputs = [
      inputs.disko.packages.${pkgs.stdenv.hostPlatform.system}.disko
      pkgs.coreutils
      pkgs.dosfstools
      pkgs.e2fsprogs
      pkgs.glibc.bin
      pkgs.gnugrep
      pkgs.gnused
      pkgs.gptfdisk
      pkgs.lvm2
      pkgs.nixos-install-tools
      pkgs.openssh
      pkgs.parted
      pkgs.sops
      pkgs.util-linux
    ];
    text = builtins.readFile ./install-nixos.sh;
  };
in
{
  imports = [
    "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
  ];

  networking = {
    hostName = "nyx-installer";
    networkmanager.enable = true;
  };

  console.keyMap = "fr";

  # Keep the normal kernel, modules, and firmware for broad installer hardware support.
  boot.kernelPackages = pkgs.linuxPackages;
  boot.zfs.forceImportRoot = false;
  hardware.enableRedistributableFirmware = true;

  environment = {
    systemPackages = [
      installNixos
      installServerless
      pkgs.git
      pkgs.networkmanager
    ];
    etc."nyx-config".source = inputs.self.outPath;
  };

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  system.stateVersion = "26.05";
}
