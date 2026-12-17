{
  inputs,
  pkgs,
  lib,
  config,
  osConfig,
  ...
}: let
  cfg = config.importConfig.hyprland;
  qsCfg = cfg.quickshell.serpantinum;

  accentHex = cfg.accentColourHex;

  # Same avatar/lock-screen asset as the v1 fork's quickshell.ilyamiro.lockIcon,
  # kept as an internal default rather than a second mirrored option.
  avatarIcon = ../../../../assets/images/nixos-logo.png;

  # Reimplements the upstream HM module's settings-merge (nix/hm-module.nix)
  # so the activation script below can drop its `if [ ! -e ]` guard — Nix is
  # the sole source of truth for settings.json (decision 12).
  jsonFormat = pkgs.formats.json {};
  templateSettings = builtins.fromJSON (builtins.readFile "${inputs.serpantinum}/config/serpantinum/settings.json");
  userSettings = lib.filterAttrsRecursive (_: v: v != null) config.programs.serpantinum.settings;
  mergedSettings = lib.recursiveUpdate templateSettings userSettings;
  settingsFile = jsonFormat.generate "serpantinum-settings.json" mergedSettings;
  settingsTarget = "${config.xdg.configHome}/serpantinum/settings.json";
  # Hardcoded upstream in scripts/caching.sh as "$HOME/.local/state/serpantinum",
  # not XDG_STATE_HOME-derived — mirror the literal path, not config.xdg.stateHome.
  stateDir = "${config.home.homeDirectory}/.local/state/serpantinum";

  # bin/serpantinum, bin/serpantinumd and singletons/Updater.qml all read the
  # running version from this file and fall back to a hardcoded "2.0.0" when it
  # is absent — which is what the guide's title showed. Upstream's install.sh
  # writes it; nothing does on NixOS, so write it from the derivation's own
  # version and it can never drift from the package.
  versionFile = pkgs.writeText "serpantinum-version" ''
    SERPANTINUM_VERSION=${config.programs.serpantinum.package.version}
  '';
in {
  imports = [inputs.serpantinum.homeManagerModules.default];

  config = lib.mkIf (cfg.enable && qsCfg.enable) {
    # mkOverride 900 sits between mkDefault (1000) and a plain definition
    # (100): serpantinum wins over the mkDefault "rofi"/"hyprshot" in
    # hosts/default.nix, but an explicit per-host override still wins over
    # serpantinum. See migration plan "Why mkOverride 900 and not mkForce" —
    # mkForce here would make hyprpanel/swaync/hyprlock/waybar permanently
    # unreachable the way the v1 fork's quickshell.nix does.
    importConfig.hyprland = {
      panel = lib.mkOverride 900 "serpantinum";
      notifications = lib.mkOverride 900 "serpantinum";
      lockscreen = lib.mkOverride 900 "serpantinum";
      appLauncher = lib.mkOverride 900 "serpantinum";
      screenshot = lib.mkOverride 900 "serpantinum";
    };

    # InfoWidget and the quickactions hardcode font.family: "Font Awesome 6
    # Free Solid" for their icons, but serpantinum only bundles Nerd Fonts —
    # without this the icons fall back to whatever font happens to claim
    # those PUA codepoints, rendering as the wrong glyph.
    home.packages = [pkgs.font-awesome_6];

    programs.serpantinum = {
      enable = true;
      # Built via overlays.default against our nixpkgs 26.05, not
      # self.packages.<system>.default (serpantinum's own pinned unstable).
      # YubiKey-only additions, paired with nixosModules/security/yubikey.nix:
      # the lock screen polls the key on its own PAM stack (0038), and a toast
      # slides up whenever the key flashes for a touch, fed by
      # yubikey-touch-detector (0039 + YubiKeyToast.qml).
      package =
        if osConfig.security.yubikey.enable
        then
          pkgs.serpantinum.overrideAttrs (old: {
            patches =
              old.patches
              ++ lib.optional (cfg.lockscreen == "serpantinum") ../../../../patches/serpantinum/0038-lock-u2f-loop.patch
              ++ [../../../../patches/serpantinum/0039-yubikey-toast-register.patch];
            postPatch =
              old.postPatch
              + ''
                install -Dm644 ${../../../../patches/serpantinum/files/yubikey/YubiKeyToast.qml} \
                  src/quickshell/yubikey/YubiKeyToast.qml
              '';
          })
        else pkgs.serpantinum;

      settings = {
        general = {
          language = "en";
          avatarPath = "${avatarIcon}";
          muteSfx = true;
          weatherUnit = "metric";
          weatherInterval = 15;
          # Same shape scripts/location_manual.sh writes; source = "manual"
          # stops location.sh from overwriting it with an IP-based guess.
          location = {
            inherit (qsCfg.location) city latitude longitude;
            country_name = "Sweden";
            country_code = "SE";
            timezone = "Europe/Stockholm";
            source = "manual";
            updated_at = 0;
          };
          # Edge-hover Quick Actions sidebar.
          quickactions = false;
          # Daily anonymous usage ping to upstream's telemetry endpoint.
          dailyPing = false;
          # The updater can't install on Nix; this also stops its update check.
          autoUpdate = false;
        };

        # Caps Lock toggles threw a popup every time.
        osd.showCapsLock = false;

        # `> cmd` in the launcher shells out through this prefix; upstream
        # defaults it to kitty, which this system does not install.
        launcher.terminalCommand = "${config.terminal} -e";

        bar = {
          position = "top";
          style = "modular"; # LOAD-BEARING — group boxes only render in this style
          width = 100;
          opacity = 100; # matches v1's fully-opaque bar
          time.format = "HH:mm:ss"; # matches the current fork's clock
          # 2.3 added a launcher (search) button beside the menu button; the
          # launcher already has its own keybind.
          menuShowLauncher = false;
          # Must track hyprland.nix's plugin.hyprsplit.num_workspaces — patch 5
          # (WorkspacesFace.qml) uses this to compute each monitor's real
          # workspace-id range (mon_id * workspaceCount + 1 ...).
          workspaceCount = 5;
          # Turns on the per-monitor path patch 5 extends; without it every
          # monitor shows workspaces 1-5.
          workspaces.perMonitorNumbering = true;
          modules = {
            left = ["left" "workspaces" ["media"]];
            center = [["timedate" "weather"]];
            # "tray" (running-app systray) dropped — v1 never showed one.
            # sysmon (cpu/ram/temp) stands alone, left of the kb/wifi/bt/vol/bat group.
            right = ["info" "sysmon" ["kb" "wifi" "bt" "vol" "bat"]];
          };
        };

        theme = {
          fontFamily = "JetBrainsMono Nerd Font";
          borderRadius = 20; # = barHeight/2 -> true capsules
          matugen = false; # true repaints the accent from the wallpaper at runtime
          activePreset = "Mocha";
          # Neutrals + semantic red/green come straight from the active theme;
          # the decorative accent-role keys collapse to the one accent — see
          # docs/serpantinum-v2-migration-plan.md "The accent collapse".
          colors =
            config.palette
            // {
              mauve = accentHex;
              blue = accentHex;
              teal = accentHex;
              sapphire = accentHex;
              peach = accentHex;
              # red / green deliberately left at palette values — semantic, not decorative
            };
        };

        # Bottom-edge app dock. Upstream started pinning Kitty and Files by
        # default in 2.3, so it now shows up with content.
        dock.enabled = false;

        idle.enabled = false;

        notifications = {
          dnd = false;
          position = "top right";
          sound = true;
        };
      };
    };

    # Nix is the source of truth: overwrite settings.json unconditionally on
    # every activation, overriding upstream's `if [ ! -e ]` guard (decision 12).
    #
    # Must run BEFORE reloadSystemd, not just after writeBoundary. Home Manager
    # orders same-priority DAG entries alphabetically, so upstream's
    # `entryAfter ["writeBoundary"]` puts serpantinumSettings *after*
    # reloadSystemd — serpantinumd restarts against the old (or, on first
    # activation, absent) settings.json. singletons/Config.qml watches that path
    # with a FileView whose watch cannot fire for a file that did not exist when
    # the watch was armed, so `Config.dataReady` stays false forever and
    # bar/Bar.qml's `visible: barConfigReady` never flips — the bar silently
    # never appears.
    #
    # first_launch.done is pre-created so scripts/first_launch.sh (spawned by
    # serpantinumd) short-circuits: it otherwise runs the branded Start.qml
    # intro, force-opens the guide, and picks a random wallpaper through
    # serpantinum's own engine, which mpvpaper owns here (decision 7).
    home.activation.serpantinumSettings = lib.mkForce (lib.hm.dag.entryBetween ["reloadSystemd"] ["writeBoundary"] ''
      run mkdir -p ${lib.escapeShellArg (builtins.dirOf settingsTarget)}
      run install -m 0644 ${settingsFile} ${lib.escapeShellArg settingsTarget}
      run mkdir -p ${lib.escapeShellArg stateDir}
      run touch ${lib.escapeShellArg "${stateDir}/first_launch.done"}
      run install -m 0644 ${versionFile} ${lib.escapeShellArg "${stateDir}/version"}
    '');

    # `serpantinumd start` takes an flock on /tmp/serpantinumd.lock and exits 1
    # with "Daemon is already running" when it cannot get it. On a Home Manager
    # switch the incoming instance can reach that flock while the outgoing one
    # still holds it — every child the daemon spawned inherits the lock fd, so
    # the lock outlives the main process by however long the tree takes to die.
    # systemd's defaults then retry five times at 100ms, all of them inside that
    # window, hit StartLimitBurst, and give up for good: the bar never comes
    # back and only a manual `systemctl --user reset-failed` revives it.
    #
    # ExecStartPre waits for the lock instead of racing it, so the first
    # ExecStart already owns it. RestartSec keeps a retry from burning the
    # start limit in one second if something else takes the lock anyway.
    systemd.user.services.serpantinum.Service = {
      ExecStartPre = "${pkgs.util-linux}/bin/flock -w 15 /tmp/serpantinumd.lock true";
      RestartSec = 2;
    };

    # Lock before suspend (lid close, suspend key, `systemctl suspend`), so the
    # machine wakes locked. Serpantinum's own idle daemon has no sleep hook, and
    # its sleep button locks itself — only laptops suspend any other way.
    # inhibit_sleep = 3 holds logind's delay inhibitor until the
    # ext-session-lock is actually up, not just until the command returns.
    services.hypridle = lib.mkIf (osConfig.laptop && cfg.lockscreen == "serpantinum") {
      enable = true;
      settings.general = {
        lock_cmd = "serpantinum lock";
        before_sleep_cmd = "loginctl lock-session";
        after_sleep_cmd = "hyprctl dispatch dpms on";
        inhibit_sleep = 3;
      };
    };

    # v1's SHIFT+S (settings) and SHIFT+D (monitors) have no v2 equivalent —
    # those popups were folded into guide tabs, and Nix is now
    # the settings source of truth (decision 12) — dropped, not repointed.
    # Guarded per-selector (not just qsCfg.enable) so an explicit per-host
    # override — priority 100, beats this module's mkOverride 900 — is honored.
    wayland.windowManager.hyprland.settings.bind =
      [
        "$mainMod SHIFT, C, exec, serpantinum msg toggle calendar"
        "$mainMod SHIFT, N, exec, serpantinum msg toggle network"
        "$mainMod SHIFT, V, exec, serpantinum msg toggle volume"
        "$mainMod SHIFT, M, exec, serpantinum msg toggle music"
        "$mainMod SHIFT, A, exec, serpantinum msg toggle guide"
        # v2 folds battery into the SystemPanel — no standalone battery toggle
        "$mainMod SHIFT, B, exec, serpantinum msg toggle system"
        # Clipboard history — its own window, mutually exclusive with the
        # launcher rather than part of the shared popup stack.
        "$mainMod SHIFT, P, exec, serpantinum msg toggle clipboard"
        # Timer/stopwatch/pomodoro/alarm: upstream's sidebar Timer tab in a
        # window of its own (patch 0042), since the sidebar is switched off.
        "$mainMod SHIFT, T, exec, serpantinum msg toggle timer"
        # System monitor. R for "resources" — S and T were already taken, and
        # SHIFT+B is the SystemPanel sidebar, which is a different thing.
        "$mainMod SHIFT, R, exec, serpantinum msg toggle sysmon"
      ]
      ++ lib.optionals (cfg.notifications == "serpantinum") [
        "$mainMod SHIFT, D, exec, serpantinum msg toggle notifications"
      ]
      ++ lib.optionals (cfg.lockscreen == "serpantinum") [
        "$mainMod, ESCAPE, exec, serpantinum lock"
      ]
      ++ lib.optionals (cfg.screenshot == "serpantinum") [
        ", PRINT, exec, serpantinum screenshot"
      ];
  };
}
