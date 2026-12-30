{
  description = "My NixOS configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-home-assistant.url = "github:NixOS/nixpkgs/nixos-unstable";
    verto-water.url = "github:Wotee/verto-home-assistant";
  };

  outputs = { self, nixpkgs, nixpkgs-home-assistant, verto-water, ... }: {
    nixosConfigurations.nixos = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";

      modules = [
        ./configuration.nix
        verto-water.nixosModules.default
        ({ pkgs, ... }:
          let
            haPkgs = nixpkgs-home-assistant.legacyPackages.${pkgs.stdenv.hostPlatform.system};
          in
          {
            services.home-assistant = {
              # The Home Assistant data directory uses HTTP storage version 3.
              package = haPkgs.home-assistant;
              customComponents = [ haPkgs.home-assistant-custom-components.smartthinq-sensors ];
            };
          })
      ];
    };
  };
}
