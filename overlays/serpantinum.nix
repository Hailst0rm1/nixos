final: prev: {
  # patches/ carries structural edits, postPatch carries one-token swaps. Which
  # form a change belongs in, and how to build one: AGENTS.md "Editing upstream
  # source in an overlay". Why patching at all: docs/serpantinum-patch-architecture.md.
  serpantinum = prev.serpantinum.overrideAttrs (old: {
    patches =
      (old.patches or [])
      ++ [
        ../patches/serpantinum/0001-clickbutton-gradient.patch
        ../patches/serpantinum/0005-hyprsplit-workspaces.patch
        ../patches/serpantinum/0006-disable-wallpaper-engine.patch
        ../patches/serpantinum/0009-timedate-center-white.patch
        ../patches/serpantinum/0011-weather-temp-no-decimal.patch
        ../patches/serpantinum/0016-nixos-logo-button.patch
        ../patches/serpantinum/0017-bat-pill-filled.patch
        ../patches/serpantinum/0018-pill-hover-scale.patch
        ../patches/serpantinum/0019-timedate-weather-hover-scale.patch
        ../patches/serpantinum/0020-center-group-hover.patch
        ../patches/serpantinum/0023-sysmon-panel-register.patch
        ../patches/serpantinum/0024-clipboard-localsend.patch
        ../patches/serpantinum/0026-workspace-dot-size.patch
        ../patches/serpantinum/0030-timer-alert-modal.patch
        ../patches/serpantinum/0031-click-popup-to-dismiss.patch
        ../patches/serpantinum/0032-wifi-widget-ethernet.patch
        ../patches/serpantinum/0033-network-popup-ethernet.patch
        ../patches/serpantinum/0035-timer-finish-sound.patch
        ../patches/serpantinum/0037-calendar-week-numbers.patch
        # Restores the pre-2.2.9 bar sysmon renderer: pill with a Canvas fill
        # that rises and the % / ° value always visible. Upstream's module→face
        # refactor replaced it with circular shader gauges (SysMonCircle) that
        # only show the number for temperature. Swaps SysMonCircle back to the
        # old SysMonPill inside the new face wrapper (the Christmas style loses
        # its bauble decoration). The postPatch RAM-glyph
        # substitution below still targets the icon line this patch preserves.
        ../patches/serpantinum/0040-sysmon-pill-renderer.patch
        # Stops a keybind from starting a second bar when the pid file is gone.
        ../patches/serpantinum/0041-ensure-daemon-systemd.patch
        # Adds an alarm (ring at a time of day) to upstream's shared timer and
        # its Timer tab, and registers that tab as a window of its own, so the
        # timer opens on a key while the quick-actions sidebar stays off.
        ../patches/serpantinum/0042-timer-panel-alarm.patch
      ];

    # Every --replace-fail target below occurs exactly once in its file.
    postPatch =
      (old.postPatch or "")
      + ''
        # Sources we author, copied in whole rather than carried as .patch
        # hunks. The rule in AGENTS.md is about edits to upstream's files: a
        # diff earns its keep there by breaking loudly when upstream moves the
        # code around it. A file upstream does not have has no such context, so
        # a patch would only be a worse way to store it. The two patches above
        # are the actual upstream edits — they wire these files in.
        install -Dm644 ${../patches/serpantinum/files/syspanel/SysMonPanel.qml} \
          src/quickshell/syspanel/SysMonPanel.qml
        install -Dm755 ${../patches/serpantinum/files/watchers/sysmon_fetcher.py} \
          src/quickshell/watchers/sysmon_fetcher.py
        install -Dm755 ${../patches/serpantinum/files/watchers/sysmon_privileged.sh} \
          src/quickshell/watchers/sysmon_privileged.sh
        install -Dm755 ${../patches/serpantinum/files/clipboard/localsend.py} \
          src/quickshell/clipboard/localsend.py
        install -Dm644 ${../patches/serpantinum/files/timer/TimerAlert.qml} \
          src/quickshell/timer/TimerAlert.qml
        install -Dm644 ${../patches/serpantinum/files/timer/TimerPanel.qml} \
          src/quickshell/timer/TimerPanel.qml
        install -Dm644 ${../patches/serpantinum/files/timer/FocusAlarmPanel.qml} \
          src/quickshell/reusables/display/focustimer/FocusAlarmPanel.qml

        # Apps launched from the shell inherited serpantinum.service's cgroup,
        # so every rebuild that restarts the unit SIGKILLed them along with it
        # (KillMode=mixed kills the whole cgroup at stop). Electron apps died
        # with SIGTRAP the moment their zygote was killed underneath them —
        # Discord, Spotify and Obsidian all vanished on `nh os switch` while
        # terminals and Firefox, launched by Hyprland, survived.
        #
        # DesktopEntry.execute() only moves the leader PID into a scope, so
        # anything the app forks first stays behind. app2unit creates the
        # app.slice scope *before* exec, so every descendant inherits it.
        # Launcher, dock and bar dock all start apps through AppMatcher.launch,
        # so prefixing its argv covers every call site.
        substituteInPlace src/quickshell/singletons/system/AppMatcher.qml \
          --replace-fail 'command: entry.command,' \
                         'command: ["app2unit", "--"].concat(entry.command),'

        # Media play/pause hover: green is off-palette for this theme. The one
        # exception to the exactly-once rule: the string is the play button in
        # both the horizontal and the vertical layout, and both are meant.
        substituteInPlace src/quickshell/bar/faces/media/MediaFace.qml \
          --replace-fail 'isHoveredOrHighlighted ? ThemeBackend.green :' \
                         'isHoveredOrHighlighted ? ThemeBackend.mauve :'

        # Notification card: surface1 is a light grey that glares against the
        # rest of the palette; mantle sits a step below base.
        # The Christmas and material variants keep upstream's tints.
        substituteInPlace src/quickshell/notifications/Notification.qml \
          --replace-fail 'ThemeBackend.mauve.b, 0.07)) : ThemeBackend.surface1)' \
                         'ThemeBackend.mauve.b, 0.07)) : ThemeBackend.mantle)' \
          --replace-fail 'Qt.lighter(typeRoot.cardSurface, 1.05)' \
                         'Qt.lighter(typeRoot.cardSurface, 1.35)'

        # Volume slider: upstream lightens sapphire by 1.5, which reads as blue
        # only because sapphire is a mid-tone. Our palette collapses the accent
        # roles onto one light green, so 1.5 washed the fill out to white while
        # brightness (1.1, from mauve) stayed green. Match the brightness factor.
        substituteInPlace src/quickshell/popouts/Osd.qml \
          --replace-fail 'readonly property color volColor: Qt.lighter(ThemeBackend.sapphire, 1.5)' \
                         'readonly property color volColor: Qt.lighter(ThemeBackend.sapphire, 1.1)'

        # Lock screen: 0.72 of blurMax left the screen grab legible at rest.
        substituteInPlace src/quickshell/lock/LockBackdrop.qml \
          --replace-fail '(screenRoot.inputActive ? 1.0 : 0.72)' \
                         '(screenRoot.inputActive ? 1.0 : 0.9)'

        # Lock screen: the grim freeze shot only reached the blurred layer while
        # a password was being typed, so at rest the lock sat on the sharp
        # screenshot underneath and read as see-through. Showing it in the
        # blurred layer too makes the whole lock a blurred screen grab, the way
        # hyprlock's `path = screenshot; blur_passes = 2` did.
        substituteInPlace src/quickshell/lock/LockBackdrop.qml \
          --replace-fail 'opacity: (screenRoot.inputActive && backdrop.showFrozenDesktop && status === Image.Ready && source.toString() !== "") ? 1.0 : 0.0' \
                         'opacity: (backdrop.showFrozenDesktop && status === Image.Ready && source.toString() !== "") ? 1.0 : 0.0'

        # Screenshot: move the existing box while holding mainMod (Alt) instead
        # of Shift; a plain drag still draws a new one.
        substituteInPlace src/quickshell/screenshot/ScreenshotOverlay.qml \
          --replace-fail 'if (mods & Qt.ShiftModifier) return 2;' \
                         'if (mods & Qt.AltModifier) return 2;'
        # Hyprland's global `$mainMod, mouse:272, movewindow` swallows that
        # Alt-drag before the overlay sees it, so drop the bind while the overlay
        # is open. A submap can't do it: Hyprland 0.55 matches mouse binds
        # against the global submap whatever submap is active. ALT mirrors
        # $mainMod in homeManagerModules/hyprland/hyprland.nix. Closing unbinds
        # first so a double close can't stack two binds; should the overlay die
        # while open, `hyprctl reload` brings the bind back.
        # `root.isActive = true;` also opens the standalone colour picker, so
        # key the unbind off the line just before the screenshot's own one.
        substituteInPlace src/quickshell/screenshot/ScreenshotOverlay.qml \
          --replace-fail 'root.preEndY = root.imgEndY;' \
                         'root.preEndY = root.imgEndY; Quickshell.execDetached(["hyprctl", "keyword", "unbind", "ALT,mouse:272"]);' \
          --replace-fail 'root.isActive = false;' \
                         'root.isActive = false; Quickshell.execDetached(["hyprctl", "--batch", "keyword unbind ALT,mouse:272 ; keyword bindm ALT,mouse:272,movewindow"]);'

        # Weather temperature: upstream now fades white into blue (our accent);
        # ending the fade on text keeps it plain white.
        substituteInPlace src/quickshell/bar/faces/weather/WeatherFace.qml \
          --replace-fail 'toColor: root.isChristmas ? Qt.lighter(ThemeBackend.blue, 1.12) : ThemeBackend.blue' \
                         'toColor: ThemeBackend.text'

        # Keyboard pill: 100px truncates layout names like "Colemak-SE".
        substituteInPlace src/quickshell/bar/faces/kb/KbFace.qml \
          --replace-fail 'maxWidth: s(root.isCompact ? 96 : 100)' \
                         'maxWidth: s(root.isCompact ? 156 : 160)'
        # Keyboard pill: show the full keymap name, not its first two letters.
        substituteInPlace src/quickshell/bar/faces/kb/KbFace.qml \
          --replace-fail 'readonly property string kbLayout: KeyboardLayout.layout' \
                         'readonly property string kbLayout: KeyboardLayout.fullLayout || KeyboardLayout.layout'

        # Workspace pills: shorter active pill, thinner highlight.
        substituteInPlace src/quickshell/bar/faces/workspaces/PillsFace.qml \
          --replace-fail 'readonly property real activeLen: widget ? widget.s(widget.isCompact ? 34 : 36) : 36' \
                         'readonly property real activeLen: widget ? widget.s(widget.isCompact ? 28 : 30) : 30' \
          --replace-fail 'crossThickness: pillsFaceRoot.inactiveLen' \
                         'crossThickness: pillsFaceRoot.widget ? pillsFaceRoot.widget.s(12) : 12'

        # Breathing room between top bar blocks.
        substituteInPlace src/quickshell/bar/BarLayout.qml \
          --replace-fail 'property real gap: barWindow ? barWindow.s(2) : 2' \
                         'property real gap: barWindow ? barWindow.s(10) : 10'

        # Battery glyph stays the filled icon; the percentage and the pill
        # colour already carry the level.
        substituteInPlace src/quickshell/bar/faces/bat/BatFace.qml \
          --replace-fail '(isCharging ? "󰂄" : (batCap > 20 ? "󰁹" : "󰂃"))' \
                         '(isCharging ? "󰂄" : "󰁹")'

        # RAM glyph: Nerd Fonts' nf-fa-memory \uEFC5 is the RAM stick the System
        # Monitor panel's MEMORY card uses; normalise every memory readout onto
        # it so bar and panel agree. Upstream shows RAM as \uF035C (Material
        # Design, reads as a chip like the CPU icon beside it) in the bar and
        # in the RAM widgets the lock screen is built from; the quickactions
        # tile uses \uF538 (Font Awesome solid, which Qt never resolves here,
        # so it rendered as tofu).
        substituteInPlace src/quickshell/bar/faces/sysmon/SysMonFace.qml \
          --replace-fail 'if (statType === "ram") return String.fromCodePoint(0xF035C);' \
                         'if (statType === "ram") return String.fromCodePoint(0xEFC5);'
        for f in \
          src/quickshell/widgets/faces/usage/UsageFaceBase.qml \
          src/quickshell/widgets/faces/usage/UsageFaceCircleBase.qml
        do
          substituteInPlace "$f" \
            --replace-fail 'if (root.metric === "ram") return String.fromCodePoint(0xF035C);' \
                           'if (root.metric === "ram") return String.fromCodePoint(0xEFC5);'
        done
        substituteInPlace src/quickshell/quickactions/actions/SystemUsage.qml \
          --replace-fail 'icon: "\uF538"' 'icon: "\uEFC5"'
      '';

    # WelcomeTab.qml and AboutTab.qml both hardcode assets/logo.svg as the
    # guide's branding image — swap it for the NixOS logo rather than
    # patching two QML files to point elsewhere. Embedded as a base64 data
    # URI (not an external file:// xlink:href) since Qt's SVG image element
    # didn't render the external-reference form in practice.
    postInstall =
      (old.postInstall or "")
      + ''
        logoBase64=$(base64 -w0 ${../assets/images/nixos-logo.png})
        cat > "$out/share/serpantinum/assets/logo.svg" <<SVG
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="512" height="512" viewBox="0 0 512 512">
          <image width="512" height="512" xlink:href="data:image/png;base64,$logoBase64"/>
        </svg>
        SVG
      '';

    # Upstream's pathDeps is a `let` binding inside nix/package.nix, so it can't
    # be extended through overrideAttrs — wrap the already-wrapped binaries a
    # second time instead (makeWrapper renames a colliding .foo-wrapped rather
    # than clobbering it, so double-wrapping is safe).
    #   pulseaudio    -> pactl. scripts/screenshot.sh lists it in REQUIRED_CMDS
    #                    and aborts with "Missing dependencies" without it;
    #                    upstream ships only libpulseaudio, the client library.
    #   xdg-user-dirs -> xdg-user-dir, used to resolve the screenshot save
    #                    directory (XDG PICTURES).
    #   app2unit      -> launches desktop entries into their own app.slice
    #                    scope (see the launcher patch in postPatch).
    postFixup =
      (old.postFixup or "")
      + ''
        for bin in serpantinum serpantinumd; do
          wrapProgram "$out/bin/$bin" \
            --prefix PATH : "${prev.lib.makeBinPath [prev.pulseaudio prev.xdg-user-dirs prev.app2unit]}"
        done
      '';
  });
}
