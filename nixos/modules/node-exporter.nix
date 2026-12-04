{ config, lib, pkgs, ... }:
{
  imports = [ ./telemetry-tls.nix ];

  sops.secrets.telemetry_key.restartUnits = [ "prometheus-node-exporter.service" ];
  sops.secrets.telemetry_cert.restartUnits = [ "prometheus-node-exporter.service" ];

  users.users.node-exporter.extraGroups = [ "telemetry" ];

  services.prometheus.exporters.node = {
    enable = true;
    # Open to the LAN: mTLS, not the firewall, decides who can scrape
    openFirewall = true;
    extraFlags = [ "--web.config.file=${config.homelab.telemetry.webConfigFile}" ];
  };
}
