{
  lib,
  pkgs,
  ...
}: {
  imports = [./default.nix];

  # Override only what's different from default
  importConfig.hyprland = {
    accentColour = "peach";
    monitorOrientations = {
      "DP-1" = "center";
      "DP-2" = "top";
      "DP-3" = "top";
    };
  };

  code.claude-code.enable = true;
  code.codex.enable = true;
  importConfig.zsh-history-sync.enable = true;

  applications = {
    youtube-music.enable = true;
    openconnect.enable = false;
    aws-cvpn-wrapper.enable = false;
  };

  # This host's network blocks outbound port 22, so tunnel GitHub's SSH over
  # 443 (ssh.github.com serves the same host keys). A proxy, not HostName:
  # T3 groups checkouts by the HostName `ssh -G` reports, and ssh.github.com
  # would split this machine's checkouts from the other machines'.
  programs.ssh.settings = let
    viaPort443 = "${pkgs.netcat-openbsd}/bin/nc ssh.github.com 443";
  in {
    "github.com".ProxyCommand = viaPort443;
    "github-dfirmed".ProxyCommand = viaPort443;
  };
}
