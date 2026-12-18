{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.t3code;
  t3 = lib.getExe cfg.package;

  # Defaults the UI may change (locked = false); limits it may not.
  policy = {
    schemaVersion = 1;
    organization = "NixOS config";
    settings = {
      workflowsEnabled = {
        value = cfg.issueQueue.enable;
        locked = true;
      };
      # Dfirmed rule 8: a usage limit is not a stop, the run resumes when it resets.
      autoResumeLimitedThreads = {
        value = true;
        locked = false;
      };
      # Agent CLIs come from Nix; the update button can't change them.
      enableProviderUpdateChecks = {
        value = false;
        locked = false;
      };
    };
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
    ${builtins.readFile ./issue-queue.ts}
  '';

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

  # Retries while the server starts up; "already exists" counts as done.
  registerProjects = pkgs.writeShellScript "t3code-register-projects" ''
    for p in ${lib.escapeShellArgs (map (q: q.project) cfg.issueQueue.projects)}; do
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
    connect = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Allow T3 Connect (T3's relay for app.t3.codes and the phone apps). Off keeps it Tailscale-only.";
    };
    issueQueue = {
      enable = lib.mkEnableOption "the issue-queue workflow: ready-for-agent issues run one at a time per machine. Enable on the master host only";
      runtimeMode = lib.mkOption {
        type = lib.types.enum ["full-access" "auto" "auto-accept-edits" "approval-required"];
        default = "full-access";
        description = "Permission mode of queued agent threads. Below full-access an unattended run can stall on an approval prompt.";
      };
      model = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {
          instanceId = "claudeAgent";
          model = "claude-opus-5-5";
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

    # Start at boot without a login, so the master can reach this machine.
    # Lets the server, running as this user, set up Tailscale Serve.
    services.tailscale.extraSetFlags = ["--operator=${config.username}"];
    users.users.${config.username}.linger = lib.mkDefault true;

    systemd.user.services.t3code = {
      description = "T3 Code server";
      wantedBy = ["default.target"];
      wants = ["network-online.target"];
      after = ["network-online.target"];
      unitConfig.ConditionUser = config.username;
      restartTriggers = [policyFile queueFile];
      environment = {
        # The agents' CLIs (claude, codex, gh, git) live in the Home Manager profile.
        PATH = lib.mkForce "/etc/profiles/per-user/${config.username}/bin:/run/wrappers/bin:/run/current-system/sw/bin";
        T3CODE_WORKFLOWS = "/etc/t3code/workflows";
      };
      serviceConfig = {
        ExecStart = serve;
        Restart = "on-failure";
        RestartSec = 10;
        # The queue lists issues only for projects the server knows.
        ExecStartPost = lib.mkIf (cfg.issueQueue.enable && cfg.issueQueue.projects != []) "-${registerProjects}";
      };
    };
  };
}
