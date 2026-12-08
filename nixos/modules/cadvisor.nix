{ config, lib, pkgs, ... }:
let
  port = 8443;
in
{
  imports = [ ./telemetry-tls.nix ];

  sops.secrets.telemetry_key.restartUnits = [ "ghostunnel-server-cadvisor.service" ];
  sops.secrets.telemetry_cert.restartUnits = [ "ghostunnel-server-cadvisor.service" ];

  # Listens on localhost only; ghostunnel is the only way in from the LAN
  services.cadvisor = {
    enable = true;
    extraOptions = [
      "--docker_only"
      "--enable_metrics=cpu,memory,network,oom_event"
      # Otherwise every Compose label becomes a label on every series
      "--store_container_labels=false"
      # Docker's image store is the containerd dockerd runs, not a standalone one
      "--containerd=/run/docker/containerd/containerd.sock"
    ];
  };

  # cAdvisor has no TLS of its own. ghostunnel can't set a TLS minimum, so it
  # allows 1.2; vmagent negotiates 1.3.
  services.ghostunnel = {
    enable = true;
    servers.cadvisor = {
      listen = "0.0.0.0:${toString port}";
      target = "127.0.0.1:${toString config.services.cadvisor.port}";
      cert = config.sops.secrets.telemetry_cert.path;
      key = config.sops.secrets.telemetry_key.path;
      cacert = "${../keys/telemetry-ca.crt}";
      # The same client the exporters allow in telemetry-tls.nix
      allowDNS = [ "vmagent" ];
    };
  };

  # Open to the LAN: mTLS, not the firewall, decides who can scrape
  networking.firewall.allowedTCPPorts = [ port ];
}
