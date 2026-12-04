{ config, lib, pkgs, ... }:
let
  # Issued once by scripts/telemetry-cert.sh, into this host's own secrets file.
  # The keys keep their first exporter's name, as renaming means re-encrypting.
  secret = key: {
    inherit key;
    sopsFile = ../../secrets + "/${config.networking.hostName}.yaml";
    group = "telemetry";
    mode = "0440";
  };
in
{
  options.homelab.telemetry.webConfigFile = lib.mkOption {
    type = lib.types.path;
    readOnly = true;
    description = "Exporter web config: serve the host certificate, and require vmagent's.";
  };

  config = {
    # Exporters that serve the host certificate join this group
    users.groups.telemetry = { };

    sops.secrets.telemetry_key = secret "node_exporter_key";
    sops.secrets.telemetry_cert = secret "node_exporter_cert";

    homelab.telemetry.webConfigFile = (pkgs.formats.yaml { }).generate "telemetry-web.yml" {
      tls_server_config = {
        cert_file = config.sops.secrets.telemetry_cert.path;
        key_file = config.sops.secrets.telemetry_key.path;
        client_ca_file = "${../keys/telemetry-ca.crt}";
        client_auth_type = "RequireAndVerifyClientCert";
        # Revoke a leaked client by reissuing it under a new name and changing this
        client_allowed_sans = [ "vmagent" ];
        min_version = "TLS13";
      };
    };
  };
}
