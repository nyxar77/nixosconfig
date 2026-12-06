{ pkgs, lib, ... }:
let
  # Set these values for the account and machine hosting the container.
  user = "nyxar";
  uid = 1000;
  group = "users";
  homePath = "/home/${user}";
  runPath = "/run/user/${toString uid}";
  containerName = "mocktail";
  waylandDisplay = "wayland-1";
  gpuNode = "/dev/dri/renderD128";
  hostAddress = "10.100.1.1";
  localAddress = "10.100.1.2";
  app = "space.bigrat.mocktail";
  nameserver = "1.1.1.3";
  dataDir = "${homePath}/.local/share/mocktail-container";
  discordDir = "/run/mocktail-discord";
  # Raw input exposes keyboards and mice too. Normal game input uses Wayland.
  enableControllers = false;
  blockedNetworks = [
    "0.0.0.0/8"
    "10.0.0.0/8"
    "100.64.0.0/10"
    "127.0.0.0/8"
    "169.254.0.0/16"
    "172.16.0.0/12"
    "192.168.0.0/16"
    "224.0.0.0/4"
    "240.0.0.0/4"
  ];
  egressRules = [ "-m addrtype --dst-type LOCAL" ] ++ map (net: "-d ${net}") blockedNetworks;
in
{
  # Reuse the workstation's existing NAT uplink (wlan0).
  networking.nat.internalInterfaces = [ "ve-${containerName}" ];

  # Filter on the host before routing/NAT, including access to host services.
  networking.firewall.extraCommands =
    lib.concatMapStringsSep "\n" (rule: ''
      iptables -w -t raw -C PREROUTING -i ve-${containerName} ${rule} -j DROP 2>/dev/null || \
        iptables -w -t raw -A PREROUTING -i ve-${containerName} ${rule} -j DROP
    '') egressRules
    + ''
      ip6tables -w -t raw -C PREROUTING -i ve-${containerName} -j DROP 2>/dev/null || \
        ip6tables -w -t raw -A PREROUTING -i ve-${containerName} -j DROP
    '';
  networking.firewall.extraStopCommands =
    lib.concatMapStringsSep "\n" (rule: ''
      iptables -w -t raw -D PREROUTING -i ve-${containerName} ${rule} -j DROP 2>/dev/null || true
    '') egressRules
    + ''
      ip6tables -w -t raw -D PREROUTING -i ve-${containerName} -j DROP 2>/dev/null || true
    '';

  # Hide the host daemon before nspawn binds it. A read-only socket still
  # accepts commands; container root must never reach the host Nix daemon.
  systemd.services."container@${containerName}".serviceConfig.BindReadOnlyPaths = [
    "${pkgs.emptyDirectory}:/nix/var/nix/daemon-socket"
  ];

  # Mocktail's downloaded Roblox APK and user data live on the home partition.
  systemd.tmpfiles.rules = [
    "d ${dataDir} 0700 ${user} ${group} - -"
    "d ${discordDir} 0700 ${user} ${group} - -"
  ];

  # Keep a stable socket for the container even while Vesktop is closed.
  systemd.user.sockets."${containerName}-discord-proxy" = {
    unitConfig.ConditionUser = user;
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = "${discordDir}/discord-ipc-0";
      SocketMode = "0600";
      RemoveOnStop = true;
    };
  };
  systemd.user.services."${containerName}-discord-proxy" = {
    unitConfig.ConditionUser = user;
    serviceConfig.ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd %t/discord-ipc-0";
  };

  environment.systemPackages = [
    (pkgs.writeShellScriptBin "mocktail" ''
      set -euo pipefail
      if [[ "$(${pkgs.coreutils}/bin/id -u)" != "${toString uid}" ]]; then
        echo "Run mocktail as ${user}, without sudo." >&2
        exit 1
      fi
      for socket in ${runPath}/${waylandDisplay} ${runPath}/pulse/native; do
        if [[ ! -S "$socket" ]]; then
          echo "Desktop socket missing: $socket. Start your Wayland/audio session first." >&2
          exit 1
        fi
      done
      exec 9>${runPath}/${containerName}.lock
      if ! ${pkgs.util-linux}/bin/flock -n 9; then
        echo "Mocktail is already running through this launcher." >&2
        exit 1
      fi
      ${pkgs.systemd}/bin/systemctl --user start ${containerName}-discord-proxy.socket
      # One privileged session keeps cleanup working after sudo's cache expires.
      sudo ${pkgs.writeShellScript "${containerName}-session" ''
        set -euo pipefail
        trap 'echo "[mocktail] Stopping container..."; ${pkgs.nixos-container}/bin/nixos-container stop ${containerName}' EXIT
        echo "[mocktail] Starting container ${containerName}..."
        ${pkgs.nixos-container}/bin/nixos-container start ${containerName}
        echo "[mocktail] Setting up container mounts..."
        ${pkgs.systemd}/bin/systemctl --machine=${containerName} start \
          mocktail-userns-proc.service mocktail-desktop-sockets.service
        if ! ${pkgs.nixos-container}/bin/nixos-container run ${containerName} -- flatpak info --system ${app} 2>/dev/null | grep -q "Origin: mocktail-origin"; then
          echo "[mocktail] Installing ${app} 1.0.5+ from upstream Mocktail repo..."
          ${pkgs.nixos-container}/bin/nixos-container run ${containerName} -- \
            flatpak remote-add --system --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
          ${pkgs.nixos-container}/bin/nixos-container run ${containerName} -- \
            flatpak uninstall --system --assumeyes ${app} >/dev/null 2>&1 || true
          ${pkgs.nixos-container}/bin/nixos-container run ${containerName} -- \
            flatpak install --system --assumeyes https://mocktail.bigrat.space/mocktail.flatpakref
        else
          echo "[mocktail] Checking for ${app} updates from upstream Mocktail repo..."
          ${pkgs.nixos-container}/bin/nixos-container run ${containerName} -- \
            flatpak update --system --assumeyes ${app} || true
        fi
        if ! ${pkgs.nixos-container}/bin/nixos-container run ${containerName} -- flatpak info --system org.freedesktop.Platform.VulkanLayer.MangoHud//25.08 >/dev/null 2>&1; then
          echo "[mocktail] Installing MangoHud VulkanLayer (25.08) from Flathub..."
          ${pkgs.nixos-container}/bin/nixos-container run ${containerName} -- \
            flatpak remote-add --system --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
          ${pkgs.nixos-container}/bin/nixos-container run ${containerName} -- \
            flatpak install --system --assumeyes flathub org.freedesktop.Platform.VulkanLayer.MangoHud//25.08
        fi
        echo "[mocktail] Applying Flatpak permissions..."
        ${pkgs.systemd}/bin/systemctl --machine=${containerName} start mocktail-flatpak-permissions.service
        echo "[mocktail] Launching ${app}..."
        ${pkgs.systemd}/bin/machinectl shell ${user}@${containerName} \
          /bin/sh -lc 'export WAYLAND_DISPLAY=${waylandDisplay} PULSE_SERVER=unix:${runPath}/pulse/native MANGOHUD=1 MANGOHUD_CONFIG="read_cfg,output_folder=/home/nyxar/.var/app/${app}/data,log_duration=30,autostart_log=0,toggle_logging=Shift_L+F2"; exec dbus-run-session -- flatpak run ${app}'
      ''}
    '')
  ];

  containers.${containerName} = {
    autoStart = false;
    ephemeral = false;

    # Preserve UID 1000 for access to the two desktop sockets. This still
    # gives the container a user namespace, but not distinct host UIDs.
    privateUsers = "identity";

    privateNetwork = true;
    inherit hostAddress localAddress;

    # Keep these outside /run/user/1000: logind mounts the container user's
    # runtime directory over that path when the user session starts.
    bindMounts = {
      "${homePath}/.var/app/${app}" = {
        hostPath = dataDir;
        isReadOnly = false;
      };
      "/run/host-mangohud" = {
        hostPath = "${homePath}/.config/MangoHud";
        isReadOnly = true;
      };
      "/run/host-wayland" = {
        hostPath = "${runPath}/${waylandDisplay}";
        isReadOnly = false;
      };
      "/run/host-pulse" = {
        hostPath = "${runPath}/pulse/native";
        isReadOnly = false;
      };
      "/run/host-discord" = {
        hostPath = discordDir;
        isReadOnly = false;
      };
      "${gpuNode}".isReadOnly = false;
      "/dev/fuse".isReadOnly = false;
    }
    // lib.optionalAttrs enableControllers {
      "/dev/input".isReadOnly = false;
    };

    allowedDevices = [
      {
        node = gpuNode;
        modifier = "rw";
      }
      {
        node = "/dev/fuse";
        modifier = "rw";
      }
    ]
    ++ lib.optional enableControllers {
      node = "char-input";
      modifier = "rw";
    };

    config = { pkgs, ... }: {
      services.flatpak.enable = true;
      hardware.graphics.enable = true;
      # Installation and rebuilding are managed by the host.
      nix.enable = false;
      security.sudo.enable = false;
      services.openssh.enable = false;

      # nspawn masks paths under /proc. A fully visible second procfs lets
      # Flatpak's bubblewrap mount procfs in its nested user namespace.
      fileSystems."/proc2" = {
        device = "proc";
        fsType = "proc";
      };

      # nspawn makes /proc/sys read-only. Bubblewrap needs writable user
      # namespace limits, so expose only that subtree from the new procfs.
      systemd.services.mocktail-userns-proc = {
        description = "Expose user namespace limits to Flatpak";
        wantedBy = [ "multi-user.target" ];
        requires = [ "proc2.mount" ];
        after = [ "proc2.mount" ];
        path = [ pkgs.util-linux ];
        script = ''
          mount --bind /proc2/sys/user /proc/sys/user
        '';
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
      };

      # Rebind desktop sockets after logind creates the runtime directory.
      # Bind the Discord directory so sockets created/replaced later remain visible.
      systemd.services.mocktail-desktop-sockets = {
        description = "Expose desktop sockets to Mocktail";
        wantedBy = [ "multi-user.target" ];
        requires = [ "user-runtime-dir@${toString uid}.service" ];
        after = [ "user-runtime-dir@${toString uid}.service" ];
        path = [
          pkgs.coreutils
          pkgs.util-linux
        ];
        script = ''
          install -d -m 700 -o ${user} -g ${group} \
            ${runPath}/pulse ${runPath}/app ${runPath}/app/com.discordapp.Discord \
            ${homePath}/.config/MangoHud ${homePath}/.var/app/${app}/config/MangoHud
          if [[ -f /run/host-mangohud/MangoHud.conf ]]; then
            cp -fL /run/host-mangohud/MangoHud.conf ${homePath}/.config/MangoHud/MangoHud.conf
            cp -fL /run/host-mangohud/MangoHud.conf ${homePath}/.var/app/${app}/config/MangoHud/MangoHud.conf
            chown ${user}:${group} ${homePath}/.config/MangoHud/MangoHud.conf ${homePath}/.var/app/${app}/config/MangoHud/MangoHud.conf
            chmod 0644 ${homePath}/.config/MangoHud/MangoHud.conf ${homePath}/.var/app/${app}/config/MangoHud/MangoHud.conf
          fi
          touch ${runPath}/${waylandDisplay} ${runPath}/pulse/native
          mount --bind /run/host-wayland ${runPath}/${waylandDisplay}
          mount --bind /run/host-pulse ${runPath}/pulse/native
          # Remove the old single-socket mount when upgrading a running container.
          if mountpoint -q ${runPath}/discord-ipc-0; then
            umount ${runPath}/discord-ipc-0
          fi
          if ! mountpoint -q ${runPath}/app/com.discordapp.Discord; then
            mount --bind /run/host-discord ${runPath}/app/com.discordapp.Discord
          fi
          ln -sfn app/com.discordapp.Discord/discord-ipc-0 ${runPath}/discord-ipc-0
        '';
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
      };

      # Mocktail checks this Flatpak permission when its saved controller setting
      # is enabled. Host input access is still gated by enableControllers in the
      # outer container's bind mounts and device allowlist above.
      systemd.services.mocktail-flatpak-permissions = {
        description = "Apply Mocktail device and Discord permissions";
        path = [ pkgs.flatpak ];
        script = ''
          flatpak override --user \
            --nodevice=all --device=dri --device=input \
            --nosocket=x11 --nosocket=fallback-x11 \
            --nosocket=session-bus --nosocket=system-bus \
            --filesystem=xdg-config/MangoHud:ro \
            --filesystem=xdg-run/app/com.discordapp.Discord:create \
            --filesystem=xdg-run/discord-ipc-0 \
            --env=MANGOHUD=1 \
            --env=MANGOHUD_CONFIG="read_cfg,output_folder=/home/${user}/.var/app/${app}/data,log_duration=30,autostart_log=0,toggle_logging=Shift_L+F2" \
            --env=SDL_AUDIO_DEVICE_SAMPLE_FRAMES=200 \
            ${app}
        '';
        serviceConfig = {
          Type = "oneshot";
          User = user;
          Environment = "HOME=${homePath}";
          RemainAfterExit = true;
        };
      };

      xdg.portal = {
        enable = true;
        extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
        config.common.default = [ "gtk" ];
      };

      users.users.${user} = {
        isNormalUser = true;
        inherit uid group;
        extraGroups = [ "render" ];
        linger = true;
      };

      networking.useHostResolvConf = false;
      networking.enableIPv6 = false;
      services.resolved.enable = true;
      networking.nameservers = [ nameserver ];

      system.stateVersion = "26.05";
    };
  };
}
