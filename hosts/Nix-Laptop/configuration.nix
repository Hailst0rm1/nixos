{
  lib,
  inputs,
  ...
}: let
  device = "nvme0n1"; # IMPORTANT Set disk device (e.g. "sda", or "nvme0n1") - list with `lsblk`
  swapSize = "16G"; # IMPORTANT Keep at 16GB, unless hibernation - then set to RAM size (e.g. "32G", "64G") - check with `free -g`
  diskoConfig = "default";
in {
  imports = [
    ./hardware-configuration.nix
    ../default.nix

    # NixOS-Hardware
    # List: https://github.com/NixOS/nixos-hardware/blob/master/flake.nix
    inputs.nixos-hardware.nixosModules.common-pc-laptop
    inputs.nixos-hardware.nixosModules.common-pc-laptop-ssd
    inputs.nixos-hardware.nixosModules.common-cpu-intel

    # Disk partitioning
    inputs.disko.nixosModules.disko
    ../../nixosModules/system/bootloader.nix
    ../../disko/${diskoConfig}.nix
    {
      _module.args.device = device;
      _module.args.swapSize = swapSize;
    }
  ];

  # Override only what's different from the default
  laptop = true;
  myLocation = "Barkarby";
  cyber.redTools.enable = true;
  cyber.dfir.enable = true;
  system.theme.name = "navy";

  services.openssh.enable = true;
  services.t3code.enable = true; # T3 Code worker, linked from Nix-Server
  services.velociraptor.enable = false;
  services.timesketch.enable = false;
  services.openrelik.enable = false;

  services.nas.client = {
    enable = true;
    serverHost = "nix-server"; # Tailscale MagicDNS hostname (or use 100.x.x.x IP)
    shareName = "files";
    mountPoint = "/mnt/nas";
    idleTimeoutSec = "0";
  };

  # Graphics - Intel iGPU + NVIDIA dGPU with PRIME sync
  graphicDriver.intel = {
    enable = true;
    forceProbe = "a7a0";
  };
  graphicDriver.nvidia = {
    enable = true;
    prime = {
      offload.enable = true;
      offload.powerSaving = true;
      intelBusId = "PCI:0:2:0";
      nvidiaBusId = "PCI:1:0:0";
    };
  };
  hardware.nvidia.open = lib.mkForce false;

  services = {
    # mattermost.enable = true;
    syncthing-sync = {
      enable = true;
      folders = {
        "nixos-config" = {
          label = "NixOS Config";
          path = "/home/hailst0rm/.nixos";
          stignore = ''
            .claude
            .codegraph
            .direnv
            result
          '';
        };
        "code" = {
          label = "Code Projects";
          path = "/home/hailst0rm/Code";
          # Worktrees reach other hosts as pushed branches; syncing them is redundant.
          # Worktree metadata stays per-host too: a `git worktree prune` on a host
          # without the worktree would otherwise sync back and orphan the live one.
          stignore = ''
            /*-worktrees
            /*/.git/worktrees
          '';
        };
        "notsliver" = {
          label = "NotSliver";
          path = "/home/hailst0rm/.config/NotSliver";
        };
      };
    };
  };
}
