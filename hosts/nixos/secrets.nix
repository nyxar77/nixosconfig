{ config, ... }:
{
  sops = {
    defaultSopsFile = ../../secrets/nixos.yaml;
    age.keyFile = "/var/lib/sops-nix/key.txt";

    secrets.ssh-github = {
      path = "/home/nyxar/.ssh/github";
      owner = "nyxar";
      group = "users";
      mode = "0600";
    };

    secrets.ssh-gitlab = {
      path = "/home/nyxar/.ssh/gitlab";
      owner = "nyxar";
      group = "users";
      mode = "0600";
    };

    secrets.ssh-serverless = {
      path = "/home/nyxar/.ssh/serverless";
      owner = "nyxar";
      group = "users";
      mode = "0600";
    };

    secrets.ssh-remote-builder = {
      owner = "root";
      group = "root";
      mode = "0400";
    };

    secrets.syncthing-gui-password = {
      owner = "nyxar";
      group = "users";
      mode = "0400";
    };

    secrets.syncthing-cert = {
      owner = "root";
      group = "root";
      mode = "0400";
    };

    secrets.syncthing-key = {
      owner = "root";
      group = "root";
      mode = "0400";
    };

    secrets.wifi-hotspot-password = {
      sopsFile = ../../secrets/hotspot.yaml;
      owner = "root";
      group = "root";
      mode = "0400";
    };
  };

  programs.ssh.extraConfig = ''
    Host github.com
      User git
      IdentityFile ${config.sops.secrets.ssh-github.path}
      IdentitiesOnly yes

    Host gitlab.com
      User git
      IdentityFile ${config.sops.secrets.ssh-gitlab.path}
      IdentitiesOnly yes

    Host serverless
      User baryon
      IdentityFile ${config.sops.secrets.ssh-serverless.path}
      IdentitiesOnly yes
  '';
}
