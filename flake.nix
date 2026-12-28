{
  description = "My NixOS configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    verto-water.url = "github:Wotee/verto-home-assistant";
  };

  outputs = { self, nixpkgs, verto-water, ... }: {
    nixosConfigurations.nixos = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";

      modules = [
        ./configuration.nix
        verto-water.nixosModules.default
      ];
    };
  };
}
