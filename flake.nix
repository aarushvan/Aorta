{
  description = "Aorta development shells and Linux binary packaging template";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;
      systems = [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ];
      forAllSystems = lib.genAttrs systems;
      version = lib.findFirst (match: match != null) null (
        map (line: builtins.match ''[[:space:]]*version:[[:space:]]*"([^"]+)".*'' line)
          (lib.splitString "\n" (builtins.readFile ./package.blood))
      );
    in
    {
      devShells = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
            # Obtain the repository's pinned Blood 0.0.23 compiler separately.
            packages = with pkgs; [
              git
              nodejs
              python3
              shellcheck
            ] ++ lib.optionals stdenv.hostPlatform.isLinux [
              appstream
              binutils
              desktop-file-utils
              dpkg
              squashfsTools
            ];
          };
        });

      # The Linux host is pending. A caller supplies an ELF built for the chosen system
      # and any extra libraries needed by that build. No source build or Darwin bundle
      # is defined here.
      lib.mkAorta = { system, binary, runtimeLibs ? [ ] }:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        assert lib.assertMsg (builtins.elem system [ "x86_64-linux" "aarch64-linux" ])
          "Aorta's binary package template requires x86_64-linux or aarch64-linux";
        pkgs.stdenv.mkDerivation {
          pname = "aorta";
          version = builtins.head version;
          src = self;
          aortaBinary = binary;
          dontBuild = true;
          nativeBuildInputs = [ pkgs.autoPatchelfHook pkgs.binutils ];
          buildInputs = [ pkgs.stdenv.cc.cc.lib ] ++ runtimeLibs;
          installPhase = ''
            runHook preInstall
            source linux/package-common.sh
            linux_package_defaults
            arch=${pkgs.stdenv.hostPlatform.parsed.cpu.name}
            binary="$aortaBinary"
            validate_target
            check_elf "$binary"
            stage_runtime "$out/lib/aorta"
            stage_desktop "$out/share"
            mkdir -p "$out/bin"
            ln -s ../lib/aorta/aorta "$out/bin/aorta"
            runHook postInstall
          '';
          meta = {
            description = "Native code editor written in Blood";
            homepage = "https://github.com/aarushvan/Aorta";
            license = with lib.licenses; [ mit asl20 ];
            mainProgram = "aorta";
            platforms = [ "x86_64-linux" "aarch64-linux" ];
          };
        };
    };
}
