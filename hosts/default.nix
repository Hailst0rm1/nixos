{
  inputs,
  config,
  hostname,
  lib,
  ...
}: {
  imports =
    [
      # Secrets
      inputs.sops-nix.nixosModules.sops

      # Serpantinum v2 Quickshell shell — system-level support module
      inputs.serpantinum.nixosModules.default

      # Recursively imports all nixosModules
    ]
    ++ lib.filter
    (n: lib.strings.hasSuffix ".nix" n)
    (lib.filesystem.listFilesRecursive ../nixosModules);

  # variables.nix
  username = lib.mkDefault "hailst0rm";
  hostname = hostname;
  # Note: hostPlatform is set in hardware-configuration.nix via nixpkgs.hostPlatform
  laptop = lib.mkDefault false;
  removableMedia = lib.mkDefault false;
  myLocation = lib.mkDefault "Stockholm";

  # Red Teaming config
  cyber.redTools.enable = lib.mkDefault false;
  cyber.redTools.bloodhound.enable = lib.mkDefault false;
  cyber.redTools.bloodhoundCe.enable = lib.mkDefault true;

  # DFIR tooling + VirtualBox analysis lab
  cyber.dfir.enable = lib.mkDefault false;

  # Serpantinum v2 Quickshell shell — the default shell on every Hyprland
  # host (Tower, Laptop, Workstation, ExtDisk). The GNOME and headless hosts
  # have nothing to run it in, so they keep it off.
  # See docs/serpantinum-v2-migration-plan.md
  programs.serpantinum.enable =
    lib.mkDefault (config.desktopEnvironment.name == "hyprland");

  # Root helper behind the system monitor panel's Clean Cache / Clean RAM
  # buttons and its "Boost Priority" action. Harmless where the shell is not
  # running — it only installs one command and one polkit rule.
  serpantinum.sysmon = {
    enable = lib.mkDefault true;
    reclaimBytes = lib.mkDefault 1073741824; # 1 GiB per "Clean RAM" press
  };

  # desktop/default.nix
  # Gnome is default
  desktopEnvironment.name = lib.mkDefault "hyprland";

  # Display manager are currently built in the other desktops beside hyprland
  desktopEnvironment.displayManager = {
    enable = lib.mkDefault true;
    name = lib.mkDefault "sddm";
  };

  # graphic
  graphicDriver.intel.enable = lib.mkDefault false;
  graphicDriver.nvidia = {
    enable = lib.mkDefault false;
    prime.offload.powerSaving = lib.mkDefault false;
  };

  security = {
    sops.enable = lib.mkDefault true;
    firewall.enable = lib.mkDefault true;
    dnscrypt.enable = lib.mkDefault false;
    completePolkit.enable = lib.mkDefault false;
    yubikey.enable = lib.mkDefault true;
  };

  # Bluetooth
  hardware.bluetooth.enable = lib.mkDefault true;
  hardware.bluetooth.powerOnBoot = lib.mkDefault false;

  system = {
    kernel = lib.mkDefault "zen";
    bootloader = lib.mkDefault "grub";
    keyboard.colemak-se = lib.mkDefault true;
    keyboard.vim-arrows = lib.mkDefault true;
    theme = {
      enable = lib.mkDefault true;
      name = lib.mkDefault "catppuccin-mocha";
    };
    automatic = {
      upgrade = lib.mkDefault false;
      cleanup = lib.mkDefault true;
    };
  };

  virtualisation = {
    host = {
      vmware = lib.mkDefault false; # Broken?
      virtualbox = lib.mkDefault true;
      qemu = lib.mkDefault false;
      docker = lib.mkDefault true;
    };
    guest = {
      vmware = lib.mkDefault false;
      qemu = lib.mkDefault false;
    };
  };

  # Hosted / Running services (nixosModules/services)
  services = {
    domain = lib.mkDefault "pontonsecurity.com";
    cloudflare = {
      enable = lib.mkDefault false;
      deviceType = lib.mkDefault "client";
    };
    gitlab.serverIp = lib.mkDefault "100.84.181.70";
    podman.enable = lib.mkDefault false;
    timesketch = {
      enable = lib.mkDefault false;
      bindAddress = lib.mkDefault "127.0.0.1";
      port = lib.mkDefault 5000;
      opensearchMemoryGb = lib.mkDefault 2;
    };
    openrelik.enable = lib.mkDefault false;
    velociraptor = {
      enable = lib.mkDefault false;
      bindAddress = lib.mkDefault "127.0.0.1";
      guiPort = lib.mkDefault 8889;
      frontendPort = lib.mkDefault 8000;
      openFirewall = lib.mkDefault false;
    };
    openssh.enable = lib.mkDefault false;
    mattermost.enable = lib.mkDefault false;
    ollama = {
      enable = lib.mkDefault false;
      # Listens on every interface, but openFirewall stays false — so tailscale0
      # (a trusted interface, see services/tailscale.nix) is the only way in and
      # LAN/public traffic is blocked. Ollama has no authentication of its own.
      host = lib.mkDefault "0.0.0.0";
      loadModels = lib.mkDefault ["gpt-oss:20b"];
      environmentVariables = {
        # Ollama's prompt budget is OLLAMA_CONTEXT_LENGTH minus the caller's
        # max_tokens. Claude Code asks for 16384 output and sends a ~35k-token
        # first turn, so 32768 left a 16386-token budget and silently truncated
        # the system prompt down to its last 16k (n_keep=4) — the model then
        # answered "Ready." to everything. 65536 clears that with headroom.
        OLLAMA_CONTEXT_LENGTH = lib.mkDefault "65536";
        # q8_0 KV halves the cache, so doubling the window above costs no extra
        # VRAM (768 MiB either way). Requires flash attention.
        OLLAMA_FLASH_ATTENTION = lib.mkDefault "1";
        OLLAMA_KV_CACHE_TYPE = lib.mkDefault "q8_0";
      };
    };
    hermes-agent.enable = lib.mkDefault false;
    hermes-agent.browser.enable = lib.mkDefault false;
    hermes-agent.signal.enable = lib.mkDefault false;
    hermes-agent.dashboard.enable = lib.mkDefault false;
    hermes-agent.desktop.enable = lib.mkDefault true;
    hermes-agent.desktop.remoteUrl = lib.mkDefault "http://nix-server:9119";
    ghost.enable = lib.mkDefault false;
    rsshub.enable = lib.mkDefault false;
    n8n.podman.enable = lib.mkDefault false;
    vncDisplay = {
      enable = lib.mkDefault false;
      display = lib.mkDefault 99;
      novncPort = lib.mkDefault 6080;
      geometry = lib.mkDefault "1920x1080";
      windowManager = lib.mkDefault "openbox";
      auth = {
        type = lib.mkDefault "none";
        passwordFile = lib.mkDefault null;
      };
    };
    open-webui.enable = lib.mkDefault false; # UI for local AI
    code-server.enable = lib.mkDefault false; # Web-based VS Code
    tailscaleAutoconnect = {
      enable = lib.mkDefault true;
      authkeyFile = lib.mkIf config.security.sops.enable (lib.mkDefault config.sops.secrets."services/tailscale/auth.key".path); # Needs updating every 90 days (okt 16)
      advertiseExitNode = lib.mkDefault false;
      loginServer = lib.mkDefault "https://login.tailscale.com";
      exitNode = lib.mkDefault "100.84.181.70";
      # exitNode = lib.mkDefault "nix-server";
      exitNodeAllowLanAccess = lib.mkDefault true;
    };
    nas.enable = lib.mkDefault false;
    claudeTeach = {
      enable = lib.mkDefault false;
      root = lib.mkDefault "/mnt/nas/claude-teach";
      port = lib.mkDefault 8088;
    };
    proton-bridge.enable = lib.mkDefault false;
    # T3 Code: web UI for coding agents. Every agent host runs a server; the
    # master (issueQueue.enable) runs the ready-for-agent queue and hands
    # issues to the others over linked environments; issueTriage.enable has it
    # label untriaged issues itself.
    t3code = {
      enable = lib.mkDefault false;
      port = lib.mkDefault 3773;
      connect = lib.mkDefault false;
      autoPull = lib.mkDefault false; # one machine only: checkouts are Syncthing-synced
      settings = lib.mkDefault {}; # shared preferences (`t3 policy settings` paths)
      lockedSettings = lib.mkDefault {};
      theme = lib.mkDefault ../nixosModules/services/t3code/dfirmed.json;
      issueQueue = {
        enable = lib.mkDefault false;
        runtimeMode = lib.mkDefault "full-access";
        model = lib.mkDefault {
          instanceId = "claudeAgent";
          model = "claude-sonnet-5-6";
        };
        projects = lib.mkDefault [];
        machines = lib.mkDefault [{name = "master";}]; # most preferred first
      };
      issueTriage = {
        enable = lib.mkDefault false;
        pollInterval = lib.mkDefault "15 minutes";
        quietMinutes = lib.mkDefault 30;
        runtimeMode = lib.mkDefault "full-access";
        model = lib.mkDefault {
          instanceId = "claudeAgent";
          model = "claude-sonnet-5-6";
        };
        # projects: defaults to the queue's
      };
    };

    syncthing-sync = {
      enable = lib.mkDefault false;
      devices = {
        "Nix-Server" = {
          id = lib.mkDefault "BLUYDNF-PSX5QVQ-Y7KIB6W-R5PNVRU-DVILTCP-5JFF6GY-ZY537VM-BVB3JAG";
          addresses = lib.mkDefault ["tcp://nix-server:22000"];
        };
        "Nix-Workstation" = {
          id = lib.mkDefault "JYSSQ45-2FX47AF-JI6TW6H-GAUZUCP-ZGZTOSV-DEDARIY-ZVNPF3E-LHK7IQB";
          addresses = lib.mkDefault ["tcp://nix-workstation:22000"];
        };
        "Nix-Laptop" = {
          id = lib.mkDefault "S2G22M5-E6ITP5L-ENW6CX6-3LFHMZ4-CN4A5NV-V5KIKCC-YGHR4K3-7WVQJAF";
          addresses = lib.mkDefault ["tcp://nix-laptop:22000"];
        };
        "Nix-Tower" = {
          id = lib.mkDefault "MUNGAUE-QIPK4B2-VRH6XZD-4WMZ2RR-KYJS2IL-CR4CP22-44DM2XR-J442IAF";
          addresses = lib.mkDefault ["tcp://nix-tower:22000"];
        };
      };
    };
  };

  # Allow unfree software
  nixpkgs.config.allowUnfree = lib.mkDefault true;

  # Set your time zone.
  time.timeZone = lib.mkDefault "Europe/Stockholm";

  # Select internationalisation properties.
  i18n.defaultLocale = lib.mkDefault "en_GB.UTF-8";

  # Define a user account.
  users = {
    mutableUsers = lib.mkIf config.security.sops.enable false; # All config, even password, is dedicated by nixconf
    users.${config.username} = {
      isNormalUser = true;
      extraGroups = [
        "sudo"
        "docker"
        "networkmanager"
        "wheel"
      ];
      initialPassword = lib.mkIf (!config.security.sops.enable) "t";
      hashedPasswordFile = lib.mkIf config.security.sops.enable config.sops.secrets."passwords/${config.username}".path;
    };
    users.root.hashedPassword = "$6$hj1dq/o8R3.U36Qh$UBNAolzIrKQZJWUdEgtjLDETjkiBHXPwKRUWxrp801bgw.3u72fDzYtOmd8hz8y/fiz.pUenfIJuImCld1ucB1";
  };

  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = lib.mkDefault "24.05"; # Did you read the comment?
}
