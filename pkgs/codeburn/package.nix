{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  fetchNpmDeps,
  fetchurl,
}: let
  # Pinned to a litellm release tag instead of `main`. Pinning to `main`
  # causes Nix to silently keep the cached file forever — new prices on
  # upstream's main branch never reach this derivation until the hash
  # changes. Bump `litellmRelease` to a newer https://github.com/BerriAI/litellm
  # release tag and refresh the hash to pick up new model prices.
  litellmRelease = "v1.111.1";
  litellmPricing = fetchurl {
    url = "https://raw.githubusercontent.com/BerriAI/litellm/refs/tags/${litellmRelease}/model_prices_and_context_window.json";
    hash = "sha256-O1gpud9qjTL1rUT47AkAGwwxrIVTc0oWDQ+wupVXOIk=";
  };
in
  buildNpmPackage rec {
    pname = "codeburn";
    version = "0.10.1";

    src = fetchFromGitHub {
      owner = "getagentseal";
      repo = "codeburn";
      rev = "v${version}";
      hash = "sha256-1/AWfMY9MFU2exBpcWOrfylrpsLSelUz3A2LLsQcCkM=";
    };

    npmDepsHash = "sha256-bbpqMiBeI2GbilBJA7E31AKuW8gpXpgS7O++/eO2QSY=";

    # `dash/` is a separate Vite app with its own lockfile, built into
    # dist/dash and served by `codeburn web`. Vendor it so the sandbox never
    # needs the networked `npm install` that upstream's build:dash runs.
    dashNpmDeps = fetchNpmDeps {
      name = "codeburn-dash-npm-deps";
      src = "${src}/dash";
      hash = "sha256-X3gCMw4bxHpfv5zNmZmWAcpiiTViBWjd8OFUHRNbnPY=";
    };

    # `recap/` is the same again: its build writes dist/recap.html, the page
    # that `codeburn recap` serves.
    recapNpmDeps = fetchNpmDeps {
      name = "codeburn-recap-npm-deps";
      src = "${src}/recap";
      hash = "sha256-bNzWkPIfHK5aY1i/k1OiKFKb6DkRNOOR9Bw903SI1Ac=";
    };

    # The build script fetches litellm pricing data from GitHub at build time.
    # Replace it with a version that reads from the pre-fetched local file.
    preBuild = ''
      npmDeps=$dashNpmDeps npmRoot=dash npmConfigHook
      npmDeps=$recapNpmDeps npmRoot=recap npmConfigHook
      substituteInPlace package.json \
        --replace-fail "cd dash && npm ci --no-audit --no-fund --silent && npm run build" "cd dash && npm run build" \
        --replace-fail "cd recap && npm ci --no-audit --no-fund --silent && npm run build" "cd recap && npm run build"

      cp ${litellmPricing} litellm-raw.json
      cat > scripts/bundle-litellm.mjs << 'SCRIPT'
      import { readFileSync, writeFileSync, mkdirSync } from "fs";
      import { dirname, join } from "path";
      import { fileURLToPath } from "url";

      const __dirname = dirname(fileURLToPath(import.meta.url));
      const outPath = join(__dirname, "..", "src", "data", "litellm-snapshot.json");
      const data = JSON.parse(readFileSync(join(__dirname, "..", "litellm-raw.json"), "utf8"));

      const MANUAL_ENTRIES = {
        "MiniMax-M2.7":           [0.3e-6, 1.2e-6, 0.375e-6, 0.06e-6],
        "MiniMax-M2.7-highspeed": [0.6e-6, 2.4e-6, 0.375e-6, 0.06e-6],
      };

      const snapshot = {};
      const entries = Object.entries(data).filter(([k]) => k !== "sample_spec");

      function toVal(entry) {
        const inp = entry.input_cost_per_token;
        const out = entry.output_cost_per_token;
        if (inp == null || out == null) return null;
        return [inp, out, entry.cache_creation_input_token_cost ?? null, entry.cache_read_input_token_cost ?? null];
      }

      for (const [name, entry] of entries) {
        if (name.includes("/")) continue;
        const val = toVal(entry);
        if (val) snapshot[name] = val;
      }

      for (const [name, entry] of entries) {
        if (!name.includes("/")) continue;
        const val = toVal(entry);
        if (!val) continue;
        if (!snapshot[name]) snapshot[name] = val;
        const stripped = name.replace(/^[^/]+\//, "");
        if (stripped !== name && !snapshot[stripped]) snapshot[stripped] = val;
      }

      Object.assign(snapshot, MANUAL_ENTRIES);
      mkdirSync(dirname(outPath), { recursive: true });
      writeFileSync(outPath, JSON.stringify(snapshot));
      SCRIPT
    '';

    meta = with lib; {
      description = "Interactive TUI dashboard for tracking AI coding tool token usage and costs";
      homepage = "https://github.com/getagentseal/codeburn";
      license = licenses.asl20;
      maintainers = [];
      platforms = platforms.linux;
      mainProgram = "codeburn";
    };
  }
