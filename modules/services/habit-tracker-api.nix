{ inputs, pkgs, ... }:
{
  imports = [ inputs.habit-tracker-api.nixosModules.default ];

  services.habit-tracker-api = {
    enable = true;
    # Use prebuilt .NET 11 binaries from cache.nixos.org instead of compiling the VMR from source.
    package = inputs.habit-tracker-api.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
      dotnetCorePackages = pkgs.dotnetCorePackages // {
        sdk_11_0 = pkgs.dotnetCorePackages.sdk_11_0-bin;
        aspnetcore_11_0 = pkgs.dotnetCorePackages.aspnetcore_11_0-bin;
      };
    };
  };
}
