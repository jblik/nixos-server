{ inputs, ... }:
{
  imports = [ inputs.habit-tracker-api.nixosModules.default ];

  services.habit-tracker-api.enable = true;
}
