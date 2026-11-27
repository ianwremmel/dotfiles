{ config, lib, pkgs, ... }:
let
  # When an app is deleted outside Homebrew (e.g. macOS removing a damaged
  # app), brew keeps the cask's Caskroom record, so `brew bundle` thinks it is
  # installed and never puts the app back. Reinstall every installed cask whose
  # app bundle is gone. Must run as the Homebrew user, not root.
  #
  # App names come from each cask's install receipt, not `brew info`: brew info
  # reports the current cask definition, which can name a different app than
  # the installed version did (elgato-control-center renamed its app in 1.9.2).
  repairCasks = pkgs.writeShellApplication {
    name = "dotfiles-repair-casks";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      caskroom="$(brew --caskroom)"
      missing=()
      for meta in "$caskroom"/*/.metadata; do
        receipt="$meta/INSTALL_RECEIPT.json"
        [ -f "$receipt" ] || continue
        # A renamed cask leaves its old token as a symlink to the new one.
        [ -L "$(dirname "$meta")" ] && continue
        token="$(basename "$(dirname "$meta")")"
        appdir=/Applications
        if [ -f "$meta/config.json" ]; then
          appdir="$(jq -r '.explicit.appdir // .default.appdir // "/Applications"' "$meta/config.json")"
        fi
        # An app artifact is ["Name.app"] or ["Name.app", {"target": "Other.app"}].
        while IFS= read -r app; do
          case "$app" in
            /*) path="$app" ;;
            *) path="$appdir/$app" ;;
          esac
          if [ ! -e "$path" ]; then
            missing+=("$token")
            break
          fi
        done < <(jq -r '.uninstall_artifacts[]? | select(has("app")) | .app | (.[1].target? // .[0])' "$receipt")
      done
      [ "''${#missing[@]}" -eq 0 ] && exit 0
      echo >&2 "Reinstalling casks whose app is missing: ''${missing[*]}"
      brew reinstall --cask "''${missing[@]}"
    '';
  };
in {
  # On PATH for manual runs; lib/nix also calls it from the built system when
  # it skips the switch (and therefore this activation script).
  environment.systemPackages = [ repairCasks ];

  # Runs just before nix-darwin's `brew bundle`. A failure only warns: a broken
  # repair must not block the rest of activation.
  system.activationScripts.homebrew.text = lib.mkBefore ''
    echo >&2 "Reinstalling casks with missing apps..."
    PATH="${config.homebrew.prefix}/bin:$PATH" \
    sudo --preserve-env=PATH --user=${config.homebrew.user} --set-home \
      ${repairCasks}/bin/dotfiles-repair-casks \
      || echo >&2 "warning: dotfiles-repair-casks failed; continuing"
  '';
}
