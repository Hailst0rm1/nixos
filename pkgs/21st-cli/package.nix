{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  nodejs,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "21st-cli";
  version = "1.19.12";

  # Published only as a bundled npm tarball — package.json has `repository:
  # null` and no GitHub mirror exists, so there is nothing to fetchFromGitHub.
  # The npm URL carries the version, so this pin is honest.
  src = fetchurl {
    url = "https://registry.npmjs.org/@21st-dev/cli/-/cli-${finalAttrs.version}.tgz";
    hash = "sha256-saTd4n4pw1T3gnLKlk5LPIglsi0qTnQvJPnn2aaobwI=";
  };

  # `21st install-skill` fetches these three markdown files from 21st.dev at
  # runtime and writes them into ~/.claude/skills — imperative, and invisible
  # to Home Manager. Fetch them at build time instead so they are just files in
  # the store that HM can link.
  #
  # The URLs are UNVERSIONED: upstream edits a skill in place. A fixed hash
  # therefore freezes the content forever (Nix reuses the FOD's cached store
  # path and never re-fetches). `./update.sh` re-prefetches all four hashes —
  # run it to pull upstream edits. Do NOT drop the hashes to "make it dynamic";
  # that is not a thing Nix can do.

  nativeBuildInputs = [makeWrapper];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    # Since 1.18.0 index.js imports sibling code-split chunks; ship all of dist/.
    mkdir -p "$out/lib"
    cp -r dist "$out/lib/21st"
    # `21st add` shells out to `npx shadcn@latest add`, so npx must be on PATH.
    makeWrapper ${lib.getExe nodejs} "$out/bin/21st" \
      --add-flags "$out/lib/21st/index.js" \
      --prefix PATH : ${lib.makeBinPath [nodejs]}

    ${lib.concatMapStringsSep "\n" (name: ''
        install -Dm644 ${finalAttrs.passthru.skillSources.${name}} \
          "$out/share/claude-skills/${name}/SKILL.md"
      '')
      finalAttrs.passthru.skillNames}

    runHook postInstall
  '';

  passthru = {
    skillNames = ["21st-cli-use" "21st-registry" "21st-design-sync" "21st-ai"];

    skillSources = {
      "21st-cli-use" = fetchurl {
        url = "https://21st.dev/skills/21st-cli-use.md";
        hash = "sha256-tMzT/YXJGVZc4Sg6XixN6pH0XyXRRjKmI+YaGkQQ3ic=";
      };
      # 21st-cli-use delegates the generate/iterate flow to this skill.
      "21st-ai" = fetchurl {
        url = "https://21st.dev/skills/21st-ai.md";
        hash = "sha256-LnPZ7mD5bNUmV8WbXMscwHAfsVpDz97RPy/YPPL9yEU=";
      };
      "21st-registry" = fetchurl {
        url = "https://21st.dev/skills/21st-registry.md";
        hash = "sha256-854GCTGXopC+MykrMKRbVjdkxrAYNjsEWCVI8wiVeEQ=";
      };
      "21st-design-sync" = fetchurl {
        url = "https://21st.dev/skills/21st-design-sync.md";
        hash = "sha256-fs4xeJXm63cfEY+wsQqAQvnLjt6eFhjOurELOSInKlw=";
      };
    };
  };

  meta = {
    description = "Search, install and publish 21st.dev components from the terminal";
    homepage = "https://21st.dev/mcp";
    license = lib.licenses.mit;
    mainProgram = "21st";
    platforms = lib.platforms.all;
  };
})
