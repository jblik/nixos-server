{ config, ... }:
# Service modules add their own LAN-only rules via
# `networking.firewall.extraInputRules`, scoped to `host.lanCidr`.
{
  networking = {
    hostName = config.host.hostname;
    networkmanager.enable = true;
    # Rotating privacy addresses go stale in mDNS records cached at service startup (e.g. HomeKit).
    tempAddresses = "disabled";
    networkmanager.connectionConfig."ipv6.ip6-privacy" = 0;
    interfaces = {
      enp5s0 = {
        wakeOnLan.enable = true;
      };
    };

    networkmanager.appendNameservers = [
      "1.1.1.1"
      "9.9.9.9"
    ];

    nftables.enable = true;
    firewall = {
      enable = true;
      allowedTCPPorts = config.services.openssh.ports;
      allowedUDPPorts = [ config.host.networking.wakeOnLanPort ];
    };
  };
}
