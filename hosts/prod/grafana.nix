{ env, config, ... }:

let
  domain = "grafana.bootstrap.academy";
  port = 8008;
in

{
  services.grafana = {
    enable = true;
    settings = {
      server = {
        http_addr = "127.0.0.1";
        http_port = port;
        root_url = "https://${domain}/";
      };
      # security.secret_key comes from ./grafana-runtime-key.nix (docs/GRAFANA-KEY-MIGRATION.md).
    };
  };

  services.postgresql = {
    ensureUsers = [ { name = "grafana"; } ];
    userPasswords.grafana = config.sops.secrets."grafana/postgres_password".path;
  };

  services.nginx.virtualHosts.${domain} = {
    forceSSL = true;
    enableACME = true;
    allow = env.wg.admins;
    locations."/" = {
      proxyPass = "http://127.0.0.1:${toString port}";
      proxyWebsockets = true;
    };
  };

  monitoring.grafanaPostgres = {
    enable = true;
    name = "prod-postgres-academy";
    uid = "af2lqa12rucxsc";
    database = "academy";
    passwordFile = config.sops.secrets."grafana/postgres_password".path;
    jsonData = {
      postgresVersion = 1500;
      maxOpenConns = 100;
      maxIdleConns = 100;
      maxIdleConnsAuto = true;
      connMaxLifetime = 14400;
    };
  };

  environment.persistence."/persistent/data".directories = [ "/var/lib/grafana" ];

  sops.secrets."grafana/postgres_password" = {
    owner = "grafana";
    restartUnits = [
      "grafana-postgres-password.service"
      "grafana.service"
    ];
  };
}
