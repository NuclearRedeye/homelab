{ config, lib, pkgs, ... }:
{
  imports = [ ./telemetry-tls.nix ];

  sops.secrets.telemetry_key.restartUnits = [ "prometheus-smartctl-exporter.service" ];
  sops.secrets.telemetry_cert.restartUnits = [ "prometheus-smartctl-exporter.service" ];

  # Runs as a dynamic user with raw disk access only, as the NixOS module sets it up
  services.prometheus.exporters.smartctl = {
    enable = true;
    # Open to the LAN: mTLS, not the firewall, decides who can scrape
    openFirewall = true;
    extraFlags = [ "--web.config.file=${config.homelab.telemetry.webConfigFile}" ];
  };

  systemd.services.prometheus-smartctl-exporter.serviceConfig.SupplementaryGroups = [ "telemetry" ];
}
