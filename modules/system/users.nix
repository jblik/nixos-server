{ inputs, pkgs, ... }:
{
  programs.zsh = {
    enable = true;
    # oh-my-zsh and powerlevel10k from home-manager already run compinit and set the prompt
    enableGlobalCompInit = false;
    promptInit = "";
  };

  users.users.jblik = {
    isNormalUser = true;
    description = "jblik";
    shell = pkgs.zsh;
    extraGroups = [
      "wheel" # sudo
      "networkmanager"
      "video"
      "render"
    ];

    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIBfHf/iYhriCr1edvZcQZD+vdxjNwBzOqrh/k7zZlgi jblik@Mac.lan"
    ];
  };

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    backupFileExtension = "backup";
    users.jblik = {
      _module.args.user = {
        username = "jblik";
        homeDirectory = "/home/jblik";
        profile = "personal";
      };
      home.stateVersion = "26.05";
      imports = [
        "${inputs.nix-darwin-config}/modules/home-manager/shared.nix"
      ];
    };
  };

  security.sudo.wheelNeedsPassword = true;

  fonts.packages = [
    pkgs.nerd-fonts.jetbrains-mono
  ];

  environment.systemPackages = with pkgs; [
    antigravity-cli
    ghostty.terminfo # fix for ssh sessions from ghostty: `'xterm-ghostty': unknown terminal type.`
    git
    htop
    nvtopPackages.nvidia # GPU monitoring
    pciutils # lspci
    tmux
  ];
}
