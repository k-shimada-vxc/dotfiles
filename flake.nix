{
  description = "k-shimada macOS environment managed with nix-darwin and Home Manager";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    # Homebrew から移した CLI は stable では版が遅れるため、別に unstable を持つ。
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    # コーディングエージェントは新しいモデルや機能が CLI の更新と一緒に来るため、channel の前進を待たずに master から取る。
    # master の先頭は Hydra のビルド前でキャッシュに無いことがあるが、ビルドは毎朝の更新ジョブ側で済ませる。
    nixpkgs-master.url = "github:NixOS/nixpkgs/master";
    home-manager = {
      url = "github:nix-community/home-manager/release-25.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/nix-darwin-25.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    gh-stack = {
      url = "github:github/gh-stack";
      flake = false;
    };
  };

  outputs =
    {
      nixpkgs-unstable,
      nixpkgs-master,
      nix-darwin,
      home-manager,
      gh-stack,
      ...
    }:
    let
      username = "k-shimada";
      homeDirectory = "/Users/${username}";
      pkgs-unstable = import nixpkgs-unstable { system = "aarch64-darwin"; };
      pkgs-master = import nixpkgs-master {
        system = "aarch64-darwin";
        config.allowUnfreePredicate =
          pkg:
          builtins.elem (nixpkgs-master.lib.getName pkg) [
            "claude-code"
          ];
      };
    in
    {
      darwinConfigurations."VX-NT-0969" = nix-darwin.lib.darwinSystem {
        specialArgs = {
          inherit username homeDirectory pkgs-unstable;
        };
        modules = [
          ./darwin.nix
          home-manager.darwinModules.home-manager
          {
            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              extraSpecialArgs = {
                inherit
                  username
                  homeDirectory
                  pkgs-unstable
                  pkgs-master
                  gh-stack
                  ;
              };
              users.${username} = import ./home.nix;
            };
          }
        ];
      };
    };
}
