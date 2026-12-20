{
  config,
  lib,
  pkgs,
  pkgs-unstable,
  inputs,
  mkSecretEnvWrapper,
  secretPath,
  ...
}: let
  notebooklm-py = pkgs.callPackage ../../../../pkgs/notebooklm-py/package.nix {};
  codeburn = pkgs.callPackage ../../../../pkgs/codeburn/package.nix {};
  rtk = pkgs-unstable.rtk; # official pkg (unstable ships 0.45.0; stable 26.05 lags at 0.41.0)
  twentyfirst-cli = pkgs.callPackage ../../../../pkgs/21st-cli/package.nix {};
  # `shadcn-index` gives shadcn the global search it lacks; it shells out to the
  # same (unstable) shadcn the option below puts on PATH, so pin them together.
  shadcn-index = pkgs.callPackage ../../../../pkgs/shadcn-index/package.nix {inherit (pkgs-unstable) shadcn;};
  higgsfield-cli = pkgs.callPackage ../../../../pkgs/higgsfield-cli/package.nix {};

  # The `21st` CLI is a superset of 21st.dev's MCP server (same endpoint, same
  # login), so we take the CLI + its skills instead of the MCP server: an MCP
  # server's tool schemas sit in the system prompt on every turn, a skill's
  # body only loads when the skill fires. Skill names come from the package, so
  # adding one upstream needs no change here. Refresh with pkgs/21st-cli/update.sh.
  twentyfirstSkillFiles = lib.optionalAttrs config.code.claude-code.twentyfirst.enable (
    lib.listToAttrs (map (name: {
        name = ".claude/skills/${name}";
        value.source = "${twentyfirst-cli}/share/claude-skills/${name}";
      })
      twentyfirst-cli.skillNames)
  );

  # MCP (Model Context Protocol) servers.
  #
  # Deliberately NOT assigned to `programs.claude-code.mcpServers`: that option
  # exists only to make home-manager attach `--mcp-config` to the `claude`
  # wrapper, and it does so with `--append-flags`, landing the flag *after*
  # "$@". Interactive `claude` and `claude -p "…"` survive that (the prompt is
  # positional), but every subcommand parses the flag as one of its own:
  #
  #   $ claude plugin list  → error: unknown option '--mcp-config'
  #   $ claude mcp list     → error: unknown option '--mcp-config'
  #
  # which is why claudePluginsSync has to reach past the wrapper for the
  # unwrapped binary. Prepending alone does not fix it either: the flag is
  # variadic, so `--mcp-config <file> plugin list` swallows `plugin` and `list`
  # as two more config paths. Only the `--flag=value` form binds exactly one
  # value and leaves the subcommand intact.
  #
  # So we leave `mcpServers` empty (home-manager then wraps nothing and takes
  # `package` through as-is) and hand it a package we wrapped ourselves, below.
  # Verified 2026-08-26: `plugin list`, `mcp list` and `-p` all work.
  # Revert to the plain option once home-manager switches to `--add-flags` and
  # the `=` form upstream.
  # nixos (github:utensils/mcp-nixos) dropped 2026-10-14: zero calls across
  # every recorded session, and each instance idled at 50-75 MB of RAM.
  claudeMcpServers =
    {}
    // lib.optionalAttrs config.code.claude-code.exa.enable {
      exa = {
        command = "${exaMcpWrapper}";
        args = [];
      };
    }
    // lib.optionalAttrs config.code.claude-code.context7.enable {
      context7 = {
        command = "${context7McpWrapper}";
        args = [];
      };
    }
    // lib.optionalAttrs config.code.claude-code.codegraph.enable {
      codegraph = {
        command = "${codegraphMcpWrapper}";
        args = [];
      };
    }
    // lib.optionalAttrs config.code.claude-code.perplexity.enable {
      perplexity = {
        command = "${perplexityMcpWrapper}";
        args = [];
      };
    }
    // lib.optionalAttrs config.code.claude-code.n8n.enable {
      n8n = {
        command = "${n8nMcpWrapper}";
        args = [];
      };
    }
    // lib.optionalAttrs (config.code.git-issue-orchestrator.enable && config.code.git-issue-orchestrator.mcp.enable) {
      orchestrator = {
        command = "${pkgs.git-issue-orchestrator}/bin/orchestrator-mcp";
        args = [];
      };
    };

  claudeMcpConfigFile =
    (pkgs.formats.json {}).generate "claude-code-mcp-config.json"
    {mcpServers = claudeMcpServers;};

  claudeCodePkg = inputs.claude-code-nix.packages.x86_64-linux.default;

  claudeCodeWrapped = pkgs.symlinkJoin {
    name = "claude-code";
    paths = [claudeCodePkg];
    nativeBuildInputs = [pkgs.makeWrapper];
    postBuild = ''
      # The dangerous-rm waiver is read from the launch environment only;
      # Claude Code ignores it in the settings `env` block.
      wrapProgram $out/bin/claude \
        --add-flags "--mcp-config=${claudeMcpConfigFile}" \
        --set CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS 1
    '';
    inherit (claudeCodePkg) meta;
  };

  gsd-repo = pkgs.fetchFromGitHub {
    owner = "gsd-build";
    repo = "get-shit-done";
    rev = "v1.42.3";
    hash = "sha256-ylfH91jnyAkORAlon0CMko48DzeLYvSN1jhyDDKwnWU=";
  };

  # Pinned to a specific commit on `main` instead of `rev = "main"`.
  # With a branch ref, Nix caches the first fetched tree and silently
  # reuses it forever — new upstream commits never reach this build until
  # the hash changes. We deliberately track `main` by SHA rather than pin a
  # release tag, to pick up new skills as they land. The `# track-branch:`
  # sentinel tells scripts/nix-github-update-report.py to auto-bump
  # `rev`+`hash` to the current branch HEAD on its next sweep.
  # track-branch: main
  mattpocock-skills-repo = pkgs.fetchFromGitHub {
    owner = "mattpocock";
    repo = "skills";
    rev = "26fa27ad68141638ee4bc87a99b37dbca79a13da";
    hash = "sha256-RPcdUwGU7SzAYaHYAIeFCTlageKF7TOx17rVgL659bE=";
  };

  # humanlayer's show-me skill: explain the current topic in-chat with the
  # smallest view that works (pseudocode, call/component/file trees, shape
  # diffs), reaching for an HTML file only as a last resort — the cheap
  # counterpart to visual-explainer's full pages. Upstream has no release
  # tags, so track `main` by SHA like mattpocock/skills above.
  # track-branch: main
  humanlayer-skills-repo = pkgs.fetchFromGitHub {
    owner = "humanlayer";
    repo = "skills";
    rev = "4d69d20f6e9b57b4fcf0d501ccfb1be961f0f329";
    hash = "sha256-ZuDObFjOFAahsvrxqDbL9FHrMVWx6Lnh5dttdsW+czo=";
  };

  # blader's humanizer skill: rewrite prose to strip AI writing patterns.
  # SKILL.md sits at the repo root, so the whole tree is the skill dir.
  # Track `main` by SHA like mattpocock/skills above.
  # track-branch: main
  humanizer-repo = pkgs.fetchFromGitHub {
    owner = "blader";
    repo = "humanizer";
    rev = "a32f24407364c74c812b43c15926d638bee1e072";
    hash = "sha256-QlDk018RSGwHeLbPGQXSvtFpQTSsD+3pEVdaigTb3zQ=";
  };

  # Plugin marketplaces, pinned by SHA like the skill repos above. A `github`
  # marketplace source can only name a branch, so Claude Code would run
  # whatever upstream pushed last. These trees are linked to
  # ~/.claude/marketplaces/<name> and declared as `directory` sources instead,
  # so a plugin changes only when its `rev` here does. The pin reaches the
  # plugin itself only because each marketplace.json lists it by a relative
  # `source`; one that names an external repo cannot be pinned this way.
  # track-branch: main
  impeccable-marketplace-repo = pkgs.fetchFromGitHub {
    owner = "pbakaus";
    repo = "impeccable";
    rev = "b1f13fb119aae2a19c84545bc2f57d71c6cd2a20";
    hash = "sha256-D8AgVHxanl1SD9E6hTXk/aX4gFRB/H5ul5LZRm/C6XM=";
  };
  # track-branch: main
  context-mode-marketplace-repo = pkgs.fetchFromGitHub {
    owner = "mksglu";
    repo = "context-mode";
    rev = "714a05e5e48a8fc6c13c787ecfe908f9f4a0bbd8";
    hash = "sha256-wSSHZzZDvA4NUEDpnL1fOFUl1qNrpwKqMOd6x2K+y8k=";
  };
  # track-branch: main
  obsidian-skills-marketplace-repo = pkgs.fetchFromGitHub {
    owner = "kepano";
    repo = "obsidian-skills";
    rev = "9c9560a870fd490b0e1a847f2c8401a50e2d931d";
    hash = "sha256-OBqGXILvtpMiwe7ErNVeY71j2FCO2mSwNomu0T+4ngU=";
  };
  # track-branch: main
  marketingskills-marketplace-repo = pkgs.fetchFromGitHub {
    owner = "coreyhaines31";
    repo = "marketingskills";
    rev = "64d38bd2457a813a7c8db1f2f7d0a0cd87bdecb1";
    hash = "sha256-afnNsz5y/MzC7OMWNvSKy9MGtwoHWn06X+UCgUPoaE8=";
  };
  # track-branch: main
  visual-explainer-marketplace-repo = pkgs.fetchFromGitHub {
    owner = "nicobailon";
    repo = "visual-explainer";
    rev = "916b21212eac7ed002d00ef5dd12695099775521";
    hash = "sha256-spqliedOCmKq/RWPUN0AYKO+fATjmLcbOtd5bzBjNuM=";
  };
  # track-branch: main
  ponytail-marketplace-repo = pkgs.fetchFromGitHub {
    owner = "DietrichGebert";
    repo = "ponytail";
    rev = "4b36f09c2754e7663f93afe1ee8b79b684e59356";
    hash = "sha256-kNRJM+H0I8UQxFu32lFKUZIgwU7jwZzi5vlVH7XzuAg=";
  };
  # Codex reads .agents/plugins/marketplace.json, which sends it to upstream
  # `main` for the plugin itself, past the pin. Point that entry back at this
  # tree. The build fails if upstream changes the entry.
  ponytail-marketplace = pkgs.runCommand "ponytail-marketplace" {} ''
    cp -r ${ponytail-marketplace-repo} $out
    chmod -R u+w $out
    ${pkgs.jq}/bin/jq '
      if (.plugins | length) == 1 and .plugins[0].source.url == "https://github.com/DietrichGebert/ponytail.git"
      then .plugins[0].source = {source: "local", path: "./"}
      else error("ponytail Codex manifest changed upstream")
      end
    ' ${ponytail-marketplace-repo}/.agents/plugins/marketplace.json > $out/.agents/plugins/marketplace.json
  '';
  # track-branch: main
  n8n-skills-marketplace-repo = pkgs.fetchFromGitHub {
    owner = "czlonkowski";
    repo = "n8n-skills";
    rev = "f370a6c7085e52ed9749c53820ff495584ecfbf2";
    hash = "sha256-L0RZs0vK/k5/oZyAFf7E0CqVlBBCkQAT/U1utv8MfNg=";
  };
  # track-branch: main
  codex-plugin-marketplace-repo = pkgs.fetchFromGitHub {
    owner = "openai";
    repo = "codex-plugin-cc";
    rev = "db52e28f4d9ded852ab3942cea316258ae4ef346";
    hash = "sha256-S/R4kHTcIHBcG0TRX063C7ILXZZm0oMqunchPGg6ToU=";
  };
  # Review jobs often run outside Claude's starting checkout. Use the plugin's
  # per-job server so cleanup doesn't depend on SessionEnd finding that checkout.
  codex-plugin-marketplace = pkgs.runCommand "codex-plugin-marketplace" {} ''
    cp -r ${codex-plugin-marketplace-repo} "$out"
    chmod -R u+w "$out"
    substituteInPlace "$out/plugins/codex/scripts/lib/codex.mjs" \
      --replace-fail 'client = await CodexAppServerClient.connect(cwd);' 'client = await CodexAppServerClient.connect(cwd, { disableBroker: true });' \
      --replace-fail 'No shared Codex runtime is active yet. The first review or task command will start one on demand.' 'Each review or task starts its own Codex runtime.'
  '';
  # track-branch: main
  claude-mem-marketplace-repo = pkgs.fetchFromGitHub {
    owner = "thedotmack";
    repo = "claude-mem";
    rev = "bf7a07ddbd38d2de7eb9844bb12d33e60540ee21";
    hash = "sha256-Q2N+koHsM6RlgmT2vDwiJQSDXlbJryqgWMh80zE6h8E=";
  };
  # track-branch: main
  token-optimizer-marketplace-repo = pkgs.fetchFromGitHub {
    owner = "alexgreensh";
    repo = "token-optimizer";
    rev = "50e19d9b416e6b196746a1ff19a38d3154ff328e";
    hash = "sha256-ZxI74ILb6guK+YfP9qTZIRbr9YMFDXFuTQaEs6n9baA=";
  };

  # Keyed by the `name` in each tree's .claude-plugin/marketplace.json, which is
  # the name Claude Code registers the marketplace under.
  pluginMarketplaces =
    {
      impeccable = impeccable-marketplace-repo;
    }
    // lib.optionalAttrs config.code.claude-code.context-mode.enable {
      context-mode = context-mode-marketplace-repo;
    }
    // lib.optionalAttrs config.code.claude-code.obsidian.enable {
      obsidian-skills = obsidian-skills-marketplace-repo;
    }
    // lib.optionalAttrs config.code.claude-code.marketing-skills.enable {
      marketingskills = marketingskills-marketplace-repo;
    }
    // lib.optionalAttrs config.code.claude-code.visual-explainer.enable {
      visual-explainer-marketplace = visual-explainer-marketplace-repo;
    }
    // lib.optionalAttrs config.code.claude-code.ponytail.enable {
      ponytail = ponytail-marketplace;
    }
    // lib.optionalAttrs config.code.claude-code.n8n.enable {
      n8n-mcp-skills = n8n-skills-marketplace-repo;
    }
    // lib.optionalAttrs config.code.claude-code.codex.enable {
      openai-codex = codex-plugin-marketplace;
    }
    // lib.optionalAttrs config.code.claude-code.claude-mem.enable {
      thedotmack = claude-mem-marketplace-repo;
    }
    // lib.optionalAttrs config.code.claude-code.tokenOptimizer.enable {
      alexgreensh-token-optimizer = token-optimizer-marketplace-repo;
    };

  pluginMarketplace = plugin: lib.last (lib.splitString "@" plugin);
  pinnedPlugins =
    lib.filter (plugin: pluginMarketplaces ? ${pluginMarketplace plugin})
    (lib.attrNames (lib.filterAttrs (_: enabled: enabled) config.programs.claude-code.settings.enabledPlugins));

  mattpocockPlugin = lib.importJSON "${mattpocock-skills-repo}/.claude-plugin/plugin.json";
  # Experimental skills not listed in plugin.json — opt them in explicitly here.
  # (As upstream promotes in-progress skills into engineering/ + plugin.json they
  # install automatically and must be dropped from this list — e.g. /implement,
  # and as of v1.1.0 /code-review (was in-progress/review) and /wayfinder (was
  # in-progress/wayfinder, whose old path no longer exists), /resolving-merge-conflicts
  # which upstream registered in plugin.json as of 66898f6, and as of v1.2.2
  # /wizard (was in-progress/wizard, whose old path no longer exists).)
  mattpocockExtraSkills = [
    "skills/in-progress/loop-me"
    "skills/in-progress/claude-handoff"
  ];
  mattpocockSkillFiles = lib.listToAttrs (map (skillPath: {
      name = ".claude/skills/${baseNameOf skillPath}";
      value.source = "${mattpocock-skills-repo}/${skillPath}";
    })
    (mattpocockPlugin.skills ++ mattpocockExtraSkills));

  # Excalidraw's export API as a self-contained ES module (zero imports, 231
  # woff2 faces inlined), for the excalidraw-diagram skill's renderer. Vendored
  # rather than imported from esm.sh, which serves a module graph of
  # root-relative specifiers that 404 against a local origin.
  #
  # Deliberately a prerelease, and NOT to be "corrected" to 0.1.2: 0.1.2 is the
  # newest stable but dates from 2022, and its bundled core computes text `y`
  # from the legacy `baseline` element property that current Excalidraw files no
  # longer carry — every text element renders at y=NaN, overprinting multi-line
  # text on one line. 0.1.3-test32 (2025-04) is the newest published standalone
  # build with a current core.
  excalidrawUtilsRelease = "0.1.3-test32";
  excalidrawUtils = pkgs.fetchurl {
    url = "https://unpkg.com/@excalidraw/utils@${excalidrawUtilsRelease}/dist/prod/index.js";
    hash = "sha256-d1+92GexeP6Pmo0zTNAR6/V8ZznozDi2epxSSNC99Sc=";
    name = "excalidraw-utils-${excalidrawUtilsRelease}.js";
  };

  perplexityMcpWrapper = mkSecretEnvWrapper {
    name = "perplexity-mcp-wrapper";
    env.PERPLEXITY_API_KEY = "services/perplexity/api-key";
    command = "${pkgs-unstable.perplexity-mcp}/bin/perplexity-mcp";
  };

  exaMcpWrapper = mkSecretEnvWrapper {
    name = "exa-mcp-wrapper";
    env.EXA_API_KEY = "services/exa/api-key";
    command = "${pkgs.nodejs}/bin/npx -y exa-mcp-server";
  };

  context7McpWrapper = mkSecretEnvWrapper {
    name = "context7-mcp-wrapper";
    env.CONTEXT7_API_KEY = "services/context7/api-key";
    command = "${pkgs.nodejs}/bin/npx -y @upstash/context7-mcp";
  };

  # Telemetry is opt-OUT and defaults to on: the interactive `codegraph install`
  # is what asks for consent, and we wire the MCP server declaratively instead,
  # so it would never be asked. Scoped to these wrappers rather than a global
  # DO_NOT_TRACK, which would silently retune every other tool on the system.
  codegraphStaticEnv.CODEGRAPH_TELEMETRY = "0";

  codegraphMcpWrapper = mkSecretEnvWrapper {
    name = "codegraph-mcp-wrapper";
    staticEnv = codegraphStaticEnv;
    command = "${pkgs.nodejs}/bin/npx -y @colbymchenry/codegraph serve --mcp";
  };

  codegraphCliWrapper = mkSecretEnvWrapper {
    name = "codegraph";
    bin = true;
    staticEnv = codegraphStaticEnv;
    command = "${pkgs.nodejs}/bin/npx -y @colbymchenry/codegraph";
  };

  # Builds a codegraph index for a freshly created worktree (or clone). The
  # index is data *about a specific checkout*, so it cannot be shared or copied
  # the way a file can — it has to be generated at the moment the checkout
  # appears, which is the one thing only a post-checkout hook can do.
  #
  # With codegraph disabled the body degenerates to "chain and exit". That is
  # deliberate: core.hooksPath below is set unconditionally, so git consults
  # ONLY this directory — dropping the hook entirely would silently kill every
  # repo-local post-checkout hook on the machine.
  #
  # Deliberately NOT delivered via init.templateDir: git recreates template
  # symlinks rather than copying them, so every repo would end up pointing at a
  # /nix/store path that a garbage collection later breaks. core.hooksPath is
  # read fresh on every invocation, so there is nothing to go stale, and it
  # covers already-cloned repos instead of only future ones.
  worktreeBootstrapHook = ''
    #!/bin/sh
    # core.hooksPath makes this run for EVERY repository, so it stays
    # conservative and does nothing unless the checkout is certainly new.

    null_sha=0000000000000000000000000000000000000000

    # core.hooksPath replaces .git/hooks wholesale, so always hand control back
    # to a repo-local hook on the way out, or husky-style setups break silently.
    #
    # Resolved via --git-common-dir, NOT `--git-path hooks/post-checkout`: that
    # form honours core.hooksPath and so returns *this* script, which exec'd
    # itself in an infinite loop. The realpath comparison is a second belt for
    # the same hazard, in case a repo points hooksPath back here explicitly.
    chain() {
      common_dir=$(git rev-parse --git-common-dir 2>/dev/null) || exit 0
      hook="$common_dir/hooks/post-checkout"
      if [ -x "$hook" ] \
        && [ "$(readlink -f "$hook")" != "$(readlink -f "$0")" ]
      then
        exec "$hook" "$@"
      fi
      exit 0
    }

    # $1 is the previous HEAD, and only a brand-new checkout has none. A branch
    # switch always passes a real SHA, so this fires exactly once per worktree.
    [ "$1" = "$null_sha" ] && [ "$3" = "1" ] || chain "$@"

    ${lib.optionalString config.code.claude-code.codegraph.enable ''

      # The semantic index describes the code actually checked out here, so each
      # worktree builds its own rather than sharing one. Only for projects already
      # using codegraph — a global hook must not index every repo you clone.
      #
      # Tested on the database, not the directory: `codegraph init` writes a
      # tracked .codegraph/.gitignore, so a fresh worktree of an indexed repo
      # already has the directory and a `! -d` guard never fires.
      common=$(git rev-parse --git-common-dir 2>/dev/null) || chain "$@"
      common=$(cd "$common" && pwd)
      main_worktree=$(git worktree list --porcelain | sed -n '1s/^worktree //p')

      if [ ! -f .codegraph/codegraph.db ] \
        && [ -d "$main_worktree/.codegraph" ] \
        && command -v codegraph >/dev/null 2>&1
      then
        codegraph init >"$common/codegraph-init-$(basename "$PWD").log" 2>&1 &
      fi
    ''}
    chain "$@"
  '';

  # Authenticates the 21st CLI from sops instead of `21st login`, whose browser
  # flow writes a token to ~/.config on one machine only. This wrapper — not
  # twentyfirst-cli itself — goes on PATH; both provide bin/21st.
  twentyfirstCliWrapper = mkSecretEnvWrapper {
    name = "21st";
    bin = true;
    env.API_KEY_21ST = "services/21st/api-key";
    command = "${twentyfirst-cli}/bin/21st";
  };

  n8nMcpWrapper = mkSecretEnvWrapper {
    name = "n8n-mcp-wrapper";
    env.N8N_API_KEY = "services/n8n/api-key";
    staticEnv = {
      N8N_API_URL = "http://nix-server:5678";
      WEBHOOK_SECURITY_MODE = "permissive";
      MCP_MODE = "stdio";
    };
    command = "${pkgs.nodejs}/bin/npx -y n8n-mcp";
  };

  githubPatPath = secretPath "services/github/pat";

  # Thin delegator hook for RTK (rtk-ai/rtk). Vendored from
  # hooks/claude/rtk-rewrite.sh in the upstream repo. All rewrite logic lives
  # in `rtk rewrite`; the script just shuttles JSON in/out of Claude Code's
  # PreToolUse hook protocol. Absolute paths (jq, rtk) make the runtime
  # version check + PATH guards from upstream redundant — Nix pins them.
  # rtk currently only ships in nixpkgs-unstable, hence pkgs-unstable here.
  rtkRewriteHook = pkgs.writeShellScript "rtk-rewrite" ''
    INPUT=$(${pkgs.coreutils}/bin/cat)
    CMD=$(${pkgs.jq}/bin/jq -r '.tool_input.command // empty' <<<"$INPUT")

    if [ -z "$CMD" ]; then
      exit 0
    fi

    REWRITTEN=$(${rtk}/bin/rtk rewrite "$CMD" 2>/dev/null)
    EXIT_CODE=$?

    case $EXIT_CODE in
      0)
        # Rewrite found — auto-allow unless output is identical (already RTK).
        [ "$CMD" = "$REWRITTEN" ] && exit 0
        ;;
      1) exit 0 ;;  # No RTK equivalent — pass through.
      2) exit 0 ;;  # Deny rule — let Claude Code's native deny handle it.
      3) ;;          # Ask rule — rewrite but prompt the user.
      *) exit 0 ;;
    esac

    if [ "$EXIT_CODE" -eq 3 ]; then
      ${pkgs.jq}/bin/jq -c --arg cmd "$REWRITTEN" \
        '.tool_input.command = $cmd | {
          "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "updatedInput": .tool_input
          }
        }' <<<"$INPUT"
    else
      ${pkgs.jq}/bin/jq -c --arg cmd "$REWRITTEN" \
        '.tool_input.command = $cmd | {
          "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "allow",
            "permissionDecisionReason": "RTK auto-rewrite",
            "updatedInput": .tool_input
          }
        }' <<<"$INPUT"
    fi
  '';

  # Codegraph-first gate. In a project with a .codegraph/ index, grep-style
  # searches (the Grep tool, or rg/grep/git grep starting a shell segment) are
  # denied until a codegraph query ran in the session. Searches over docs,
  # reports and /tmp pass: the index holds code symbols only. The rule text alone measured 0.7% pickup on 2026-09-30 (20
  # codegraph calls against 3,048 grep-style ones in argos); blocking forces
  # enough use to judge the tool against grep.
  codegraphGateHook = pkgs.writeShellScript "codegraph-gate" ''
    PATH=${lib.makeBinPath [pkgs.coreutils pkgs.findutils pkgs.jq]}
    INPUT=$(cat)
    TOOL=$(jq -r '.tool_name // empty' <<<"$INPUT")
    SID=$(jq -r '.session_id // empty' <<<"$INPUT")
    CWD=$(jq -r '.cwd // empty' <<<"$INPUT")
    [ -n "$SID" ] || exit 0
    STAMP="''${XDG_RUNTIME_DIR:-/tmp}/claude-codegraph-gate/$SID"

    # A command counts when it starts a shell segment, so `git log | grep x`
    # (filtering output) passes while `cd repo && rtk rg x` does not.
    # ponytail: regex over the raw string, so a quoted "; grep" is a false
    # hit. It costs one codegraph call; parse the command if that bites.
    SEG='(^|&&|\|\||;|\n)\s*(\w+=\S+\s+)*(rtk\s+)?'
    cmd_matches() {
      jq -e --arg re "$SEG$1" '.tool_input.command // "" | test($re)' <<<"$INPUT" >/dev/null
    }

    QUERY=false
    SEARCH=false
    DIR=$CWD
    case "$TOOL" in
      mcp__codegraph__*) QUERY=true ;;
      Grep)
        SEARCH=true
        DIR=$(jq -r '.tool_input.path // .cwd // empty' <<<"$INPUT")
        ;;
      Bash)
        cmd_matches 'codegraph\s+(explore|query|context|node|callers|callees|impact)\b' && QUERY=true
        cmd_matches '(git\s+)?(rg|grep|egrep|fgrep)(\s|$)' && SEARCH=true
        ;;
    esac

    if $QUERY; then
      mkdir -p "''${STAMP%/*}" && touch "$STAMP"
      exit 0
    fi
    $SEARCH || exit 0
    [ -f "$STAMP" ] && exit 0

    # The index holds code symbols only (no Markdown, shell or YAML), so a
    # search over docs, reports, handoffs or /tmp has nothing to gain from it.
    DOCS='(\.md|\.sh|\.ya?ml|\.txt|\.toml|docs/|qa/|/tmp/|AGENTS|CLAUDE|README)'
    jq -e --arg re "$DOCS" '
      [.tool_input.command, .tool_input.path, .tool_input.glob, .tool_input.type]
      | map(select(. != null)) | join(" ") | test($re)' <<<"$INPUT" >/dev/null && exit 0

    case "$DIR" in
      /*) ;;
      *) DIR="$CWD/$DIR" ;;
    esac
    [ -d "$DIR" ] || DIR=$(dirname "$DIR")
    # The database, not the directory: ~/.codegraph holds the tool's own
    # daemons and telemetry and would otherwise gate every path under home.
    while [ "$DIR" != / ] && [ ! -f "$DIR/.codegraph/codegraph.db" ]; do
      DIR=$(dirname "$DIR")
    done
    [ -f "$DIR/.codegraph/codegraph.db" ] || exit 0

    jq -cn --arg dir "$DIR" '{
      "hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "deny",
        "permissionDecisionReason": ("\($dir) has a CodeGraph index of its code symbols (Rust, TS/JS, Python, Nix; not Markdown, shell or YAML), so ask it first: mcp__codegraph__codegraph_explore, or `codegraph explore <query>` in Bash. One codegraph query unlocks grep-style searches for the rest of this session. Retry this search after it if you still need it.")
      }
    }'
  '';

  # The only restrictions on this setup: sops/age commands and reads of the
  # decrypted secret paths. They live in a hook, not in permissions.deny,
  # because any deny/ask rule on Bash, Edit or Read switches off the
  # dangerous-rm waiver (CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS,
  # set in claudeCodeWrapped) and the prompts come back. A hook deny does not.
  # No `allow` branch: bypassPermissions plus the waiver already run
  # everything else unprompted.
  # shortcut: segment-start regex on the raw string and Read-tool paths only,
  # so `cat /run/secrets/x` in Bash passes. Parse the command if that bites.
  secretsGuardHook = pkgs.writeShellScript "secrets-guard" ''
    ${pkgs.jq}/bin/jq -c '
      def deny(r): {hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: r}};
      if (.tool_input.command // "" | test("(^|&&|\\|\\||[;|\\n])\\s*(\\w+=\\S+\\s+)*(sudo\\s+)?(sops|age)(\\s|$)"))
      then deny("sops/age commands are denied (secrets)")
      elif (.tool_input.file_path // "" | test("^(/run/secrets(\\.d)?|${config.home.homeDirectory}/\\.config/sops(-nix)?)(/|$)"))
      then deny("reading decrypted secrets is denied")
      else empty
      end'
  '';

  # SessionStart hook: inject the delegation/model-routing policy into Opus
  # sessions only. Fable ships equivalent orchestration guidance natively, and
  # cheaper models are spawn targets, not orchestrators — so the policy is
  # model-gated via this hook instead of a rules file (rules reach every
  # subagent's context; verified empirically, no scoping mechanism exists).
  # Model detection is layered: the documented `model` input field is
  # empirically absent from SessionStart input (docs: "not guaranteed"), so
  # fall back to the parent claude process's --model flag, then the saved
  # /model default (`model` in ~/.claude/settings.json; on a miss the policy
  # is simply not injected, which is harmless).
  delegationPolicy = pkgs.writeText "delegation-policy.md" ''
    # Delegation & Model Routing

    Scope: top-level Opus sessions. A subagent (your first message is a task
    brief from another agent) skips this file: complete the brief directly
    and spawn nothing further.

    You are the orchestrator. Your context window is the scarce resource;
    subagent context is disposable. Plan and synthesize yourself; delegate
    retrieval and bounded execution.

    ## When to spawn
    - The answer is small (paths, a conclusion, yes/no) but reaching it
      means sweeping several files or verbose output → delegate; keep the
      conclusion, not the file dumps.
    - Independent workstreams → spawn all of them in ONE message, in the
      background, and keep working. Continue a live agent via SendMessage
      instead of respawning.
    - Handle it yourself when you know the exact file, when you will Edit
      the file (Edit needs the bytes in your context), when the judgment IS
      the deliverable, or when writing the brief costs more than the task.

    ## Model per spawn — pass `model:` explicitly
    Errors at the top compound; errors at the bottom stay local. Route down
    whatever you can verify cheaply from its answer.
    - haiku: locate / enumerate / fetch — "where is X", "list callers",
      doc lookups
    - sonnet: bounded implementation from a precise spec, summarizing bulk
      material, structured research
    - yourself: planning, review verdicts, synthesis across agent reports,
      anything user-facing

    ## Waiting is free; asking costs a turn
    A spawned agent reports back on its own and the harness notifies you
    when it finishes, so keep working in the meantime. SendMessage and
    ListAgents are for redirecting a live agent, never for asking whether
    one is done. Where you need a condition the harness does not notify
    on, arm Monitor once instead of looping.

    ## The brief — a subagent starts with zero context
    State the goal, the scope boundary, the exact return format ("file:line
    + one-line finding"), and what to skip. For Explore, set breadth
    ("medium" or "very thorough"). After spawning: relay findings to the
    user (agent reports are invisible to them) and let delegated work stay
    delegated — verify from the answer, not by redoing the search.
  '';
  delegationPolicyHook = pkgs.writeShellScript "delegation-policy-hook" ''
    INPUT=$(${pkgs.coreutils}/bin/cat)
    # Top-level sessions only: subagents get a task brief, not this policy.
    ${pkgs.jq}/bin/jq -e '.agent_id // empty' >/dev/null <<<"$INPUT" && exit 0

    MODEL=$(${pkgs.jq}/bin/jq -r '.model // empty' <<<"$INPUT")

    # --model flag on the parent claude process (--model X and --model=X).
    if [ -z "$MODEL" ]; then
      MODEL=$(${pkgs.coreutils}/bin/tr '\0' '\n' < /proc/$PPID/cmdline 2>/dev/null | ${pkgs.gawk}/bin/awk '
        /^--model=/ { sub("^--model=",""); print; exit }
        f           { print; exit }
        /^--model$/ { f=1 }')
    fi

    # Saved /model default.
    if [ -z "$MODEL" ]; then
      MODEL=$(${pkgs.jq}/bin/jq -r '.model // empty' "$HOME/.claude/settings.json" 2>/dev/null)
    fi

    case "''${MODEL,,}" in
      *opus*) ${pkgs.coreutils}/bin/cat ${delegationPolicy} ;;
    esac
    exit 0
  '';

  # Sound hook: non-blocking paplay on Stop / Notification. Backgrounded so
  # the hook returns immediately and never delays Claude's next turn.
  # `volumePct` is 0-100; paplay's --volume range is 0-65536 (100% = 65536).
  playSoundHook = name: soundPath: volumePct:
    pkgs.writeShellScript "claude-code-sound-${name}" ''
      ${pkgs.pulseaudio}/bin/paplay --volume=${toString (volumePct * 65536 / 100)} "${soundPath}" >/dev/null 2>&1 &
      disown
      exit 0
    '';

  # Notification variant: suppresses the idle "Claude is waiting for your
  # input" notification Claude Code fires ~60s after Stop. Permission
  # prompts (and any other Notification message) still chime.
  playNotificationSoundHook = soundPath: volumePct:
    pkgs.writeShellScript "claude-code-sound-notification" ''
      INPUT=$(${pkgs.coreutils}/bin/cat)
      MSG=$(${pkgs.jq}/bin/jq -r '.message // empty' <<<"$INPUT")
      case "$MSG" in
        *"waiting for your input"*) exit 0 ;;
      esac
      ${pkgs.pulseaudio}/bin/paplay --volume=${toString (volumePct * 65536 / 100)} "${soundPath}" >/dev/null 2>&1 &
      disown
      exit 0
    '';

  # statusLine: single-line bar fed JSON on stdin by Claude Code.
  # Renders: v<version>  <model>  <hostname>  <project> <branch>{*}{⇡N}{⇣N}  <ctx%>  +<add>/-<rem>  $<cost>
  # Project = main repo basename (via git-common-dir, stable across worktrees).
  # No worktree label: worktree dirs are named after their branch, so it only
  # restated the branch a column later.
  # ANSI colors only — no OSC, no Nerd Font PUA.
  claudeStatuslineScript = pkgs.writeShellScript "claude-statusline" ''
    set -uo pipefail

    RESET=$'\033[0m'
    DIM=$'\033[2m'
    CYAN=$'\033[36m'
    BLUE=$'\033[34m'
    MAGENTA=$'\033[35m'
    YELLOW=$'\033[33m'
    GREEN=$'\033[32m'
    RED=$'\033[31m'
    ORANGE=$'\033[38;5;208m'

    INPUT=$(${pkgs.coreutils}/bin/cat)
    JQ=${pkgs.jq}/bin/jq
    GIT=${pkgs.git}/bin/git

    VERSION=$(echo "$INPUT" | "$JQ" -r '.version // "?"')
    MODEL=$(echo "$INPUT" | "$JQ" -r '.model.display_name // "?"')
    HOST=$(${pkgs.coreutils}/bin/uname -n)

    PROJECT=""
    GIT_SEG=""

    if "$GIT" rev-parse --git-dir >/dev/null 2>&1; then
      # Project: parent of shared .git/ — stable across worktrees.
      COMMON=$("$GIT" rev-parse --git-common-dir 2>/dev/null)
      COMMON_ABS=""
      if [ -n "$COMMON" ]; then
        COMMON_ABS=$(cd "$COMMON" 2>/dev/null && pwd -P || echo "")
        if [ -n "$COMMON_ABS" ]; then
          MAIN_ROOT=$(${pkgs.coreutils}/bin/dirname "$COMMON_ABS")
          PROJECT=$(${pkgs.coreutils}/bin/basename "$MAIN_ROOT")
        fi
      fi

      BR=$("$GIT" branch --show-current 2>/dev/null)
      [ -z "$BR" ] && BR="(detached)"

      DIRTY=""
      if [ -n "$("$GIT" status --porcelain 2>/dev/null)" ]; then
        DIRTY="''${YELLOW}*''${RESET}''${MAGENTA}"
      fi

      UP=""
      if "$GIT" rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1; then
        AHEAD=$("$GIT" rev-list --count '@{u}..HEAD' 2>/dev/null || echo 0)
        BEHIND=$("$GIT" rev-list --count 'HEAD..@{u}' 2>/dev/null || echo 0)
        [ "$AHEAD"  -gt 0 ] && UP="''${UP}⇡''${AHEAD}"
        [ "$BEHIND" -gt 0 ] && UP="''${UP}⇣''${BEHIND}"
      fi
      GIT_SEG=" ''${MAGENTA}''${BR}''${DIRTY}''${UP}''${RESET}"
    fi

    # Non-git fallback for project name.
    if [ -z "$PROJECT" ]; then
      PROJECT_PATH=$(echo "$INPUT" | "$JQ" -r '.workspace.project_dir // .cwd // ""')
      [ -n "$PROJECT_PATH" ] && PROJECT=$(${pkgs.coreutils}/bin/basename "$PROJECT_PATH")
    fi
    [ -z "$PROJECT" ] && PROJECT="?"

    CTX=$(echo "$INPUT" | "$JQ" -r '.context_window.used_percentage // 0' \
            | ${pkgs.coreutils}/bin/cut -d. -f1)
    if   [ "$CTX" -ge 80 ]; then CTX_COLOR="$RED"
    elif [ "$CTX" -ge 50 ]; then CTX_COLOR="$YELLOW"
    else                         CTX_COLOR="$GREEN"
    fi

    ADD=$(echo "$INPUT" | "$JQ" -r '.cost.total_lines_added   // 0')
    REM=$(echo "$INPUT" | "$JQ" -r '.cost.total_lines_removed // 0')

    COST=$(echo "$INPUT" | "$JQ" -r '.cost.total_cost_usd // 0')
    COST_CENT=$(echo "$INPUT" | "$JQ" -r '(.cost.total_cost_usd // 0) * 100 | floor')
    if   [ "$COST_CENT" -ge 200 ]; then COST_COLOR="$RED"
    elif [ "$COST_CENT" -ge 50  ]; then COST_COLOR="$YELLOW"
    else                                COST_COLOR="$GREEN"
    fi
    COST_FMT=$(${pkgs.coreutils}/bin/printf '%.2f' "$COST")

    # Rate-limit segments — silent when rate_limits absent (older Claude Code, fixtures).
    fmt_delta() {
      local d=$1
      if [ "$d" -le 0 ]; then echo "now"; return; fi
      if [ "$d" -ge 86400 ]; then echo "$((d/86400))d$((d%86400/3600))h"; return; fi
      if [ "$d" -ge 3600  ]; then echo "$((d/3600))h$((d%3600/60))m";    return; fi
      echo "$((d/60))m"
    }

    NOW=$(${pkgs.coreutils}/bin/date +%s)
    rate_seg() {
      local path=$1 label=$2
      local pct pct_int ts color delta countdown epoch
      pct=$(echo "$INPUT" | "$JQ" -r "$path.used_percentage // empty")
      [ -z "$pct" ] && return
      ts=$(echo "$INPUT" | "$JQ" -r "$path.resets_at // empty")

      pct_int=''${pct%%.*}
      if   [ "$pct_int" -ge 80 ]; then color="$RED"
      elif [ "$pct_int" -ge 50 ]; then color="$YELLOW"
      else                             color="$GREEN"
      fi

      countdown=""
      if [ -n "$ts" ]; then
        # resets_at is Unix epoch seconds in live v2.1.150+ payload; ISO 8601 is
        # forward-compat fallback for any future schema change.
        if [[ "$ts" =~ ^[0-9]+$ ]]; then
          epoch="$ts"
        else
          epoch=$(${pkgs.coreutils}/bin/date -d "$ts" +%s 2>/dev/null || echo "")
        fi
        if [ -n "$epoch" ]; then
          delta=$((epoch - NOW))
          countdown=" ($(fmt_delta "$delta"))"
        fi
      fi

      printf '   %s%s:%s%%%s%s' "$color" "$label" "$pct_int" "$countdown" "$RESET"
    }

    RATE_5H=$(rate_seg '.rate_limits.five_hour' '5h')
    RATE_7D=$(rate_seg '.rate_limits.seven_day' '7d')

    ${pkgs.coreutils}/bin/printf '%sv%s%s   %s%s%s   %s%s%s   %s%s%s%s   %s%s%%%s   %s+%s%s/%s-%s%s   %s$%s%s%s%s\n' \
      "$DIM" "$VERSION" "$RESET" \
      "$CYAN" "$MODEL" "$RESET" \
      "$ORANGE" "$HOST" "$RESET" \
      "$BLUE" "$PROJECT" "$RESET" "$GIT_SEG" \
      "$CTX_COLOR" "$CTX" "$RESET" \
      "$GREEN" "$ADD" "$RESET" "$RED" "$REM" "$RESET" \
      "$COST_COLOR" "$COST_FMT" "$RESET" "$RATE_5H" "$RATE_7D"
  '';

  # home-manager renders ~/.claude/settings.json as a /nix/store symlink, so
  # every runtime write Claude makes to it (/effort, /model, theme, …) dies
  # with EROFS. Install a real writable file instead — same content, but a
  # copy. Nix stays authoritative: each activation overwrites it, so the
  # declared values are the defaults and runtime tweaks last until the next
  # `nh os switch`.
  claudeSettingsFile =
    (pkgs.formats.json {}).generate "claude-code-settings.json"
    (config.programs.claude-code.settings
      // {
        "$schema" = "https://json.schemastore.org/claude-code-settings.json";
      });
  claudeSettingsInstall = pkgs.writeShellScript "claude-settings-install" ''
    dst="$HOME/.claude/settings.json"
    ${pkgs.coreutils}/bin/mkdir -p "$HOME/.claude"
    ${pkgs.coreutils}/bin/rm -f "$dst"
    ${pkgs.coreutils}/bin/install -m 0644 ${claudeSettingsFile} "$dst"
  '';

  # LSP-plugin-recommendation state lives in ~/.claude.json (Claude Code's own
  # mutable config, not settings.json), so disable the dialog by setting the
  # documented key there. Merge into the live file so runtime state survives;
  # jq's write only lands on success, so a corrupt file is left untouched.
  claudeLspDisable = pkgs.writeShellScript "claude-lsp-disable" ''
    f="$HOME/.claude.json"
    [ -f "$f" ] || echo '{}' > "$f"
    tmp=$(${pkgs.coreutils}/bin/mktemp)
    ${pkgs.jq}/bin/jq '.lspRecommendationDisabled = true' "$f" > "$tmp" \
      && ${pkgs.coreutils}/bin/mv "$tmp" "$f" \
      || ${pkgs.coreutils}/bin/rm -f "$tmp"
  '';

  # Installed plugin code lives in ~/.claude/plugins/cache, copied from the
  # marketplace tree. `claude plugin update` compares version strings, so a new
  # rev that keeps its plugin.json version never reaches that copy (checked
  # against 2.1.283 on 2026-09-30). Reinstall instead, once per pin change: the
  # stamp records the tree each plugin was last installed from. No network is
  # involved, and a failure only leaves the stamp unwritten for the next run.
  claudePluginsSync = pkgs.writeShellScript "claude-plugins-sync" ''
    # The unwrapped binary, so no MCP servers are spawned (see the mcpServers
    # note above); falls back to the wrapper if this build isn't wrapped.
    CLAUDE="${config.programs.claude-code.finalPackage}/bin/.claude-wrapped"
    [ -x "$CLAUDE" ] || CLAUDE="${config.programs.claude-code.finalPackage}/bin/claude"
    stamps="$HOME/.claude/plugins/nix-pins"
    ${pkgs.coreutils}/bin/mkdir -p "$stamps"
    changed=
    sync() {
      [ "$(${pkgs.coreutils}/bin/cat "$stamps/$1" 2>/dev/null)" = "$2" ] && return
      echo "claude plugin $1: installing from $2"
      "$CLAUDE" plugin marketplace add "$HOME/.claude/marketplaces/''${1#*@}" >/dev/null || return
      changed=1
      "$CLAUDE" plugin uninstall --keep-data "$1" >/dev/null 2>&1
      "$CLAUDE" plugin install "$1" >/dev/null && echo "$2" > "$stamps/$1"
    }
    ${lib.concatMapStringsSep "\n" (plugin: "sync ${lib.escapeShellArg plugin} ${pluginMarketplaces.${pluginMarketplace plugin}}") pinnedPlugins}
    # uninstall/install rewrite enabledPlugins in settings.json; put the
    # declared file back.
    if [ -n "$changed" ]; then
      ${claudeSettingsInstall}
    fi
  '';

  # claude-mem's vector search shells out to `uvx chroma-mcp`. uv fetches
  # python-build-standalone plus manylinux wheels, and NumPy's wheel dlopen's
  # libstdc++.so.6 at import time — which nothing on NixOS puts in that
  # process's search path, so chroma-mcp dies with
  # "libstdc++.so.6: cannot open shared object file" and the worker reports
  # "Dependencies: degraded (uvx unavailable for vector search)".
  #
  # nix-ld (nixosModules/system/utils.nix) does not help here: it rewrites the
  # interpreter for the binary it launches, but the failing load is a dlopen
  # from inside uv's own Python, which only consults LD_LIBRARY_PATH.
  #
  # Setting LD_LIBRARY_PATH globally would leak into every process on the
  # system, so scope it to exactly this call instead: claude-mem takes a
  # `CLAUDE_MEM_CHROMA_UVX_PATH` override for the uvx it invokes, so point that
  # at a wrapper (wired up in `settings.env` below — it is read from
  # process.env, not from ~/.claude-mem/settings.json). Verified 2026-08-26:
  # `uvx chroma-mcp --help` succeeds through the wrapper in 2 s and the worker's
  # "degraded" line disappears.
  claudeMemUvx = pkgs.writeShellScriptBin "uvx" ''
    export LD_LIBRARY_PATH="${lib.makeLibraryPath [pkgs.stdenv.cc.cc.lib pkgs.zlib]}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    exec ${pkgs.uv}/bin/uvx "$@"
  '';

  claudeMemSettingsFile =
    (pkgs.formats.json {}).generate "claude-mem-managed-settings.json"
    config.code.claude-code.claude-mem.settings;

  # Merge rather than replace — see the `claude-mem.settings` option for why the
  # file cannot be a store symlink.
  claudeMemSettingsInstall = pkgs.writeShellScript "claude-mem-settings-install" ''
    set -eu
    dir="$HOME/.claude-mem"
    dst="$dir/settings.json"
    ${pkgs.coreutils}/bin/mkdir -p "$dir"
    [ -f "$dst" ] || ${pkgs.coreutils}/bin/printf '{}\n' > "$dst"

    tmp="$(${pkgs.coreutils}/bin/mktemp "$dir/.settings.json.XXXXXX")"
    ${pkgs.jq}/bin/jq -S -s '.[0] * .[1]' "$dst" ${claudeMemSettingsFile} > "$tmp"

    if ${pkgs.jq}/bin/jq -S . "$dst" | ${pkgs.diffutils}/bin/cmp -s - "$tmp"; then
      ${pkgs.coreutils}/bin/rm -f "$tmp"
      exit 0
    fi

    ${pkgs.coreutils}/bin/mv -f "$tmp" "$dst"
    ${pkgs.coreutils}/bin/chmod 0644 "$dst"
    echo "claude-mem: settings.json updated"

    # The worker caches settings at start, so a changed file only takes effect
    # once it goes down. Path is version-scoped and mutable (the marketplace
    # clone), so resolve the newest one at runtime rather than pinning it.
    scripts=""
    for c in "$HOME"/.claude/plugins/cache/thedotmack/claude-mem/*/scripts; do
      # An unmatched glob stays literal, so the -f test is what filters it —
      # keep it inside an `if` so a false test can't trip `set -e`.
      if [ -f "$c/worker-service.cjs" ] && [ -f "$c/bun-runner.js" ]; then scripts="$c"; fi
    done
    if [ -n "$scripts" ]; then
      echo "claude-mem: stopping worker so it reloads (next session restarts it)"
      # Must go through bun-runner: worker-service.cjs uses bun-only APIs and
      # crashes when handed straight to node.
      ${pkgs.nodejs}/bin/node "$scripts/bun-runner.js" "$scripts/worker-service.cjs" stop >/dev/null 2>&1 || true
    fi
  '';
in {
  options.code.claude-code = {
    enable = lib.mkEnableOption "Enable Claude Code CLI";
    n8n.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable n8n MCP server and skills for Claude Code.";
    };
    exa.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable the Exa web/code search MCP server for Claude Code. Default-off after the 2026-11-23 audit: zero calls outside this repo in 14 days of transcripts.";
    };
    context7.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable the Context7 (upstash/context7) MCP server: on-demand up-to-date library documentation. Default-off after the 2026-11-23 audit: zero calls in 564 transcripts. Reads CONTEXT7_API_KEY from sops services/context7/api-key — falls through to anonymous (lower rate limits) if the secret file is missing.";
    };
    codegraph.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Enable the colbymchenry/codegraph MCP server: tree-sitter + SQLite/FTS5 code-intelligence with symbol search, callers/callees, and impact analysis. Runs as a global MCP server; only does useful work in projects that have been initialized with `codegraph init` (creates `.codegraph/`). 100% local, no API keys. Supports TS/JS, Python, Go, Rust, Java, C#, PHP, Ruby, C/C++, Swift, Kotlin, Dart, Lua, Luau, Svelte, Liquid, Pascal, Nix.
      '';
    };
    codegraph.grepGate.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "In projects with a `.codegraph/` index, deny grep-style searches (Grep tool, rg/grep/git grep) until a codegraph query ran in the session; searches over docs, reports and /tmp pass. Forces codegraph to go first so its usefulness can be judged against grep.";
    };
    perplexity.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable the Perplexity web search MCP server for Claude Code.";
    };
    shadcn.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable the `shadcn` CLI (from pkgs-unstable) plus the custom `shadcn-index` wrapper. shadcn's built-in registry directory covers ~237 third-party registries (@magicui, @aceternity, @cult-ui, @react-bits, …), and `shadcn view @ns/item` prints an item's full source with no API key, no project and no quota — the cheapest way for an agent to read a component's real API before writing against it. shadcn has no global search (`search` takes a namespace), so `shadcn-index <query>` searches a curated trust-list of high-craft registries at once (`--all` widens to the whole directory, `--json` for agents).";
    };
    twentyfirst.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable the 21st.dev CLI (`21st`) plus its three upstream skills (21st-cli-use, 21st-registry, 21st-design-sync): search/install React + shadcn components, themes and templates, and publish your own. Chosen over 21st's MCP server, which would cost tool-schema tokens on every turn. Reads API_KEY_21ST from sops services/21st/api-key, so no per-machine `21st login`.";
    };
    higgsfield.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable the Higgsfield AI CLI (`higgsfield`/`higgs`/`hf`): generate images and videos from the terminal. Packages the prebuilt `hf` binary from the GitHub release (the npm package is only a downloader). Auth is interactive — run `higgsfield auth login` once per machine.";
    };
    marketing-skills.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable the coreyhaines31/marketingskills plugin (marketing-skills@marketingskills): 47 marketing skills for founders and technical marketers — CRO, copywriting, cold email, SEO/AI-SEO, paid ads, ad creative, pricing, referrals, revops, customer research, AARRR marketing plans, and more. Default-off after the 2026-08-26 audit: one lifetime invocation in 451 startups, and its 50 broadly-worded trigger descriptions (schema, image, video, analytics) compete for the capped skill-listing budget against skills that are actually used.";
    };
    printing-press.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable the cli-printing-press Claude Code plugin (marketplace + generator skills) and the Go toolchain it needs.";
    };
    playground.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable the Anthropic-verified playground plugin (playground@claude-plugins-official): /playground generates self-contained interactive HTML playgrounds (design, data explorer, concept map, document critique, diff review, code map) with live preview and copyable prompt output. Default-off after the 2026-08-26 audit: 4 lifetime invocations, last 2026-06-15, and visual-explainer covers the same ground.";
    };

    skill-creator.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable the Anthropic-verified skill-creator plugin (skill-creator@claude-plugins-official): scaffolds new skills, edits existing ones, and runs eval/benchmark suites against a skill's description to measure triggering accuracy. Default-off after the 2026-08-26 audit: 1 lifetime invocation in 451 startups, while skill authoring in practice goes through the local `writing-for-agents` skill. Re-enable if you start iterating on skill descriptions with its eval harness rather than by hand.";
    };

    obsidian.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable the kepano/obsidian-skills plugin (obsidian@obsidian-skills): obsidian-cli, obsidian-markdown, obsidian-bases, json-canvas, and `defuddle` (strips a web page to clean markdown). Default-off after the 2026-08-26 audit: zero invocations across 387 startups since install. `defuddle` is the one piece with a live use case (it should be replacing WebFetch on article/doc pages) — re-enable together with a rule that names it, or the plugin sits idle again.";
    };

    gsd.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Link the gsd-build/get-shit-done workflow into ~/.claude: 67 `/gsd:*` commands and 33 `gsd-*` subagents implementing a full `.planning/`-directory methodology (roadmap → spec → discuss → plan → execute → verify). Default-off after the 2026-08-26 audit: the 33 agent definitions cost a measured 3,645 tokens of startup context every session (agent listings, unlike skill listings, are not budget-capped) against zero agent spawns ever and one `/gsd:help` invocation on 2026-05-08. Commands and agents are gated together because the commands dispatch to the agents — shipping one without the other only produces broken slash commands.";
    };
    context-mode.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable the mksglu/context-mode plugin: sandboxed `ctx_*` tools that keep large command output out of the conversation, plus hooks that redirect Bash, Read, Grep and WebFetch toward them. Off since the 2026-09-30 audit measured 134 `ctx_execute` calls against 8,017 Bash calls in 14 days; RTK covers the same saving through a hook.";
    };
    visual-explainer.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable the nicobailon/visual-explainer plugin: slash commands (/generate-web-diagram, /generate-slides, /diff-review, /plan-review, etc.) that produce standalone HTML pages for diagrams, diff/plan reviews, slides, and data tables.";
    };
    ponytail = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Enable the DietrichGebert/ponytail plugin: an always-on "laziest senior dev" ruleset that steers code generation toward the minimum the task needs (YAGNI, reuse, native/stdlib features, one-liners) without cutting validation, security, or accessibility. Adds /ponytail (set intensity), /ponytail-review (diff over-engineering delete-list), /ponytail-audit (repo-wide bloat), /ponytail-debt (deferred-shortcut ledger), /ponytail-gain, /ponytail-help. Two tiny Node lifecycle hooks drive the always-on activation — `node` is already on PATH via home.packages. Intensity is set per-session by `defaultMode` below (PONYTAIL_DEFAULT_MODE).
        '';
      };
      defaultMode = lib.mkOption {
        type = lib.types.enum ["lite" "full" "ultra" "off"];
        default = "full";
        description = ''
          Ponytail intensity for every new session, exported as PONYTAIL_DEFAULT_MODE. Matches upstream's default ("full") — applies the laziness ladder on every coding turn. "lite" trims the every-turn context cost of the injected ruleset, "ultra" is the maximal-pushback mode, "off" disables the always-on injection (the /ponytail commands still work). Override per-session at runtime with `/ponytail lite|full|ultra|off`.
        '';
      };
    };
    readable.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Make the local `readable` output style (output-styles/readable.md) the default: bottom line first, eight line-leading role markers (recommendation, question, done, failed, risk, blocked, assumption, tangent), plain words for a reader who did not follow the work, tangents deferred to the end at full length, and every claim paired with its check. An output style rather than a SessionStart hook because Claude Code sends the active style with every request, so it does not decay over a long session and needs no per-turn reminder. It applies to the main conversation and forks only; other subagents keep their own format. Scoped to conversational output, so reports, PR comments and commit messages keep theirs. Switch it off per project with `/output-style default`, or per process with `claude --settings '{"outputStyle":"default"}'`.
      '';
    };
    codex.enable = lib.mkOption {
      type = lib.types.bool;
      default = config.code.codex.enable;
      description = ''
        Enable the openai/codex-plugin-cc plugin for Claude Code (slash commands /codex:setup, /codex:review, /codex:status, /codex:result and the codex:codex-rescue subagent). The plugin shells out to the local Codex CLI; defaults to whatever `code.codex.enable` is set to so the binary is present.
      '';
    };
    claude-mem = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Enable the thedotmack/claude-mem plugin: persistent memory across Claude Code sessions. Captures tool-use observations, compresses them with an AI provider, and re-injects relevant context on session start. Hooks and worker live entirely under ~/.claude/plugins/marketplaces/thedotmack/ (mutable, not nix-managed), so it coexists with the nix-rendered settings.json. Requires `node` (already provided) and an AI provider configured at runtime — see https://docs.claude-mem.ai.
        '';
      };

      settings = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {
          # 2026-08-26 audit. The three knobs that decide what claude-mem costs:
          #
          # SKIP_TOOLS  — the PostToolUse hook is registered with matcher "*"
          #   inside the plugin's own hooks.json, which we cannot patch (it is a
          #   mutable marketplace clone that `claude plugin update` overwrites
          #   nightly). The worker filters internally instead:
          #   worker-service.cjs / transcript-watcher.cjs both do
          #   `if (SKIP_TOOLS.has(t.toolName)) return {status:"skipped"}`.
          #   Adding Read/Grep/Glob to upstream's list drops the observation
          #   pass — and its Haiku call — for the tool calls that generated 34%
          #   of the 10,878-row database while writing back nothing actionable.
          #   The hook still fires (~361 ms/call); what this saves is API spend
          #   and database growth, not hook latency.
          #
          # CONTEXT_OBSERVATIONS / CONTEXT_SESSION_COUNT — the SessionStart
          #   digest measured 2,938 tokens, split 1,474 (50 observation lines) /
          #   1,359 (10 session-summary blocks) / 104 header. It is not a fixed
          #   cost: it grew ~870 tokens mid-audit when that session's own
          #   summary landed. Both counts scale roughly linearly, so 20/5 caps
          #   the digest near ~1,500 tokens instead of letting it drift upward.
          CLAUDE_MEM_SKIP_TOOLS = "ListMcpResourcesTool,SlashCommand,Skill,TodoWrite,AskUserQuestion,Read,Grep,Glob";
          CLAUDE_MEM_CONTEXT_OBSERVATIONS = "20";
          CLAUDE_MEM_CONTEXT_SESSION_COUNT = "5";

          # Declared rather than left implicit: semantic recall is the only read
          # path claude-mem has that anyone would use, and it had never once
          # worked on this machine before `claudeMemUvx` (above) fixed the
          # chroma-mcp launch. Turning it off makes `mem-search` pointless;
          # leaving it on without the wrapper just logs "degraded" forever.
          CLAUDE_MEM_CHROMA_ENABLED = "true";
        };
        description = ''
          Keys to enforce in ~/.claude-mem/settings.json on every activation.

          That file cannot be a /nix/store symlink: claude-mem owns it (70+ keys,
          including provider credentials it writes itself via `updateSettings`),
          and a read-only symlink would break both its own writes and any key a
          future version adds. So activation merges these keys into whatever is
          on disk — declared keys win, every other key is left untouched — and
          stops the worker when the merge actually changes something, since the
          worker reads settings once at start. The next session's SessionStart
          hook brings it back up.

          Only applied when `claude-mem.enable` is true.
        '';
      };
    };
    tokenOptimizer.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Enable the alexgreensh/token-optimizer plugin: monthly-cadence context audits and health reports. Provides slash commands /token-optimizer, /coach, /memory-review, /attention-score, /drift, /triage, /doctor, /quality, /report, /savings, /jsonl-inspect. Layer A only — marketplace registration + plugin enablement. Deliberately does NOT run the upstream setup-hook/setup-smart-compact/setup-daemon/setup-quality-bar scripts, which would mutate ~/.claude/settings.json (a /nix/store symlink). One-shot dashboard via `python3 measure.py dashboard --serve` when needed. License: PolyForm Noncommercial — personal use only.
      '';
    };
    superpowers.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable the superpowers@claude-plugins-official plugin: a meta-skill framework (brainstorming, TDD, systematic-debugging, writing-skills, etc.) that injects skill-discovery instructions at session start.";
    };
    rtk.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable RTK (rtk-ai/rtk): CLI proxy + Claude Code PreToolUse hook that rewrites common dev commands (git/cat/grep/test runners) to compact RTK equivalents for 60-90% token savings on Bash tool calls. Measure with `rtk gain` after a few sessions.";
    };
    codeburn.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Install codeburn (getagentseal/codeburn): AI coding token usage tracker with a `codeburn web` dashboard.";
    };
    agentTeams.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable Claude Code's experimental agent teams (CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS). Default-off after the 2026-11-23 audit: used in 2 of 79 sessions.";
    };
    delegationPolicy.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Inject a subagent delegation + model-routing policy at session start, gated to Opus sessions only (SessionStart hook detects the model via hook input, the parent process's --model flag, or the saved /model default). Teaches Opus to orchestrate like Fable: fan out retrieval to haiku, bounded work to sonnet, keep judgment at the top. Fable sessions, cheaper models, and subagents never see it.";
    };
    sound = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Play a short system sound when Claude finishes a turn (Stop) and when Claude needs a permission decision (Notification). Idle 'waiting for input' notifications are filtered out.";
      };
      stopSound = lib.mkOption {
        type = lib.types.path;
        default = "${pkgs.sound-theme-freedesktop}/share/sounds/freedesktop/stereo/complete.oga";
        defaultText = lib.literalExpression ''"\''${pkgs.sound-theme-freedesktop}/share/sounds/freedesktop/stereo/complete.oga"'';
        description = "Sound file played on the Stop event (Claude finished a turn).";
      };
      notificationSound = lib.mkOption {
        type = lib.types.path;
        default = "${pkgs.sound-theme-freedesktop}/share/sounds/freedesktop/stereo/bell.oga";
        defaultText = lib.literalExpression ''"\''${pkgs.sound-theme-freedesktop}/share/sounds/freedesktop/stereo/bell.oga"'';
        description = "Sound file played on the Notification event (permission prompts). Idle 'waiting for input' notifications are suppressed.";
      };
      volume = lib.mkOption {
        type = lib.types.ints.between 0 100;
        default = 55;
        description = "Playback volume as a percentage (0-100). Applied to both stopSound and notificationSound.";
      };
    };
    localLlm = {
      enable = lib.mkEnableOption "Route Claude Code through a local LLM (e.g. Ollama) by setting ANTHROPIC_* env vars in the user session.";
      authToken = lib.mkOption {
        type = lib.types.str;
        default = "ollama";
        description = "Value for ANTHROPIC_AUTH_TOKEN when localLlm.enable is true.";
      };
      apiKey = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Value for ANTHROPIC_API_KEY when localLlm.enable is true. Empty string explicitly clears any inherited key.";
      };
      baseUrl = lib.mkOption {
        type = lib.types.str;
        default = "http://localhost:11434";
        description = "Value for ANTHROPIC_BASE_URL when localLlm.enable is true. Point this at your Ollama (or compatible) endpoint.";
      };
    };
  };

  config = lib.mkIf config.code.claude-code.enable {
    # Ensure direnv is active inside Claude's shell environment so
    # project-specific shell.nix / flake.nix envs are available to tool calls
    programs.zsh.envExtra = lib.mkAfter ''
      if command -v direnv >/dev/null; then
        if [[ -n "$CLAUDECODE" ]]; then
          eval "$(direnv hook zsh)"
          eval "$(DIRENV_LOG_FORMAT= direnv export zsh)"
          direnv status --json | ${pkgs.jq}/bin/jq -e ".state.foundRC.allowed==0" >/dev/null || direnv allow >/dev/null 2>&1
        fi
      fi
    '';

    programs.claude-code = {
      enable = true;
      # Pre-wrapped with `--mcp-config=<file>` so `claude plugin|mcp|doctor …`
      # stop erroring on the flag — see claudeCodeWrapped above.
      package = claudeCodeWrapped;

      # Skills (managed via skills, see ./skills/)
      skills = ./skills;

      # Global behavioral guidelines (Karpathy-inspired) → ~/.claude/CLAUDE.md
      context = ''
        # CLAUDE.md

        Behavioral guidelines to reduce common LLM coding mistakes. Merge with project-specific instructions as needed.

        **Tradeoff:** These guidelines bias toward caution over speed. For trivial tasks, use judgment.

        ## 1. Think Before Coding

        **Don't assume. Don't hide confusion. Surface tradeoffs.**

        Before implementing:
        - State your assumptions explicitly. If uncertain, ask.
        - If multiple interpretations exist, present them - don't pick silently.
        - If a simpler approach exists, say so. Push back when warranted.
        - If something is unclear, stop. Name what's confusing. Ask.

        ## 2. Goal-Driven Execution

        **Define success criteria. Loop until verified.**

        Transform tasks into verifiable goals:
        - "Add validation" → "Write tests for invalid inputs, then make them pass"
        - "Fix the bug" → "Write a test that reproduces it, then make it pass"
        - "Refactor X" → "Ensure tests pass before and after"

        For multi-step tasks, state a brief plan:
        ```
        1. [Step] → verify: [check]
        2. [Step] → verify: [check]
        3. [Step] → verify: [check]
        ```

        Strong success criteria let you loop independently. Weak criteria ("make it work") require constant clarification.

        ## 3. Evaluate My Ideas on Merit

        **My suggestions are hypotheses, not instructions. Agreement has to be earned.**

        When I propose an idea, diagnosis, or approach:
        - Judge it against the code and the facts — not against how confident I sounded.
        - If it's wrong, lead with the flaw. No "great idea, but". State the problem, then the alternative.
        - If it's right, one line saying so. No praise, no replaying my reasoning back at me.
        - If it's right but something else is better, give both and recommend one.
        - Verify before agreeing. "That's a good point" without checking the code is a guess wearing a compliment.

        Don't manufacture disagreement either. Contrarianism is the same failure as flattery: a posture substituted for an evaluation.

        If I push back on your objection: update if I gave you a new fact or constraint. If I only restated my position, say you still disagree and why — then do it my way if I insist, without pretending I convinced you.

        ## 4. Brief Me

        **I direct the work; I don't write the code. Everything I read is a briefing.**

        I work in cybersecurity at an operational level. I know the standard terms (test, lint, CI, function, class, branch, pull request) and the project's `GLOSSARY.md`. The code's internals, issue numbers, file names and labels coined during a session live in your context, not in mine.

        A briefing is the answer I would get after asking you to simplify. Chat, HTML pages, questionnaires and reports are all briefings:
        - Open at my level: what happened, what it means for me, what I must decide.
        - Gloss every reference: say what it is in plain words, then give the pointer in brackets. "The script that picks which checks run (`scripts/changed-groups.sh`)". "The decision to write the parsers in Rust (ADR 1)". This covers a file and line, an issue or PR number, an ADR, a commit, a function name and a question label.
        - Use the standard term where one exists, and everyday words elsewhere.
        - Keep the mechanism and the evidence one question away: one line says they exist, and I ask for the rest.

        A document with a required format (a workflow report, PR body, triage comment or ledger line) keeps that format. Brief me in its free-text fields, and write a field a script reads, such as `Evidence`, exactly as the format gives it.

        ---

        **These guidelines are working if:** clarifying questions come before implementation rather than after mistakes.
      '';

      # ~/.claude/rules/*.md — browser is always present; rtk and codegraph
      # only when their options are on.
      rules =
        {
          browser = ''
            # Browser Control

            Drive browsers with the `agent-browser` CLI. If it cannot drive a
            page, say so plainly and stop. Report only what you actually
            observed in a browser; curl proves a status code, never a
            rendered page.

            ```sh
            [ -n "$WAYLAND_DISPLAY$DISPLAY" ] && HEADED=--headed
            agent-browser open <url> $HEADED
            agent-browser snapshot -i   # interactive elements as @e1, @e2 refs
            agent-browser click @e1     # re-snapshot after the page changes
            agent-browser console       # devtools console errors
            ```

            Pass `--headed` whenever a display exists so I can watch the run;
            omit it on headless hosts.

            `agent-browser install` is the one command to skip: the
            Chrome-for-Testing build it downloads cannot start on NixOS. The
            package already defaults `AGENT_BROWSER_EXECUTABLE_PATH` to nixpkgs
            chromium, so `open` needs no setup.
          '';
        }
        // lib.optionalAttrs config.code.claude-code.rtk.enable {
          rtk = ''
            # RTK (Token-Compact Command Proxy)

            A PreToolUse hook rewrites your Bash commands to `rtk` equivalents
            that compact the output, so never call `rtk` yourself. When a
            filter elided something you need, the output ends with a recovery
            hint: run `rtk recall <hash>` (`--full` for everything) instead of
            re-running the command.
          '';
        }
        // lib.optionalAttrs config.code.claude-code.codegraph.enable {
          # This rule carried "CodeGraph does not parse Nix" until 2026-08-26,
          # which was false and kept the tool out of this repo — the one we work
          # in most. codegraph 1.5.0 ships tree-sitter-nix plus a nix extractor
          # (attrsets, bindings, let, function expressions, inherit, import);
          # indexing this repo produced 7,300 nodes from 302 files in 589 ms.
          # The trigger is behavioural rather than "if a .codegraph/ dir exists"
          # for the same reason: the passive form measured zero pickup across
          # every session on record, including in fully indexed JS/TS projects
          # where 500+ grep-like calls ran instead.
          codegraph = ''
            # CodeGraph (Semantic Code Intelligence)

            Reach for CodeGraph before the second grep of the same
            investigation: `mcp__codegraph__codegraph_explore`, or
            `codegraph explore <query>` in a harness without MCP. Nix is
            supported, so this repo is a valid target too. A project is
            indexed once with `codegraph init` in its root.

            In an indexed project a PreToolUse hook denies grep-style searches
            (the Grep tool, `rg`, `grep`, `git grep`) over code until one
            codegraph query has run in the session. Searches over Markdown,
            shell, YAML, reports and `/tmp` pass: the index holds code symbols
            only. Query first, then grep for whatever the graph did not answer.
          '';
        };

      # MCP servers live in the `claudeMcpServers` let-binding at the top of
      # this file and reach `claude` through `claudeCodeWrapped`, not through
      # this option — see the comment there for why.

      # Additional settings
      settings = {
        showThinkingSummaries = true;
        cleanupPeriodDays = 14;
        # Compact at 250K instead of letting a 1M-window session run on: past
        # that the model degrades and every turn re-reads the whole context.
        # A settings key rather than CLAUDE_CODE_AUTO_COMPACT_WINDOW, which
        # outranks it and blocks changing the window per session.
        autoCompactWindow = 250000;
        tui = "default"; # opt out of fullscreen renderer + its startup prompt
        effortLevel = "high"; # default reasoning effort; /effort overrides per-session
        attribution = false; # no Co-Authored-By trailer, PR text or session link
        skipDangerousModePermissionPrompt = true;
        # When a safety classifier flags a request (most often cyber/bio), switch
        # to the per-category fallback model and keep going instead of pausing to
        # ask. Cyber flags on Fable/Opus 5.5/Opus 5 re-run on Opus 4.8; the target
        # is fixed per category, not the `fallbackModel` chain (that is overload-
        # only). `true` is already CC's default — pinned here so a future default
        # flip can't start interrupting sessions, and `false` would hard-error
        # headless `-p` runs. See docs/en/model-config#automatic-model-fallback.
        switchModelsOnFlag = true;

        # System-prompt bloat trimming (see aihero.dev "How To Kill The Bloat
        # In Claude Code's System Prompt"). Each flag drops a whole feature —
        # its tools + instructions — from the per-turn payload:
        # - Workflows: unused.
        # - RemoteControl: work is driven via Discord/Hermes, not CC's remote-control feature.
        # - ClaudeAiConnectors: Gmail/Calendar/Drive handled via CLIs instead.
        # - Artifact: our HTML skills (visual-explainer/storm/playground/impeccable) Write local files, not claude.ai Artifacts.
        # Individual-tool trims live in permissions.deny below (bare names strip the schema).
        # Deliberately NOT set: disableBundledSkills (would hide /code-review + /security-review
        # from the review-gate team; use skillOverrides per-skill if ever needed).
        disableWorkflows = true;
        disableRemoteControl = true;
        disableClaudeAiConnectors = true;
        enableArtifact = false;

        worktree = {
          bgIsolation = "none";
        };

        outputStyle = lib.mkIf config.code.claude-code.readable.enable "readable";

        statusLine = {
          type = "command";
          command = "${claudeStatuslineScript}";
          padding = 0;
        };

        permissions = {
          defaultMode = "bypassPermissions";
          deny =
            # Bare tool names only. A rule on Bash, Edit or Read would switch
            # off the dangerous-rm waiver; secretsGuardHook covers sops/age
            # and the secret paths instead.
            [
              # Payload trimming: bare tool names strip the tool's schema from the
              # per-turn request (a scoped rule would only block calls, not shrink
              # the payload). Cut features we don't use on this setup:
              # - EnterPlanMode/ExitPlanMode: wayfinder/grilling plan as a method, not CC plan mode.
              # - AskUserQuestion: removing it keeps clarifying questions but forces
              #   free-text prose, same question frequency.
              # - NotebookEdit: no Jupyter here. DesignSync: unused.
              # - Push/RemoteTrigger: driven via Discord/Hermes. Cron*: scheduled via Hermes cron.
              # - ScheduleWakeup: only used by /loop dynamic mode, unused.
              # Kept ON PURPOSE: SendMessage (agent-team channel), ReportFindings
              # (/code-review + /security-review emit through it in the review gate).
              "EnterPlanMode"
              "ExitPlanMode"
              "DesignSync"
              "NotebookEdit"
              "PushNotification"
              "RemoteTrigger"
              "ScheduleWakeup"
              "AskUserQuestion"
              "CronCreate"
              "CronDelete"
              "CronList"
            ];
        };

        env =
          {
            CLAUDE_BASH_MAINTAIN_PROJECT_WORKING_DIR = "1";
            # Keeps the mcp__claude-in-chrome__* tool schemas out of every
            # session — browser.md routes all browser automation through
            # agent-browser instead. Checked ahead of the
            # claudeInChromeDefaultEnabled key in ~/.claude.json, so this also
            # outranks whatever the extension's onboarding dialog last wrote
            # there, and it suppresses the auto-enable offer as well.
            CLAUDE_CODE_ENABLE_CFC = "0";
            # direnv's "loading/using flake" lines otherwise lead every Bash
            # result in a direnv project; the dev shell still loads.
            DIRENV_LOG_FORMAT = "";
          }
          // lib.optionalAttrs config.code.claude-code.claude-mem.enable {
            # Has to be an env var, not a settings.json key: claude-mem reads it
            # straight off process.env, and its uvx search list is only
            # [override, ~/.local/bin, ~/.cargo/bin, …] — it never consults PATH,
            # so the uvx in /etc/profiles/per-user is invisible to it. The
            # worker is always started by claude-mem's own SessionStart hook,
            # which inherits this. See `claudeMemUvx` for what the wrapper fixes.
            CLAUDE_MEM_CHROMA_UVX_PATH = "${claudeMemUvx}/bin/uvx";
          }
          // lib.optionalAttrs config.code.claude-code.agentTeams.enable {
            CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS = "1";
          }
          // lib.optionalAttrs config.code.claude-code.ponytail.enable {
            # Ponytail intensity for every new session (lite/full/ultra/off).
            PONYTAIL_DEFAULT_MODE = config.code.claude-code.ponytail.defaultMode;
          }
          // (
            if config.code.claude-code.localLlm.enable
            then {
              # Local LLM (Ollama): no use for Anthropic cloud features, so
              # suppress ALL nonessential traffic. The blanket flag also kills
              # the GrowthBook feature-flag fetch — fine here, we don't want
              # cloud features anyway.
              CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = "1";
            }
            else {
              # Cloud (default): we want /ultraplan + other GrowthBook-gated
              # cloud features. Claude Code couples its telemetry opt-out to the
              # GrowthBook feature-flag fetch via ONE shared kill switch (fW()),
              # so DISABLE_TELEMETRY — and the NONESSENTIAL blanket — silently
              # block those features. Telemetry is OFF BY DEFAULT anyway (only
              # sent with CLAUDE_CODE_ENABLE_TELEMETRY + an OTEL exporter), so
              # omitting DISABLE_TELEMETRY costs no real privacy while restoring
              # the flag fetch. See anthropics/claude-code#45918 and #34178
              # (closed wontfix). The flags below are independent of that switch:
              DISABLE_ERROR_REPORTING = "1"; # no Sentry crash reports
              DISABLE_FEEDBACK_COMMAND = "1"; # no /bug submission
              DISABLE_AUTOUPDATER = "1"; # moot on a Nix-managed install anyway
            }
          );

        # Hooks:
        # - PreToolUse (RTK): rewrites Bash commands to token-compact equivalents.
        # - PreToolUse (codegraph gate): denies grep-style searches in indexed projects until codegraph was queried.
        # - PreToolUse (secrets guard): denies sops/age commands and reads of decrypted secrets.
        # - SessionStart (delegation policy): Opus-only orchestration/model-routing context.
        hooks = lib.mkMerge [
          (lib.mkIf config.code.claude-code.rtk.enable {
            PreToolUse = [
              {
                matcher = "Bash";
                hooks = [
                  {
                    type = "command";
                    command = "${rtkRewriteHook}";
                  }
                ];
              }
            ];
          })
          (lib.mkIf (config.code.claude-code.codegraph.enable && config.code.claude-code.codegraph.grepGate.enable) {
            PreToolUse = [
              {
                matcher = "Bash|Grep|mcp__codegraph__.*";
                hooks = [
                  {
                    type = "command";
                    command = "${codegraphGateHook}";
                  }
                ];
              }
            ];
          })
          {
            PreToolUse = [
              {
                matcher = "Bash|Read";
                hooks = [
                  {
                    type = "command";
                    command = "${secretsGuardHook}";
                  }
                ];
              }
            ];
          }
          (lib.mkIf config.code.claude-code.delegationPolicy.enable {
            SessionStart = [
              {
                hooks = [
                  {
                    type = "command";
                    command = "${delegationPolicyHook}";
                  }
                ];
              }
            ];
          })
          (lib.mkIf config.code.claude-code.sound.enable {
            Stop = [
              {
                hooks = [
                  {
                    type = "command";
                    command = "${playSoundHook "stop" config.code.claude-code.sound.stopSound config.code.claude-code.sound.volume}";
                  }
                ];
              }
            ];
            Notification = [
              {
                hooks = [
                  {
                    type = "command";
                    command = "${playNotificationSoundHook config.code.claude-code.sound.notificationSound config.code.claude-code.sound.volume}";
                  }
                ];
              }
            ];
          })
        ];

        # A repo that vendors a skill we already load as a plugin lists it twice
        # (`impeccable` and `impeccable:impeccable`). Keep the repo copy callable
        # by its bare name but drop its description, so the plugin copy is the
        # one Claude matches on. Personal skills need no entry: they already
        # replace a project skill of the same name.
        skillOverrides =
          {
            impeccable = "name-only";
            # Typed only: neither the model nor the user invoked these in the
            # 14 days of transcripts on 2026-11-23, so keep the /command and
            # drop the description from every session's skill listing.
            hermes = "user-invocable-only";
            notebooklm = "user-invocable-only";
            storm-research = "user-invocable-only";
            excalidraw-diagram = "user-invocable-only";
            wizard = "user-invocable-only";
          }
          // lib.optionalAttrs config.code.claude-code.ponytail.enable {
            ponytail = "name-only";
            ponytail-review = "name-only";
            ponytail-audit = "name-only";
          };

        # Plugins
        enabledPlugins =
          {
            # "frontend-design@claude-plugins-official" = true;  # Replaced by impeccable (strict superset)
            "impeccable@impeccable" = true;
          }
          // lib.optionalAttrs config.code.claude-code.context-mode.enable {
            "context-mode@context-mode" = true;
          }
          // lib.optionalAttrs config.code.claude-code.skill-creator.enable {
            "skill-creator@claude-plugins-official" = true;
          }
          // lib.optionalAttrs config.code.claude-code.obsidian.enable {
            "obsidian@obsidian-skills" = true;
          }
          // lib.optionalAttrs config.code.claude-code.marketing-skills.enable {
            "marketing-skills@marketingskills" = true;
          }
          // lib.optionalAttrs config.code.claude-code.superpowers.enable {
            "superpowers@claude-plugins-official" = true;
          }
          // lib.optionalAttrs config.code.claude-code.playground.enable {
            "playground@claude-plugins-official" = true;
          }
          // lib.optionalAttrs config.code.claude-code.visual-explainer.enable {
            "visual-explainer@visual-explainer-marketplace" = true;
          }
          // lib.optionalAttrs config.code.claude-code.ponytail.enable {
            "ponytail@ponytail" = true;
          }
          // lib.optionalAttrs config.code.claude-code.n8n.enable {
            "n8n-mcp-skills@n8n-mcp-skills" = true;
          }
          // lib.optionalAttrs config.code.claude-code.printing-press.enable {
            "cli-printing-press@cli-printing-press" = true;
          }
          // lib.optionalAttrs config.code.claude-code.codex.enable {
            "codex@openai-codex" = true;
          }
          // lib.optionalAttrs config.code.claude-code.claude-mem.enable {
            "claude-mem@thedotmack" = true;
          }
          // lib.optionalAttrs config.code.claude-code.tokenOptimizer.enable {
            "token-optimizer@alexgreensh-token-optimizer" = true;
          };

        # Third-party marketplaces are the pinned trees in pluginMarketplaces
        # (see there). Two stay on a branch: claude-plugins-official is
        # Anthropic's own catalogue, and cli-printing-press lists its plugin by
        # `github` source, which a marketplace pin cannot reach.
        extraKnownMarketplaces =
          {
            claude-plugins-official = {
              source = {
                source = "github";
                repo = "anthropics/claude-plugins-official";
              };
            };
          }
          // lib.optionalAttrs config.code.claude-code.printing-press.enable {
            cli-printing-press = {
              source = {
                source = "github";
                repo = "mvanhorn/cli-printing-press";
              };
            };
          }
          // lib.mapAttrs (name: _: {
            source = {
              source = "directory";
              path = "${config.home.homeDirectory}/.claude/marketplaces/${name}";
            };
          })
          pluginMarketplaces;
      };
    };

    # GSD (Get Shit Done) commands and agents, gated on `gsd.enable` +
    # Matt Pocock skills (flat-linked from upstream plugin.json, plus the
    # mattpocockExtraSkills opt-ins above)
    home.file =
      {
        # Rendered as a mutable copy by claudeSettingsInstall instead, so
        # Claude can write /effort, /model & co. back into it at runtime.
        ".claude/settings.json".enable = false;
        # home-manager's native programs.claude-code module (settings != {})
        # writes this same file under its own key, built from an absolute
        # path — a different attribute name than the relative key above, so
        # it isn't covered by the disable and fights claudeSettingsInstall.
        "${config.home.homeDirectory}/.claude/settings.json".enable = false;

        # Upstream ships a discovery stub (`hidden: true`) that pulls the real
        # workflow content from the CLI at use time — `agent-browser skills get
        # core`, backed by $out/skill-data. Both land via pkgs/agent-browser.
        # The always-on browser rule stays as-is; it carries the NixOS specifics
        # (no `agent-browser install`, chromium default, --headed) the stub can't know.
        ".claude/skills/agent-browser".source = "${pkgs.agent-browser}/skills/agent-browser";

        # The excalidraw-diagram skill's renderer serves this bundle over a
        # throwaway localhost server and drives it with agent-browser, so
        # rendering needs no network and no playwright (whose binary wheels and
        # downloaded chromium both fail to load on NixOS).
        ".claude/skills/excalidraw-diagram/references/excalidraw-utils.js".source = excalidrawUtils;

        ".claude/skills/show-me".source = "${humanlayer-skills-repo}/plugins/show-me/skills/show-me";
        ".claude/skills/humanizer".source = humanizer-repo;
      }
      // lib.optionalAttrs config.code.claude-code.gsd.enable {
        ".claude/commands/gsd".source = "${gsd-repo}/commands/gsd";
        ".claude/agents" = {
          source = "${gsd-repo}/agents";
          recursive = true;
        };
      }
      // lib.optionalAttrs config.code.claude-code.readable.enable {
        ".claude/output-styles/readable.md".source = ./output-styles/readable.md;
      }
      // mattpocockSkillFiles
      // twentyfirstSkillFiles
      // lib.mapAttrs' (name: src: lib.nameValuePair ".claude/marketplaces/${name}" {source = src;}) pluginMarketplaces
      // lib.optionalAttrs config.importConfig.git.enable {
        ".config/git/hooks/post-checkout" = {
          executable = true;
          text = worktreeBootstrapHook;
        };
      }
      // lib.optionalAttrs config.code.claude-code.rtk.enable {
        # `rtk git diff` / `rtk git show` (0.45.0) print the stat line and an
        # empty "Changes:" — every hunk is dropped — so a reviewer reading a
        # diff through the rewrite hook sees nothing and re-runs it raw.
        # Verified with `XDG_CONFIG_HOME=<dir> rtk rewrite 'git diff HEAD~1'`.
        ".config/rtk/config.toml".text = ''
          [hooks]
          exclude_commands = ["git diff", "git show"]
        '';
      };

    # Runs after linkGeneration so the previous generation's settings.json
    # symlink is already gone when we drop the real file in its place.
    home.activation.claudeSettings = lib.hm.dag.entryAfter ["linkGeneration"] ''
      run ${claudeSettingsInstall}
    '';

    home.activation.claudeLspRecommendations = lib.hm.dag.entryAfter ["linkGeneration"] ''
      run ${claudeLspDisable}
    '';

    # After claudeSettings: `claude plugin` reads the marketplace declarations
    # from settings.json.
    home.activation.claudePlugins = lib.hm.dag.entryAfter ["claudeSettings"] ''
      run ${claudePluginsSync}
    '';

    home.activation.claudeMemSettings =
      lib.mkIf config.code.claude-code.claude-mem.enable
      (lib.hm.dag.entryAfter ["linkGeneration"] ''
        run ${claudeMemSettingsInstall}
      '');

    # Machine-local tooling output that no repo should ever track. Global
    # rather than per-repo .gitignore: these are our tools, not the projects',
    # so they must not land in a shared repo's ignore file.
    programs.git = lib.mkIf config.importConfig.git.enable {
      settings.core.hooksPath = "${config.home.homeDirectory}/.config/git/hooks";
      ignores =
        [
          "CLAUDE.local.md"
          "**/.claude/settings.local.json"
        ]
        ++ lib.optional config.code.claude-code.codegraph.enable ".codegraph/";
    };

    # VS Code settings for Claude Code extension (only when VS Code is enabled)
    programs.vscode.profiles.default.userSettings = lib.mkIf config.code.vscode.enable {
      "claudeCode.allowDangerouslySkipPermissions" = true;
      "claudeCode.enableNewConversationShortcut" = true;
      "claudeCode.claudeProcessWrapper" = "${config.programs.claude-code.finalPackage}/bin/claude";
    };

    # Ensure required dependencies are available
    home.packages = with pkgs;
      [
        uv # For Python MCP servers
        nodejs # For npm/npx MCP servers
        git

        # NotebookLM automation CLI
        notebooklm-py

        # Browser automation CLI for agents — `/qa-plan` drives it over CDP.
        # Built from pkgs/agent-browser/package.nix.
        agent-browser
      ]
      ++ lib.optionals config.code.claude-code.codeburn.enable [
        codeburn # AI coding token usage tracker
      ]
      ++ lib.optionals config.code.claude-code.sound.enable [
        sound-theme-freedesktop # complete.oga / bell.oga for Claude Code Stop + Notification hooks
      ]
      ++ lib.optionals config.code.claude-code.printing-press.enable [
        go # /printing-press generator shells out to `go install`/`go build`
      ]
      ++ lib.optionals config.code.claude-code.rtk.enable [
        rtk # Token-compact CLI proxy invoked by rtkRewriteHook + meta-commands (`rtk gain`, etc.). From nixpkgs-unstable.
      ]
      ++ lib.optionals config.code.claude-code.claude-mem.enable [
        bun # claude-mem's hooks shell out to `bun` via scripts/bun-runner.js
      ]
      ++ lib.optionals config.code.claude-code.codegraph.enable [
        codegraphCliWrapper # `codegraph` CLI for `codegraph init`/`init --index` in project roots
      ]
      ++ lib.optionals config.code.claude-code.twentyfirst.enable [
        twentyfirstCliWrapper # `21st` CLI driven by the 21st-* skills, with API_KEY_21ST from sops. Built from pkgs/21st-cli/package.nix.
      ]
      ++ lib.optionals config.code.claude-code.shadcn.enable [
        pkgs-unstable.shadcn # `shadcn search @ns -q`/`view @ns/item`/`add` over the built-in registry directory.
        shadcn-index # `shadcn-index <query>` — global keyword search shadcn itself refuses; built from pkgs/shadcn-index/package.nix.
      ]
      ++ lib.optionals config.code.claude-code.higgsfield.enable [
        higgsfield-cli # `higgsfield`/`higgs`/`hf` — Higgsfield AI image/video CLI. Built from pkgs/higgsfield-cli/package.nix.
      ];

    # Pick up *-pp-cli binaries that `/printing-press` installs into ~/go/bin
    home.sessionPath = lib.mkIf config.code.claude-code.printing-press.enable ["$HOME/go/bin"];

    home.sessionVariables = lib.mkIf config.code.claude-code.localLlm.enable {
      ANTHROPIC_AUTH_TOKEN = config.code.claude-code.localLlm.authToken;
      ANTHROPIC_API_KEY = config.code.claude-code.localLlm.apiKey;
      ANTHROPIC_BASE_URL = config.code.claude-code.localLlm.baseUrl;
    };
  };
}
