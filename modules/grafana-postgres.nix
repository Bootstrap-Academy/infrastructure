{ config, lib, ... }:
let
  cfg = config.monitoring.grafanaPostgres;
  pg = config.services.postgresql;
in
{
  options.monitoring.grafanaPostgres = {
    enable = lib.mkEnableOption "the provisioned Grafana PostgreSQL datasource";
    name = lib.mkOption {
      type = lib.types.str;
      description = "Datasource name; an existing datasource with this name is taken over.";
    };
    uid = lib.mkOption {
      type = lib.types.str;
      description = "Datasource UID referenced by dashboards.";
    };
    role = lib.mkOption {
      type = lib.types.str;
      default = "grafana";
    };
    database = lib.mkOption { type = lib.types.str; };
    passwordFile = lib.mkOption {
      type = lib.types.str;
      description = "Runtime file with the role password, readable by grafana, outside the Nix store.";
    };
    jsonData = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      description = "Additional jsonData of the datasource.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.hasPrefix "/" cfg.passwordFile && !(lib.hasPrefix "/nix/store/" cfg.passwordFile);
        message = "monitoring.grafanaPostgres.passwordFile must be an absolute path outside /nix/store.";
      }
      {
        assertion = builtins.match "[a-z_][a-z0-9_]*" cfg.role != null;
        message = "monitoring.grafanaPostgres.role must be a plain PostgreSQL identifier.";
      }
    ];

    services.grafana.provision = {
      enable = true;
      datasources.settings.datasources = [
        {
          inherit (cfg) name uid;
          type = "grafana-postgresql-datasource";
          access = "proxy";
          url = "localhost:${toString pg.settings.port}";
          user = cfg.role;
          isDefault = true;
          jsonData = {
            inherit (cfg) database;
            sslmode = "disable";
          }
          // cfg.jsonData;
          secureJsonData.password = "$__file{${cfg.passwordFile}}";
        }
      ];
    };

    # Sets the role password from the current file without restarting PostgreSQL. postgresql-setup
    # reads its credential copy from the last PostgreSQL start; Requires= restarts this unit after it.
    systemd.services.grafana-postgres-password = {
      description = "Set the Grafana PostgreSQL role password";
      requires = [ "postgresql-setup.service" ];
      after = [ "postgresql-setup.service" ];
      before = [ "grafana.service" ];
      wantedBy = [
        "grafana.service"
        "multi-user.target"
      ];
      path = [ pg.finalPackage ];
      environment.PGPORT = toString pg.settings.port;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = "postgres";
        Group = "postgres";
        LoadCredential = "password:${cfg.passwordFile}";
      };
      script = ''
        psql -X -q -d postgres -v ON_ERROR_STOP=1 <<'EOF'
          \set raw `cat "$CREDENTIALS_DIRECTORY/password"`
          SELECT trim(both from replace(:'raw', E'\n', ''')) AS password \gset
          \unset raw
          ALTER ROLE "${cfg.role}" WITH PASSWORD :'password';
        EOF
      '';
    };
  };
}
