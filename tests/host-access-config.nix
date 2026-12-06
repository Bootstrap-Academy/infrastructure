{
  self,
  lib,
  writeText,
}:
let
  hosts = {
    Test = self.nixosConfigurations.test;
    Prod = self.nixosConfigurations.prod;
  };
  test = hosts.Test.config;
  sandbox = self.nixosConfigurations.sandkasten.config;
  clients = [
    "skills"
    "events"
    "jobs"
    "challenges"
  ];

  hostExpectations =
    name: host:
    let
      cfg = host.config;
      privateFile = client: cfg.sops.templates."academy-backend/redis-${client}".path;
      consumers = {
        academy-skills = "skills";
        academy-skills-sweep-deleted-users = "skills";
        academy-events = "events";
        academy-events-sweep-deleted-users = "events";
        academy-jobs = "jobs";
        academy-challenges = "challenges";
        academy-challenges-sweep-deleted-users = "challenges";
      }
      // lib.genAttrs cfg.academy.backend.codingExecution.workerUnits (_: "challenges");
      logins =
        (host.extendModules {
          modules = [
            {
              users.users.host-operator = {
                isNormalUser = true;
                group = "users";
              };
              users.users.host-automation = {
                isSystemUser = true;
                group = "users";
              };
              nix.settings.trusted-users = [
                "root"
                "host-automation"
              ];
            }
          ];
        }).config.nix.settings.allowed-users;
    in
    lib.mapAttrs' (check: lib.nameValuePair "${name}: ${check}") {
      "cache authentication is enabled" = cfg.academy.backend.redisAuthentication.enable;
      "Redis listens on loopback and reads the private runtime key" =
        cfg.services.redis.servers."".bind == "127.0.0.1"
        && cfg.services.redis.servers."".settings.protected-mode == "yes"
        &&
          cfg.services.redis.servers."".requirePassFile
          == cfg.sops.secrets."academy-backend/redis-password".path;
      "runtime files stay private" =
        cfg.sops.secrets."academy-backend/redis-password".mode == "0400"
        && lib.all (client: cfg.sops.templates."academy-backend/redis-${client}".mode == "0400") clients;
      "every API, worker and maintenance unit gets the override last" = lib.all lib.id (
        lib.mapAttrsToList (
          unit: client:
          lib.last cfg.systemd.services.${unit}.serviceConfig.EnvironmentFile == privateFile client
        ) consumers
      );
      "consumers start after the authenticated cache" = lib.all (
        unit: builtins.elem "redis.service" cfg.systemd.services.${unit}.after
      ) (builtins.attrNames consumers);
      "Python and Rust clients receive every configured cache URL" = lib.all (
        client:
        lib.all
          (
            target:
            lib.hasInfix "${lib.toUpper target}_REDIS_URL=redis://:"
              cfg.sops.templates."academy-backend/redis-${client}".content
            &&
              lib.hasInfix "REDIS__${lib.toUpper target}=redis://:"
                cfg.sops.templates."academy-backend/redis-${client}".content
          )
          (
            builtins.attrNames cfg.academy.backend.microservices
            ++ [
              "auth"
              "shop"
            ]
          )
      ) clients;
      "cache template changes restart APIs and workers without starting maintenance" =
        lib.all
          (
            client:
            cfg.sops.templates."academy-backend/redis-${client}".restartUnits == [ "academy-${client}.service" ]
          )
          [
            "skills"
            "events"
            "jobs"
          ]
        &&
          cfg.sops.templates."academy-backend/redis-challenges".restartUnits == map (
            unit: "${unit}.service"
          ) ([ "academy-challenges" ] ++ cfg.academy.backend.codingExecution.workerUnits);
      "daemon keeps trusted automation and normal login accounts" =
        lib.all (account: builtins.elem account logins)
          [
            "root"
            "@wheel"
            "host-operator"
            "host-automation"
          ];
      "service accounts lose the wildcard build permission" =
        !(builtins.elem "*" cfg.nix.settings.allowed-users)
        && !(builtins.elem "academy-sandbox" cfg.nix.settings.allowed-users);
      # The VM test runs Test's cache and daemon settings; these equalities let it stand for Prod.
      "cache server and daemon access match the VM-tested Test settings" =
        cfg.services.redis.servers."".bind == test.services.redis.servers."".bind
        && cfg.services.redis.servers."".settings == test.services.redis.servers."".settings
        && cfg.nix.settings.allowed-users == test.nix.settings.allowed-users;
    };

  expectations = lib.concatMapAttrs hostExpectations hosts // {
    "the shared sandbox host keeps its cache and daemon configuration" =
      !sandbox.academy.backend.redisAuthentication.enable
      && sandbox.nix.settings.allowed-users == [ "*" ];
  };
  failed = builtins.attrNames (lib.filterAttrs (_: passed: !passed) expectations);
in
assert lib.assertMsg (failed == [ ]) (
  "Host access configuration: " + lib.concatStringsSep "; " failed
);
writeText "host-access-config-tests.json" (builtins.toJSON expectations)
