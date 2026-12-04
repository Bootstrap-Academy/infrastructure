{ config, lib, ... }:
let
  cfg = config.academy.backend.redisAuthentication;
  secret = "academy-backend/redis-password";
  password = config.sops.placeholder.${secret};
  clients = config.academy.backend.microservices // {
    auth.redis.database = 0;
    shop.redis.database = 0;
  };
  redisUrl =
    client: "redis://:${password}@127.0.0.1:6379/${toString clients.${client}.redis.database}";
  common = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (client: _: ''
      ${lib.toUpper client}_REDIS_URL=${redisUrl client}
      REDIS__${lib.toUpper client}=${redisUrl client}
    '') clients
  );
  pythonClients = [
    "skills"
    "events"
    "jobs"
  ];
  units =
    client:
    [ "academy-${client}" ] ++ lib.optional (client != "jobs") "academy-${client}-sweep-deleted-users";
  template = client: "academy-backend/redis-${client}";
  workers = config.academy.backend.codingExecution.workerUnits;
  challengeUnits = [ "academy-challenges" ] ++ workers;
in
{
  options.academy.backend.redisAuthentication = {
    enable = lib.mkEnableOption "runtime authentication of the shared Academy Redis cache";
    sopsFile = lib.mkOption {
      type = lib.types.path;
      description = "Host-specific SOPS file containing academy-backend/redis-password (64 random hex characters).";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.academy.backend.enable;
        message = "Redis authentication requires the Academy backend.";
      }
    ];

    services.redis.servers."" = {
      bind = lib.mkForce "127.0.0.1";
      settings.protected-mode = lib.mkForce "yes";
      requirePassFile = config.sops.secrets.${secret}.path;
    };
    sops.secrets.${secret} = {
      inherit (cfg) sopsFile;
      owner = "redis";
      group = "redis";
      mode = "0400";
      restartUnits = [ "redis.service" ];
    };
    sops.templates =
      lib.listToAttrs (
        map (client: {
          name = template client;
          value = {
            content = common + "\nREDIS_URL=${redisUrl client}\n";
            mode = "0400";
            # Sweeps read the file on their next timer run. Restarting an inactive
            # oneshot during activation would start a deletion job immediately.
            restartUnits = [ "academy-${client}.service" ];
          };
        }) pythonClients
      )
      // {
        "academy-backend/redis-challenges" = {
          content = common;
          mode = "0400";
          restartUnits = map (unit: "${unit}.service") challengeUnits;
        };
      };

    # The upstream Python modules append their generated settings after environmentFiles.
    # Put the private override last, including maintenance units. Workers inherit the API's files.
    systemd.services =
      lib.listToAttrs (
        lib.concatMap (
          client:
          map (unit: {
            name = unit;
            value = {
              after = [ "redis.service" ];
              requires = [ "redis.service" ];
              serviceConfig.EnvironmentFile = lib.mkAfter [ config.sops.templates.${template client}.path ];
            };
          }) (units client)
        ) pythonClients
      )
      // {
        academy-challenges = {
          after = [ "redis.service" ];
          requires = [ "redis.service" ];
          serviceConfig.EnvironmentFile = lib.mkAfter [
            config.sops.templates."academy-backend/redis-challenges".path
          ];
        };
        academy-challenges-sweep-deleted-users = {
          after = [ "redis.service" ];
          requires = [ "redis.service" ];
          serviceConfig.EnvironmentFile = lib.mkAfter [
            config.sops.templates."academy-backend/redis-challenges".path
          ];
        };
      };
  };
}
