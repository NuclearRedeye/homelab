{ config, lib, pkgs, ... }:
let
  pool = config.homelab.upgrades.pool;
  check = pkgs.writeShellApplication {
    name = "upgrade-pool-check";
    runtimeInputs = [ pkgs.coreutils pkgs.jq ] ++ lib.optionals (pool == "k3s") [ config.services.k3s.package pkgs.drbd ];
    runtimeEnv = {
      POOL = if pool == null then "" else pool;
      NODE_NAME = config.networking.hostName;
      CHECK_BROKEN_FILE = config.homelab.upgrades.checkBrokenFile;
    };
    text = builtins.readFile ./upgrade-pool.sh;
  };
in
{
  options.homelab.upgrades.pool = lib.mkOption {
    type = lib.types.nullOr (lib.types.enum [ "k3s" ]);
    default = null;
    description = "The pool this host upgrades in, whose checks must pass before it upgrades (see docs/requirements/upgrades.md).";
  };

  options.homelab.upgrades.checkBrokenFile = lib.mkOption {
    type = lib.types.str;
    default = "/run/upgrade-pool-check-broken";
    readOnly = true;
    description = "Left by the pool check when it breaks, so the upgrade record can tell that from a failed upgrade.";
  };

  # Skips the run, rather than failing it, while the pool can't spare this host.
  # Fails closed: if the pool's state can't be read, the unit fails and the host doesn't upgrade.
  config = {
    systemd.services.nixos-upgrade.serviceConfig.ExecCondition = lib.getExe check;

    # The status copy to the Node keys off k3s itself, so the two can't disagree on what's a k3s node
    assertions = [{
      assertion = (pool == "k3s") == config.services.k3s.enable;
      message = "Every k3s node, and only a k3s node, needs homelab.upgrades.pool = \"k3s\"";
    }];
  };
}
