{ config, lib, pkgs, ... }:
{
  imports = [ ./telemetry-tls.nix ];

  options.homelab.telemetry.textfileDir = lib.mkOption {
    type = lib.types.str;
    default = "/var/lib/node-exporter-textfile";
    readOnly = true;
    description = "Where scripts write *.prom files for node-exporter to serve.";
  };

  config = {
    sops.secrets.telemetry_key.restartUnits = [ "prometheus-node-exporter.service" ];
    sops.secrets.telemetry_cert.restartUnits = [ "prometheus-node-exporter.service" ];

    users.users.node-exporter.extraGroups = [ "telemetry" ];

    # Written by root, read by node-exporter
    systemd.tmpfiles.rules = [ "d ${config.homelab.telemetry.textfileDir} 0755 root root -" ];

    services.prometheus.exporters.node = {
      enable = true;
      # Open to the LAN: mTLS, not the firewall, decides who can scrape
      openFirewall = true;
      enabledCollectors = [ "systemd" ];
      extraFlags = [
        "--web.config.file=${config.homelab.telemetry.webConfigFile}"
        "--collector.textfile.directory=${config.homelab.telemetry.textfileDir}"
        # Restart counts, for spotting crash loops (#351)
        "--collector.systemd.enable-restarts-metrics"
      ];
    };
  };
}
