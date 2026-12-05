{ config, lib, pkgs, ... }:
{
  # Upstream's unit, enabled by hand: the NixOS module needs the URL in plain text
  systemd.additionalUpstreamSystemUnits = [ "systemd-journal-upload.service" ];
  systemd.services.systemd-journal-upload = {
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Restart = "always";
      # Don't hammer VictoriaLogs while it's down
      RestartSec = "10s";
    };
  };

  sops.secrets.log_ingest_ip.sopsFile = ../../secrets/telemetry.yaml;

  # Rendered at boot so the ingest address stays out of this public repo.
  # Plain HTTP and no auth; see #288.
  sops.templates."journal-upload.conf" = {
    path = "/etc/systemd/journal-upload.conf";
    # Read by the unit's dynamic user; it holds only an address
    mode = "0444";
    restartUnits = [ "systemd-journal-upload.service" ];
    content = ''
      [Upload]
      URL=http://${config.sops.placeholder.log_ingest_ip}:9428/insert/journald
    '';
  };
}
