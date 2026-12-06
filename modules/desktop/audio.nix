{ lib, ... }: {
  services.pulseaudio.enable = lib.mkForce false;
  security.rtkit.enable = true;

  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    jack.enable = true;
    pulse.enable = true;
    wireplumber = {
      enable = true;
      extraConfig."51-mic-names" = {
        "monitor.alsa.rules" = [
          {
            matches = [ { "node.name" = "~alsa_input\\..*\\.HiFi__Mic1__source"; } ];
            actions.update-props = {
              "node.description" = "Laptop Mic";
              "node.nick" = "Laptop Mic";
            };
          }
          {
            matches = [ { "node.name" = "~alsa_input\\..*\\.HiFi__Mic2__source"; } ];
            actions.update-props = {
              "node.description" = "Headset Mic";
              "node.nick" = "Headset Mic";
            };
          }
        ];
      };
    };
  };
  programs.dconf.enable = true;
}
