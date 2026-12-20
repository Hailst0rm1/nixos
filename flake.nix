{
  description = "Hailst0rm NixOS Configuration";

  inputs = {
    # ===================== Flakes ===================== #

    # Home Manager manages dot files and user applications
    home-manager = {
      # url = "github:nix-community/home-manager/release-26.05";
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Cosmic DE Alpha for testing
    # nixos-cosmic = {
    #   url = "github:lilyinstarlight/nixos-cosmic";
    #   inputs.nixpkgs.follows = "nixpkgs";
    #   inputs.nixpkgs-stable.follows = "nixpkgs";
    # };

    # Hyprland
    hyprland = {
      # inputs.nixpkgs.follows = "nixpkgs"; # Will only work for unstable
      url = "github:hyprwm/Hyprland";
    };

    # Generators for building isos and VMs
    # nixos-generators = {
    #   url = "github:nix-community/nixos-generators";
    #   inputs.nixpkgs.follows = "nixpkgs";
    # };

    # NixOS official package source
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
    # nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    # Source so that we can use some packages from unstable as well
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";

    # A collection of NixOS modules covering hardware quirks.
    nixos-hardware.url = "github:NixOS/nixos-hardware/master";

    # Stylix is used for theming
    stylix = {
      url = "github:danth/stylix/release-26.05";
      inputs = {
        nixpkgs.follows = "nixpkgs";
      };
    };

    # Declarative disk partitioning
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Zen Browser
    zen-browser = {
      url = "github:youwen5/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    claude-code-nix = {
      url = "github:sadjow/claude-code-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    codex-cli-nix = {
      url = "github:sadjow/codex-cli-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    claude-desktop = {
      url = "github:k3d3/claude-desktop-linux-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Spotify theme
    spicetify-nix = {
      url = "github:Gerg-L/spicetify-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Discord plugins and theme
    nixcord = {
      url = "github:kaylorben/nixcord";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # More vscode extensions
    nix-vscode-extensions = {
      url = "github:nix-community/nix-vscode-extensions";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Secrets management
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # uv2nix stack — builds hermes-agent's Python env from upstream's uv.lock
    # (deterministic, replaces the old drifting `pip download` FOD).
    pyproject-nix = {
      url = "github:pyproject-nix/pyproject.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    uv2nix = {
      url = "github:pyproject-nix/uv2nix";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    pyproject-build-systems = {
      url = "github:pyproject-nix/build-system-pkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.uv2nix.follows = "uv2nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Quickshell desktop shell; flake.lock pins the rev (tracks main past v2.3.0)
    serpantinum = {
      url = "github:ilyamiro/serpantinum";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Private DFIR tool (Rust/egui), fetched over SSH; flake.lock pins the rev
    isochron = {
      url = "git+ssh://git@github-dfirmed/Dfirmed/isochron";
      flake = false;
    };

    # Private DFIR tool (Rust/egui, pcap analysis), fetched over SSH; flake.lock pins the rev
    lynkeus = {
      url = "git+ssh://git@github-dfirmed/Dfirmed/lynkeus";
      flake = false;
    };

    # Shared T3 workflows. The lock pins the reviewed implementation.
    workflow = {
      url = "git+ssh://git@github-dfirmed/Dfirmed/workflow?ref=main";
      flake = false;
    };

    # Private agent orchestrator (Rust/egui), fetched over SSH; flake.lock pins the rev
    git-issue-orchestrator = {
      url = "git+ssh://git@github-dfirmed/Dfirmed/git_issue_orchestrator";
      flake = false;
    };
  };

  outputs = inputs @ {self, ...}: let
    # Generator functions for Machines and VMs
    myLib = import ./lib/generators.nix {inherit inputs;};
  in
    with myLib; {
      # ===================== DevShells (nix develop) ===================== #

      devShells.x86_64-linux = import ./shell.nix {pkgs = inputs.nixpkgs.legacyPackages.x86_64-linux;};

      # ===================== Physical Machines ===================== #

      nixosConfigurations = {
        Nix-Workstation = mkSystem {hostname = "Nix-Workstation";};
        Nix-Laptop = mkSystem {hostname = "Nix-Laptop";};
        Nix-ExtDisk = mkSystem {hostname = "Nix-ExtDisk";};
        Nix-Minimal = mkSystem {hostname = "Nix-Minimal";};
        Nix-Installer = mkSystem {hostname = "Nix-Installer";};
        Nix-Server = mkSystem {hostname = "Nix-Server";};
        Nix-Tower = mkSystem {hostname = "Nix-Tower";};
        Nix-Cloud = mkSystem {hostname = "Nix-Cloud";};
      };

      # ===================== VM:s + ISO ===================== #

      packages.x86_64-linux = let
        pkgs = inputs.nixpkgs.legacyPackages.x86_64-linux;
        hermes-agent = pkgs.callPackage ./pkgs/hermes-agent/package.nix {
          inherit (inputs) uv2nix pyproject-nix pyproject-build-systems;
        };
      in {
        # Hermes agent + native desktop client. Exposed for build verification
        # (`nix build .#hermes-agent .#hermes-desktop`); the systems consume
        # them through the auto-loaded overlays.
        inherit hermes-agent;
        hermes-desktop = pkgs.callPackage ./pkgs/hermes-desktop/package.nix {
          inherit hermes-agent;
        };
        git-issue-orchestrator = pkgs.callPackage ./pkgs/git-issue-orchestrator/package.nix {
          src = inputs.git-issue-orchestrator;
        };

        # Experimental VM for redteaming
        # h4kn1x = mkImage {
        #   inherit system nixos-dir username;
        #   hostname = "h4kn1x";
        #   desktop = "xfce+i3";
        #   format = "vmware";
        #   diskSize = builtins.toString (50 * 1024);
        # };

        # # .iso for Yubikey and GPG key setup on air gapped host.
        # crypt0n1x = mkImage {
        #   inherit system nixos-dir username;
        #   hostname = "crypt0n1x";
        #   desktop = "none+i3";
        #   format = "iso";
        #   diskSize = "auto";
        # };

        # # Custom installer
        # st4ll1x = mkImage {
        #   inherit system nixos-dir username;
        #   hostname = "st4ll1x";
        #   desktop = "none+i3";
        #   format = "iso";
        #   diskSize = "auto";
        # };
        # # Custom installer
        # k1t = mkImage {
        #   inherit system nixos-dir username;
        #   hostname = "k1t";
        #   desktop = "none";
        #   format = "vmware";
        #   diskSize = builtins.toString (50 * 1024);
        # };
      };
    };
}
