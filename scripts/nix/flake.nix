{
  description = "Linux x86_64 build, lint and test shell for klaviyo-flutter-sdk";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs =
    { nixpkgs, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
    in
    {
      devShells.x86_64-linux.default = pkgs.mkShellNoCC {
        packages = with pkgs; [
          curl
          gitMinimal
          gnumake
          unzip
          which
          xz
        ];

        shellHook = ''
          export LC_ALL=C.UTF-8
          if [ -d /nix/repos ]; then
            export KLAVIYO_TOOLS_DIR=/nix/mage/tools
            export GRADLE_USER_HOME=/nix/mage/gradle
            export PUB_CACHE=/nix/mage/pub
          fi
          export KLAVIYO_TOOLS_DIR="''${KLAVIYO_TOOLS_DIR:-$HOME/.cache/klaviyo-flutter-sdk-tools}"

          git_config_index="''${GIT_CONFIG_COUNT:-0}"
          export "GIT_CONFIG_KEY_$git_config_index=safe.directory"
          export "GIT_CONFIG_VALUE_$git_config_index=$KLAVIYO_TOOLS_DIR/flutter"
          export GIT_CONFIG_COUNT=$((git_config_index + 1))

          if mkdir -p "$KLAVIYO_TOOLS_DIR/tmp" &&
            TMPDIR="$KLAVIYO_TOOLS_DIR/tmp" "$(git rev-parse --show-toplevel 2>/dev/null || pwd)/scripts/setup-linux.sh" >&2; then
            source "$KLAVIYO_TOOLS_DIR/env.sh"
          else
            export NIX_FLAKE_SHELLHOOK_FAILED=1
          fi
        '';
      };
    };
}
