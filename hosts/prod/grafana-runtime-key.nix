# Runtime encryption key for prod Grafana, imported by hosts/prod/default.nix.
# Activate only after the database migration in docs/GRAFANA-KEY-MIGRATION.md;
# the start guard refuses the key without the matching migration manifest.
{ config, ... }: {
  imports = [ ../../modules/grafana-runtime-key.nix ];
  monitoring.grafanaRuntimeKey = {
    enable = true;
    keyFile = config.sops.secrets."grafana/secret_key".path;
  };
  sops.secrets."grafana/secret_key" = {
    sopsFile = ./grafana-runtime-key.yml;
    owner = "grafana";
    group = "grafana";
    mode = "0400";
    restartUnits = [ "grafana.service" ];
  };
}
