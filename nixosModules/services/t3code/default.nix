{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.t3code;
  t3 = lib.getExe cfg.package;

  # Policy settings are `t3 policy settings` paths. `settings` are defaults:
  # they fill what a machine hasn't saved, and the UI may change them there.
  # Locked values hold on every machine and the UI can't change them.
  default = value: {
    inherit value;
    locked = false;
  };
  lock = value: {
    inherit value;
    locked = true;
  };
  policy = {
    schemaVersion = 1;
    organization = "NixOS config";
    settings =
      lib.mapAttrs (_: default) cfg.settings
      // lib.mapAttrs (_: lock) cfg.lockedSettings
      // {
        # On where the queue or triage runs, but left switchable: Settings > Labs > Workflows pauses both.
        workflowsEnabled =
          if cfg.issueQueue.enable || cfg.issueTriage.enable
          then default true
          else lock false;
        # Shared checkouts are Syncthing-synced: two machines pulling at once
        # write conflicting .git files, so one machine pulls for all.
        defaultAutoPull = lock cfg.autoPull;
        # The Dfirmed workflow squash-merges and reads conventional commits.
        pullRequestMergeMethod = lock "squash";
        "sourceControlWritingStyle.mode" = lock "repo_conventions";
      }
      # Agents here run with full access: a new device signed into the Connect
      # account still needs a code approved from a device you already trust.
      // lib.optionalAttrs cfg.connect {requireConnectDeviceApproval = lock true;};
    limits = {
      telemetry = false;
      connect = cfg.connect;
      updates.mode = "off"; # Nix updates T3 Code
    };
  };

  # `t3 policy check` at build time: T3 Code refuses to start on an invalid policy.
  policyFile = pkgs.runCommand "t3code-policy.json" {} ''
    cp ${pkgs.writeText "policy.json" (builtins.toJSON policy)} $out
    HOME=$TMPDIR ${t3} policy check $out
  '';

  queueFile = pkgs.writeText "issue-queue.ts" ''
    const MACHINES = ${builtins.toJSON cfg.issueQueue.machines};
    const QUEUES = ${builtins.toJSON cfg.issueQueue.projects};
    const RUNTIME_MODE = ${builtins.toJSON cfg.issueQueue.runtimeMode};
    const MODEL = ${builtins.toJSON cfg.issueQueue.model};
    const T3_BIN = ${builtins.toJSON t3};
    const POLL_INTERVAL = ${builtins.toJSON cfg.issueQueue.pollInterval};
    ${builtins.readFile "${inputs.workflow}/templates/t3/workflows/issue-queue.ts"}
  '';

  triageFile = pkgs.writeText "issue-triage.ts" ''
    const PROJECTS = ${builtins.toJSON cfg.issueTriage.projects};
    const RUNTIME_MODE = ${builtins.toJSON cfg.issueTriage.runtimeMode};
    const MODEL = ${builtins.toJSON cfg.issueTriage.model};
    const POLL_INTERVAL = ${builtins.toJSON cfg.issueTriage.pollInterval};
    const QUIET_MINUTES = ${builtins.toJSON cfg.issueTriage.quietMinutes};
    ${builtins.readFile "${inputs.workflow}/templates/t3/workflows/issue-triage.ts"}
  '';

  restartTriggers = [policyFile queueFile] ++ lib.optional cfg.issueTriage.enable triageFile;

  # The workflows list issues only for projects the server knows.
  workflowProjects = lib.unique (
    lib.optionals cfg.issueQueue.enable (map (q: q.project) cfg.issueQueue.projects)
    ++ lib.optionals cfg.issueTriage.enable cfg.issueTriage.projects
  );

  # Listen on localhost only; Tailscale Serve publishes it as
  # https://<host>.<tailnet>.ts.net, so nothing plain-HTTP faces the network.
  # Waits for tailscaled, since Serve needs it up.
  serve = pkgs.writeShellScript "t3code-serve" ''
    for _ in $(seq 60); do
      ${lib.getExe config.services.tailscale.package} ip -4 >/dev/null 2>&1 && break
      sleep 5
    done
    exec ${t3} serve --host 127.0.0.1 --port ${toString cfg.port} --tailscale-serve
  '';

  # Publishes the theme on every start; makes it the environment theme only
  # while this machine has none, so a theme picked in the UI stays.
  publishTheme = pkgs.writeShellScript "t3code-theme" ''
    dir="$HOME/.t3/userdata"
    install -Dm644 ${cfg.theme} "$dir/themes/${themeId}.json"
    grep -qs '"defaultTheme"' "$dir/settings.json" || ${t3} theme set ${themeId}
  '';
  themeId = lib.removeSuffix ".json" (baseNameOf cfg.theme);

  # Retries while the server starts up; "already exists" counts as done.
  registerProjects = pkgs.writeShellScript "t3code-register-projects" ''
    for p in ${lib.escapeShellArgs workflowProjects}; do
      for _ in $(seq 20); do
        out=$(${t3} project add "$p" 2>&1) && break
        case "$out" in *ProjectAlreadyExists*) break ;; esac
        sleep 2
      done
    done
  '';
in {
  options.services.t3code = {
    enable = lib.mkEnableOption "the T3 Code server (web UI for coding agents) as a user service";
    package = lib.mkPackageOption pkgs "t3code-cli" {};
    port = lib.mkOption {
      type = lib.types.port;
      default = 3773;
      description = "Local port the server listens on (127.0.0.1); Tailscale Serve publishes it over HTTPS on port 443.";
    };
    autoPull = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Fast-forward clean checkouts automatically. Enable on one machine only: checkouts are Syncthing-synced.";
    };
    settings = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      default = {};
      description = "Preferences shared by every machine, keyed by `t3 policy settings` path. Defaults: they fill what a machine hasn't saved, and its UI may change them.";
    };
    lockedSettings = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      default = {};
      description = "Settings held on every machine, keyed by `t3 policy settings` path; the UI can't change them. Lock `worktreeCleanup` along with any `storageCleanup.worktree*` path.";
    };
    theme = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Theme JSON published on every start; its file name is its id. It becomes the theme where none is set.";
    };
    connect = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Allow T3 Connect (T3's relay for app.t3.codes and the phone apps). Off keeps it Tailscale-only.";
    };
    issueQueue = {
      enable = lib.mkEnableOption "the issue-queue workflow: ready-for-agent issues run one at a time per machine. Enable on the master host only";
      pollInterval = lib.mkOption {
        type = lib.types.nonEmptyStr;
        default = "2 minutes";
        description = "How often T3 checks for eligible issues.";
      };
      runtimeMode = lib.mkOption {
        type = lib.types.enum ["full-access" "auto" "auto-accept-edits" "approval-required"];
        default = "full-access";
        description = "Permission mode of queued agent threads. Below full-access an unattended run can stall on an approval prompt.";
      };
      model = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {
          instanceId = "claudeAgent";
          model = "claude-sonnet-5-6";
        };
        description = "Agent that runs each issue: a provider instance id and one of its model slugs (`t3 thread start --help`).";
      };
      projects = lib.mkOption {
        type = lib.types.listOf (lib.types.submodule {
          options = {
            project = lib.mkOption {
              type = lib.types.str;
              description = "Absolute path of the repository. It must be checked out at this path on the master and on the machine that runs it.";
            };
            machines = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = map (m: m.name) cfg.issueQueue.machines;
              description = "Names from issueQueue.machines that may run this project's issues, most preferred first. An issue labelled `host:<name>` runs only there.";
            };
          };
        });
        default = [];
        description = "Repositories whose ready-for-agent issues the queue picks up.";
      };
      machines = lib.mkOption {
        type = lib.types.listOf (lib.types.submodule {
          options = {
            name = lib.mkOption {
              type = lib.types.str;
              description = "Short name, used in projects.*.machines and in `host:<name>` issue labels.";
            };
            environment = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Linked environment id (`t3 environment list` on the master); null is the master itself.";
            };
          };
        });
        default = [{name = "master";}];
        description = "Machines that run queued issues, one at a time each. A machine that is offline is skipped.";
      };
    };
    issueTriage = {
      enable = lib.mkEnableOption "the issue-triage workflow: an agent on this machine labels issues nobody has triaged, one at a time. Enable on the master host only";
      pollInterval = lib.mkOption {
        type = lib.types.nonEmptyStr;
        default = "15 minutes";
        description = "How often T3 checks for untriaged issues. The check itself uses no agent.";
      };
      quietMinutes = lib.mkOption {
        type = lib.types.ints.unsigned;
        default = 30;
        description = "Minutes an issue must go unchanged before it is triaged, so one still being written is left alone.";
      };
      runtimeMode = lib.mkOption {
        type = lib.types.enum ["full-access" "auto" "auto-accept-edits" "approval-required"];
        default = "full-access";
        description = "Permission mode of triage threads. Below full-access an unattended run can stall on an approval prompt.";
      };
      model = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {
          instanceId = "claudeAgent";
          model = "claude-sonnet-5-6";
        };
        description = "Agent that triages each issue: a provider instance id and one of its model slugs (`t3 thread start --help`).";
      };
      projects = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = map (q: q.project) cfg.issueQueue.projects;
        defaultText = lib.literalExpression "the projects in issueQueue.projects";
        description = "Absolute paths of the repositories to triage, each checked out on this machine.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions =
      map (q: {
        assertion = lib.all (n: lib.elem n (map (m: m.name) cfg.issueQueue.machines)) q.machines;
        message = "services.t3code.issueQueue.projects: ${q.project} names a machine missing from issueQueue.machines.";
      })
      cfg.issueQueue.projects;
    environment.systemPackages = [cfg.package];
    environment.etc."t3code/policy.json".source = policyFile;
    environment.etc."t3code/workflows/issue-queue.ts" = lib.mkIf cfg.issueQueue.enable {source = queueFile;};
    environment.etc."t3code/workflows/issue-triage.ts" = lib.mkIf cfg.issueTriage.enable {source = triageFile;};

    # Start at boot without a login, so the master can reach this machine.
    # T3's browser downloads a prebuilt headless Chromium; nix-ld gives it the
    # libraries `sudo t3 browser setup` would install with apt.
    programs.nix-ld.libraries = with pkgs; [
      glib
      nspr
      nss
      atk
      at-spi2-atk
      at-spi2-core
      dbus
      expat
      libgbm
      libxkbcommon
      systemd # libudev
      alsa-lib
      libx11
      libxcomposite
      libxdamage
      libxext
      libxfixes
      libxrandr
      libxcb
    ];

    # Lets the server, running as this user, set up Tailscale Serve.
    services.tailscale.extraSetFlags = ["--operator=${config.username}"];
    users.users.${config.username}.linger = lib.mkDefault true;

    # A switch never restarts user services, so the user unit's restartTriggers
    # alone would leave the server on the old policy and queue until a reboot.
    systemd.services.t3code-restart = {
      description = "Restart the T3 Code server when its policy or workflows change";
      wantedBy = ["multi-user.target"];
      inherit restartTriggers;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      # Fails harmlessly at boot, before the user's service manager runs.
      script = "${pkgs.systemd}/bin/systemctl --user -M ${config.username}@ try-restart t3code.service || true";
    };

    systemd.user.services.t3code = {
      description = "T3 Code server";
      wantedBy = ["default.target"];
      wants = ["network-online.target"];
      after = ["network-online.target"];
      unitConfig.ConditionUser = config.username;
      inherit restartTriggers;
      environment = {
        # The agents' CLIs (claude, codex, gh, git) live in the Home Manager profile.
        PATH = lib.mkForce "/etc/profiles/per-user/${config.username}/bin:/run/wrappers/bin:/run/current-system/sw/bin";
        T3CODE_WORKFLOWS = "/etc/t3code/workflows";
      };
      serviceConfig = {
        ExecStartPre = lib.mkIf (cfg.theme != null) "-${publishTheme}";
        ExecStart = serve;
        Restart = "on-failure";
        RestartSec = 10;
        ExecStartPost = lib.mkIf (workflowProjects != []) "-${registerProjects}";
      };
    };
  };
}
